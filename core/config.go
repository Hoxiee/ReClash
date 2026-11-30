package core

import (
	"encoding/json"
	"errors"
	"fmt"
	"maps"
	"path/filepath"
	"runtime"
	"strings"
	"sync"

	"core/rcx"

	"github.com/metacubex/mihomo/adapter"
	"github.com/metacubex/mihomo/adapter/inbound"
	"github.com/metacubex/mihomo/adapter/provider"
	"github.com/metacubex/mihomo/component/age"
	"github.com/metacubex/mihomo/component/auth"
	"github.com/metacubex/mihomo/component/dialer"
	"github.com/metacubex/mihomo/component/resolver"
	"github.com/metacubex/mihomo/config"
	"github.com/metacubex/mihomo/constant"
	"github.com/metacubex/mihomo/hub"
	"github.com/metacubex/mihomo/hub/route"
	authStore "github.com/metacubex/mihomo/listener/auth"
	LC "github.com/metacubex/mihomo/listener/config"
	"github.com/metacubex/mihomo/log"
	"github.com/metacubex/mihomo/tunnel"
	"go.yaml.in/yaml/v3"
)

var (
	configMu      sync.Mutex
	currentConfig *config.Config

	errConfigNotApplied = errors.New("config is not applied")
	errNotInitialized   = errors.New("not initialized")
)

func defaultSetupParams() *SetupParams {
	return &SetupParams{
		TestURL:     defaultTestURL,
		SelectedMap: map[string]string{},
	}
}

// A missing test-url means the built-in probe, while an empty one keeps the
// URL already in force, so the defaults have to be in place before the decode.
func (params *SetupParams) UnmarshalJSON(data []byte) error {
	type wire SetupParams
	decoded := wire(*defaultSetupParams())
	if err := json.Unmarshal(data, &decoded); err != nil {
		return err
	}
	*params = SetupParams(decoded)
	return nil
}

var setupConfig = applyConfig

func handleSetupConfig(params *SetupParams) error {
	if !isInit.Load() {
		return errNotInitialized
	}
	return setupConfig(params)
}

func handleGetConfig(path string) (*config.RawConfig, error) {
	defer scheduleLoadMemoryRelease()
	buf, err := readCoreFile(path)
	if err != nil {
		return nil, err
	}
	return unmarshalRawConfig(buf)
}

func handleGetProxyDefinition(name string) (map[string]any, error) {
	raw, err := handleGetConfig(runningConfigPath())
	if err != nil {
		return nil, err
	}
	if proxy := lookupProxy(name); proxy != nil {
		if pdName := proxy.ProxyInfo().ProviderName; pdName != "" {
			pd, running := tunnel.ProvidersSnapshot()[pdName]
			mapping, declared := raw.ProxyProvider[pdName]
			if !running || !declared {
				return nil, nil
			}
			return provider.ProxyMapping(pd, mapping, name)
		}
	}
	for _, mapping := range raw.Proxy {
		if mapping["name"] == name {
			return mapping, nil
		}
	}
	return nil, nil
}

func handleValidateConfig(path string) error {
	raw, err := handleGetConfig(path)
	if err != nil {
		return err
	}
	if err := checkGroupFilters(raw); err != nil {
		return err
	}
	for index, message := range handleValidateProxies(raw.Proxy) {
		if message != "" {
			return fmt.Errorf("proxy %d: %s", index, message)
		}
	}
	return nil
}

func handleDecryptConfig(params DecryptConfigParams) (string, error) {
	buf, err := readCoreFile(params.Path)
	if err != nil {
		return "", err
	}
	buf, err = age.DecryptBytes(buf, params.AgeSecretKey)
	if err != nil {
		return "", err
	}
	return string(buf), nil
}

// mihomo writes the NTP time with settimeofday, which Android's app seccomp
// policy answers by killing the process rather than with EPERM.
var systemTimeWritable = runtime.GOOS != "android"

func loadConfig(path string) (*config.Config, error) {
	raw, err := loadRawConfig(path)
	if err != nil {
		return nil, err
	}
	cfg, err := parseRawConfig(raw)
	if err != nil {
		return nil, err
	}
	return withPlatformLimits(cfg), nil
}

func loadRawConfig(path string) (*config.RawConfig, error) {
	buf, err := readCoreFile(path)
	if err != nil {
		return nil, err
	}
	return config.UnmarshalRawConfig(buf)
}

func withPlatformLimits(cfg *config.Config) *config.Config {
	if cfg.NTP.WriteToSystem && !systemTimeWritable {
		log.Warnln("ntp write-to-system ignored: Android does not let apps set the system time")
		cfg.NTP.WriteToSystem = false
	}
	return cfg
}

func runningConfigPath() string {
	return filepath.Join(constant.Path.HomeDir(), "config.yaml")
}

// setupLoad is a config ready to apply with the routing it was built for.
type setupLoad struct {
	cfg                *config.Config
	subscription       rcx.SubscriptionLayer
	routes             rcx.AppliedRoutes
	strategyIssues     map[string]rcx.StrategyReport
	disableStrategyUDP map[string]bool
}

// loadSetupConfig builds the scenario's routes into the config, from the
// user layer the setup brings, else the one in force.
func loadSetupConfig(params *SetupParams) (setupLoad, error) {
	path := runningConfigPath()
	var raw *config.RawConfig
	var err error
	recordChains(nil, nil)
	var prepare func(root *yaml.Node)
	if len(params.Chains) > 0 {
		prepare = func(root *yaml.Node) { applyChains(root, params.Chains, params.MainGroupHint) }
	}
	switch {
	case params.Base != nil:
		raw, err = loadRawConfigWithBase(params.Base, path, prepare)
	case prepare != nil:
		raw, err = loadRawConfigPrepared(path, prepare)
	default:
		raw, err = loadRawConfig(path)
	}
	if err != nil {
		return setupLoad{}, err
	}
	// A scripted profile has no base; its manifest still sits beside the
	// original profile file, not the running config.
	manifestOwner := path
	if params.Base != nil {
		manifestOwner = params.Base.Path
	} else if params.PolicyPath != nil && *params.PolicyPath != "" {
		manifestOwner = *params.PolicyPath
	}
	load := setupLoad{subscription: rcxReadSubscription(manifestOwner)}
	user := rcxCurrentUser()
	if params.Rcx != nil {
		user = *params.Rcx
	}
	routes, key := rcx.ScenarioRoutes(load.subscription, user)
	withGroups, issues := injectStrategyGroups(raw, user)
	load.cfg, load.routes, err = parseRouted(withGroups, routes, key)
	if err != nil && withGroups != raw {
		// A local group that breaks the parse must not take the subscription down.
		load.cfg, load.routes, err = parseRouted(raw, routes, key)
	}
	load.strategyIssues = issues
	load.disableStrategyUDP = make(map[string]bool)
	for _, entry := range raw.ProxyGroup {
		if disabled, _ := entry["disable-udp"].(bool); disabled {
			if name, _ := entry["name"].(string); name != "" {
				load.disableStrategyUDP[name] = true
			}
		}
	}
	if err != nil {
		// Applying again would fail the same way, so the wanted routes count
		// as applied.
		load = setupLoad{routes: rcx.AppliedRoutes{Applied: true, Key: key}}
	}
	return load, err
}

func applyConfig(params *SetupParams) error {
	runtime.GC()
	configMu.Lock()
	defer configMu.Unlock()

	params = withLatestRoutingPolicy(params)
	siteLockGroupConfig.Store(nil)
	if params.SiteLocks != nil && (params.callSequence == 0 || params.callSequence >= lastSiteLockCall || params.Rcx == nil || params.Rcx.ProfileScope != appliedRCXProfileScope) {
		applySetupSiteLocks(params.SiteLocks)
		lastSiteLockCall = max(lastSiteLockCall, params.callSequence)
	}
	policy, err := loadProviderPolicy(params)
	if err != nil {
		return blockProviderPolicy(err)
	}
	setTestURL(params.TestURL)
	skipCertVerify.Store(params.SkipCertVerify)
	user := rcxCurrentUser()
	if params.Rcx != nil {
		user = *params.Rcx
	}
	load, err := loadSetupConfig(params)
	cfg := load.cfg
	if err != nil && (policy.enforced() || activeProviderPolicy.Load().enforced()) {
		return blockProviderPolicy(err)
	}
	if err != nil {
		// The fallback is what keeps the listeners serving while the host
		// reports the error, but it applies a config with no proxies in it.
		// From the UI that is indistinguishable from a subscription that went
		// dead: the profile still lists every node, every delay test answers
		// Timeout, and nothing routes. Name the real cause in the log.
		logError(
			"config apply failed, falling back to the built-in default - no proxies will be available: %v",
			err,
		)
		raw := config.DefaultRawConfig()
		if len(user.LockedGroups) > 0 {
			raw.Rule = []string{"MATCH,REJECT"}
		}
		fallback, fallbackErr := config.ParseRawConfig(raw)
		if fallbackErr != nil {
			return err
		}
		cfg = fallback
	}

	if policyErr := installProviderPolicy(policy); policyErr != nil {
		return blockProviderPolicy(policyErr)
	}
	appliedRCXProfileScope = user.ProfileScope
	attachScriptedGroups(cfg, load.disableStrategyUDP)
	useGroupStrategies(cfg.Proxies, cfg.Providers[provider.ReservedName], load.subscription, user, load.strategyIssues)
	currentConfig = cfg
	locks := groupLocksFor(user.LockedGroups, cfg.Proxies)
	// Rules and proxies are installed separately. Keep both profiles protected during the handover.
	if previous := activeGroupLocks.Load(); previous != nil && len(*previous) > 0 {
		both := maps.Clone(*previous)
		maps.Copy(both, locks)
		activeGroupLocks.Store(&both)
	} else {
		activeGroupLocks.Store(&locks)
	}
	hub.ApplyConfig(cfg)
	siteLockGroupConfig.Store(&cfg.Proxies)
	activeGroupLocks.Store(&locks)
	siteLockSniffing = false
	syncSiteLockSniffer()
	tunnel.SetMode(rcxSetUserMode(cfg.General.Mode))
	currentRuleTable.observe()
	patchSelectGroup(params.SelectedMap)
	bumpRouteEpoch()
	rcxApplyConfig(params.Rcx, load.subscription, load.routes)
	if params.Rcx != nil && err == nil {
		latestRCXPolicyCall = max(latestRCXPolicyCall, params.callSequence)
	}
	extensionManager.Applied()
	updateListeners(cfg)
	reconcileGeoUpdater()
	scheduleLoadMemoryRelease()
	return err
}

func updateConfig(params *UpdateParams) error {
	configMu.Lock()
	defer configMu.Unlock()
	if currentConfig == nil {
		return errConfigNotApplied
	}

	general := currentConfig.General
	if params.MixedPort != nil {
		general.MixedPort = *params.MixedPort
	}
	if params.AllowLan != nil {
		general.AllowLan = *params.AllowLan
	}
	if params.FindProcessMode != nil {
		general.FindProcessMode = *params.FindProcessMode
		tunnel.SetFindProcessMode(general.FindProcessMode)
	}
	if params.TCPConcurrent != nil {
		general.TCPConcurrent = *params.TCPConcurrent
		dialer.SetTcpConcurrent(general.TCPConcurrent)
	}
	if params.UnifiedDelay != nil {
		general.UnifiedDelay = *params.UnifiedDelay
		adapter.UnifiedDelay.Store(general.UnifiedDelay)
	}
	routeChange := routeUnchanged
	if params.Mode != nil {
		if *params.Mode == tunnel.Global && !activeProviderPolicy.Load().allowsGlobal() {
			return errors.New("provider policy does not allow GLOBAL; select an allowed node or use Rule mode")
		}
		if general.Mode != *params.Mode {
			routeChange = routeMoved
		}
		general.Mode = *params.Mode
		tunnel.SetMode(rcxSetUserMode(general.Mode))
	}
	if params.LogLevel != nil {
		general.LogLevel = *params.LogLevel
		log.SetLevel(general.LogLevel)
	}
	// Turning IPv6 on moves a direct dial to another exit address while the
	// route it takes stays the same.
	if params.IPv6 != nil {
		if general.IPv6 != *params.IPv6 {
			routeChange = routeReset
		}
		general.IPv6 = *params.IPv6
		resolver.DisableIPv6 = !general.IPv6
	}
	if params.Tun != nil {
		patchTun(&general.Tun, params.Tun)
	}
	patchController(params)
	if params.Authentication != nil {
		applyAuthentication(currentConfig, *params.Authentication)
	}
	if params.SkipCertVerify != nil {
		skipCertVerify.Store(*params.SkipCertVerify)
	}

	updateListeners(currentConfig)
	for geoType, link := range params.GeoXUrl {
		setGeoResourceUrl(geoType, link)
	}
	syncGeoUpdater(params.GeoAutoUpdate, params.GeoUpdateInterval)
	if routeChange != routeUnchanged {
		changeRoute(routeChange)
	}
	return nil
}

func patchTun(target *LC.Tun, params *tunSchema) {
	target.Enable = params.Enable
	if params.AutoRoute != nil {
		target.AutoRoute = *params.AutoRoute
	}
	if params.Device != nil {
		target.Device = *params.Device
	}
	if params.Stack != nil {
		target.Stack = *params.Stack
	}
}

func routeConfig(cfg *config.Config) *route.Config {
	controller := cfg.Controller
	routeCfg := &route.Config{
		Addr:        controller.ExternalController,
		TLSAddr:     controller.ExternalControllerTLS,
		UnixAddr:    controller.ExternalControllerUnix,
		PipeAddr:    controller.ExternalControllerPipe,
		RoutingMark: controller.ExternalControllerRoutingMark,
		Secret:      controller.Secret,
		DohServer:   controller.ExternalDohServer,
		IsDebug:     cfg.General.LogLevel == log.DEBUG,
		Cors: route.Cors{
			AllowOrigins:        controller.Cors.AllowOrigins,
			AllowPrivateNetwork: controller.Cors.AllowPrivateNetwork,
		},
	}
	if cfg.TLS != nil {
		routeCfg.Certificate = cfg.TLS.Certificate
		routeCfg.PrivateKey = cfg.TLS.PrivateKey
		routeCfg.ClientAuthType = cfg.TLS.ClientAuthType
		routeCfg.ClientAuthCert = cfg.TLS.ClientAuthCert
		routeCfg.EchKey = cfg.TLS.EchKey
	}
	return routeCfg
}

func patchController(params *UpdateParams) {
	controller := currentConfig.Controller
	address, secret := controller.ExternalController, controller.Secret
	if params.ExternalController != nil {
		address = *params.ExternalController
	}
	if params.Secret != nil {
		secret = *params.Secret
	}
	if address == controller.ExternalController && secret == controller.Secret {
		return
	}
	controller.ExternalController, controller.Secret = address, secret
	route.ReCreateServer(routeConfig(currentConfig))
}

func applyAuthentication(cfg *config.Config, authentication []string) {
	users := make([]auth.AuthUser, 0, len(authentication))
	for _, line := range authentication {
		if user, pass, found := strings.Cut(line, ":"); found {
			users = append(users, auth.AuthUser{User: user, Pass: pass})
		}
	}
	cfg.General.Authentication = authentication
	cfg.Users = users
	authStore.Default.SetAuthenticator(auth.NewAuthenticator(users))
	if len(users) > 0 {
		// A loopback exemption would let any local app bypass the credentials.
		cfg.General.SkipAuthPrefixes = nil
		inbound.SetSkipAuthPrefixes(nil)
	}
}
