package core

import (
	"errors"
	"fmt"
	"maps"
	"net"
	"net/netip"
	"net/url"
	"os"
	"path/filepath"
	"slices"
	"strconv"
	"strings"

	"github.com/metacubex/mihomo/adapter"
	"github.com/metacubex/mihomo/adapter/outbound"
	"github.com/metacubex/mihomo/adapter/outboundgroup"
	"github.com/metacubex/mihomo/adapter/provider"
	"github.com/metacubex/mihomo/common/orderedmap"
	"github.com/metacubex/mihomo/common/structure"
	"github.com/metacubex/mihomo/common/utils"
	"github.com/metacubex/mihomo/component/cidr"
	"github.com/metacubex/mihomo/component/fakeip"
	"github.com/metacubex/mihomo/component/resolver"
	"github.com/metacubex/mihomo/component/trie"
	"github.com/metacubex/mihomo/config"
	C "github.com/metacubex/mihomo/constant"
	P "github.com/metacubex/mihomo/constant/provider"
	snifferTypes "github.com/metacubex/mihomo/constant/sniffer"
	"github.com/metacubex/mihomo/dns"
	"github.com/metacubex/mihomo/listener"
	R "github.com/metacubex/mihomo/rules"
	RB "github.com/metacubex/mihomo/rules/bundle"
	RC "github.com/metacubex/mihomo/rules/common"
	RP "github.com/metacubex/mihomo/rules/provider"
)

// validateConfigFile reads a profile and answers whether the Core could apply
// it. A parser panic on a subscription must fail the import, not the Core.
func validateConfigFile(path string) (err error) {
	defer func() {
		if recovered := recover(); recovered != nil {
			logError("validateConfig panic: %v", recovered)
			err = fmt.Errorf("validation failed: %v", recovered)
		}
	}()
	raw, err := handleGetConfig(path)
	if err != nil {
		return err
	}
	// The load injects the user's local strategy groups before parsing, so a
	// rule that targets one has to validate against the same body.
	withGroups, _ := injectStrategyGroups(raw, rcxCurrentUser())
	err = validateRawConfig(withGroups)
	if err == nil || withGroups == raw {
		return err
	}
	// The load drops local groups that break the parse and applies the profile
	// without them, so only the profile's own errors may fail the import.
	if plainErr := validateRawConfig(raw); plainErr == nil {
		return nil
	} else {
		return plainErr
	}
}

// validateRawConfig answers whether the Core could apply this config, without
// building the runtime objects that fetch or download. config.ParseRawConfig
// downloads GeoIP/GeoSite/ASN data as soon as a rule needs it, so rules that
// need geodata are checked for shape and target only; the apply path checks
// their membership once the data is present.
func validateRawConfig(raw *config.RawConfig) error {
	if err := checkGroupFilters(raw); err != nil {
		return err
	}
	out := newValidatedOutbounds()
	defer out.close()
	if err := out.addProxies(raw.Proxy); err != nil {
		return err
	}
	if err := out.addProxyProviders(raw.ProxyProvider); err != nil {
		return err
	}
	if err := out.addGroups(raw.ProxyGroup); err != nil {
		return err
	}
	out.addGlobal()
	if err := out.validateDialerProxies(); err != nil {
		return err
	}
	ruleProviders, err := validateRuleProviders(raw)
	if err != nil {
		return err
	}
	if err := validateRules(raw, out.proxies, ruleProviders); err != nil {
		return err
	}
	if err := validateDNS(raw, ruleProviders); err != nil {
		return err
	}
	if err := validateTunnels(raw, out.proxies); err != nil {
		return err
	}
	if err := validateListeners(raw); err != nil {
		return err
	}
	if err := validateSniffer(raw, ruleProviders); err != nil {
		return err
	}
	if err := validateHosts(raw); err != nil {
		return err
	}
	return validateController(raw)
}

// parseProxyIsolated builds a proxy the way the config load does, but keeps a
// tailscale or easytier proxy from registering over a running proxy of the
// same name: those register a DNS client at build time and drop the name's
// entry on Close.
func parseProxyIsolated(mapping map[string]any) (C.Proxy, string, error) {
	name, _ := mapping["name"].(string)
	probe := mapping
	switch mapping["type"] {
	case "tailscale", "easytier":
		probe = maps.Clone(mapping)
		probe["name"] = name + validationNameSuffix
	}
	proxy, err := adapter.ParseProxy(probe)
	if err != nil {
		return nil, strings.ReplaceAll(err.Error(), validationNameSuffix, ""), err
	}
	return proxy, "", nil
}

type validatedOutbounds struct {
	proxies    map[string]C.Proxy
	providers  map[string]P.ProxyProvider
	allProxies []string
	// allProviders is the sorted provider list the group parser expands
	// include-all-providers from.
	allProviders []string
	groups       map[string]struct{}
	parsed       []C.Proxy
}

func newValidatedOutbounds() *validatedOutbounds {
	return &validatedOutbounds{
		proxies: map[string]C.Proxy{
			"DIRECT":      adapter.NewProxy(outbound.NewDirect()),
			"REJECT":      adapter.NewProxy(outbound.NewReject()),
			"REJECT-DROP": adapter.NewProxy(outbound.NewRejectDrop()),
			"COMPATIBLE":  adapter.NewProxy(outbound.NewCompatible()),
			"PASS":        adapter.NewProxy(outbound.NewPass()),
			"PASS-RULE":   adapter.NewProxy(outbound.NewPassRule()),
		},
		providers: make(map[string]P.ProxyProvider),
		groups:    make(map[string]struct{}),
	}
}

func (o *validatedOutbounds) close() {
	for _, proxy := range o.parsed {
		_ = proxy.Close()
	}
	for _, pd := range o.providers {
		if inline, ok := pd.(*provider.InlineProvider); ok {
			for _, proxy := range inline.Proxies() {
				_ = proxy.Close()
			}
		}
		if closer, ok := pd.(interface{ Close() error }); ok {
			_ = closer.Close()
		}
	}
}

func (o *validatedOutbounds) addProxies(mappings []map[string]any) error {
	for index, mapping := range mappings {
		proxy, message, err := parseProxyIsolated(mapping)
		if err != nil {
			return fmt.Errorf("proxy %d: %s", index, message)
		}
		name := strings.TrimSuffix(proxy.Name(), validationNameSuffix)
		if _, exists := o.proxies[name]; exists {
			_ = proxy.Close()
			return fmt.Errorf("proxy %d (%q): duplicate name", index, name)
		}
		o.proxies[name] = proxy
		o.parsed = append(o.parsed, proxy)
		o.allProxies = append(o.allProxies, name)
	}
	slices.Sort(o.allProxies)
	return nil
}

func (o *validatedOutbounds) addProxyProviders(mappings map[string]map[string]any) error {
	for _, name := range slices.Sorted(maps.Keys(mappings)) {
		if name == provider.ReservedName {
			return fmt.Errorf("proxy provider %q: the name is reserved", name)
		}
		pd, err := provider.ParseProxyProvider(name, isolatedProviderMapping(mappings[name]), nil)
		if err != nil {
			return fmt.Errorf("proxy provider %q: %w", name, err)
		}
		o.providers[name] = pd
		o.allProviders = append(o.allProviders, name)
	}
	slices.Sort(o.allProviders)
	return nil
}

// isolatedProviderMapping renames the proxies the validation build would
// register under a live name, and turns health checks off so building an
// inline provider cannot start one. Everything else is passed through, so the
// provider is still rejected exactly where the load would reject it.
func isolatedProviderMapping(mapping map[string]any) map[string]any {
	needsClone := false
	if healthCheck, ok := mapping["health-check"].(map[string]any); ok {
		switch enabled := healthCheck["enable"].(type) {
		case bool:
			needsClone = enabled
		case string:
			needsClone = enabled == "true"
		}
	}
	var payload []any
	switch raw := mapping["payload"].(type) {
	case []any:
		payload = raw
	case []map[string]any:
		payload = make([]any, len(raw))
		for i, item := range raw {
			payload[i] = item
		}
	}
	for _, item := range payload {
		if proxyMapping, ok := item.(map[string]any); ok && isolatedProxyType(proxyMapping["type"]) {
			needsClone = true
		}
	}
	if !needsClone {
		return mapping
	}
	cloned := maps.Clone(mapping)
	if healthCheck, ok := cloned["health-check"].(map[string]any); ok {
		healthCheck = maps.Clone(healthCheck)
		healthCheck["enable"] = false
		cloned["health-check"] = healthCheck
	}
	if payload != nil {
		clonedPayload := make([]any, len(payload))
		for i, item := range payload {
			proxyMapping, ok := item.(map[string]any)
			if !ok || !isolatedProxyType(proxyMapping["type"]) {
				clonedPayload[i] = item
				continue
			}
			proxyMapping = maps.Clone(proxyMapping)
			if name, ok := proxyMapping["name"].(string); ok {
				proxyMapping["name"] = name + validationNameSuffix
			}
			clonedPayload[i] = proxyMapping
		}
		cloned["payload"] = clonedPayload
	}
	return cloned
}

func isolatedProxyType(value any) bool {
	switch value {
	case "tailscale", "easytier":
		return true
	}
	return false
}

func (o *validatedOutbounds) addGroups(mappings []map[string]any) error {
	ordered, err := sortGroupsByDependency(mappings)
	if err != nil {
		return err
	}
	for _, mapping := range ordered {
		name := fmt.Sprint(mapping["name"])
		group, err := outboundgroup.ParseProxyGroup(mapping, o.proxies, o.providers, o.allProxies, o.allProviders)
		if err != nil {
			return fmt.Errorf("proxy group %q: %w", name, err)
		}
		if _, exists := o.proxies[group.Name()]; exists {
			return fmt.Errorf("proxy group %q: duplicate name", group.Name())
		}
		o.proxies[group.Name()] = adapter.NewProxy(group)
		o.groups[group.Name()] = struct{}{}
	}
	return nil
}

// The load adds a GLOBAL selector after the groups, and overwrites a proxy of
// that name. Dialer and tunnel targets are checked after that point.
func (o *validatedOutbounds) addGlobal() {
	if _, defined := o.groups[globalProxyName]; defined {
		return
	}
	o.proxies[globalProxyName] = adapter.NewProxy(outbound.NewCompatible())
}

// sortGroupsByDependency puts a group after every group it lists, the order
// the config load parses them in. A loop is reported instead of being parsed
// in file order, where the missing member would fail with a less useful error.
func sortGroupsByDependency(groups []map[string]any) ([]map[string]any, error) {
	decoder := structure.NewDecoder(structure.Option{TagName: "group", WeaklyTypedInput: true})
	type groupNode struct {
		mapping    map[string]any
		proxies    []string
		dependents []string
		indegree   int
	}
	nodes := make(map[string]*groupNode, len(groups))
	order := make([]string, 0, len(groups))
	for index, mapping := range groups {
		option := outboundgroup.GroupCommonOption{}
		if err := decoder.Decode(mapping, &option); err != nil {
			return nil, fmt.Errorf("proxy group %q: %w", option.Name, err)
		}
		if option.Name == "" {
			return nil, fmt.Errorf("proxy group %d: missing name", index)
		}
		if _, duplicate := nodes[option.Name]; duplicate {
			return nil, fmt.Errorf("proxy group %q: duplicate name", option.Name)
		}
		nodes[option.Name] = &groupNode{mapping: mapping, proxies: option.Proxies}
		order = append(order, option.Name)
	}
	for _, name := range order {
		node := nodes[name]
		for _, member := range node.proxies {
			target, ok := nodes[member]
			if !ok {
				continue
			}
			node.indegree++
			target.dependents = append(target.dependents, name)
		}
	}
	queue := make([]string, 0, len(order))
	for _, name := range order {
		if nodes[name].indegree == 0 {
			queue = append(queue, name)
		}
	}
	sorted := make([]map[string]any, 0, len(groups))
	for len(queue) > 0 {
		name := queue[0]
		queue = queue[1:]
		sorted = append(sorted, nodes[name].mapping)
		for _, dependent := range nodes[name].dependents {
			nodes[dependent].indegree--
			if nodes[dependent].indegree == 0 {
				queue = append(queue, dependent)
			}
		}
	}
	if len(sorted) == len(groups) {
		return sorted, nil
	}
	loop := make([]string, 0, len(groups)-len(sorted))
	for _, name := range order {
		if nodes[name].indegree > 0 {
			loop = append(loop, name)
		}
	}
	return nil, fmt.Errorf("proxy groups form a loop: %s", strings.Join(loop, ", "))
}

func (o *validatedOutbounds) validateDialerProxies() error {
	graph := make(map[string]string)
	for _, name := range slices.Sorted(maps.Keys(o.proxies)) {
		dialer := o.proxies[name].ProxyInfo().DialerProxy
		if dialer == "" {
			continue
		}
		if _, exists := o.proxies[dialer]; !exists {
			return fmt.Errorf("proxy [%s] dialer-proxy [%s] not found", name, dialer)
		}
		graph[name] = dialer
	}
	const onPath, acyclic = 1, 2
	state := make(map[string]uint8, len(graph))
	var path []string
	for _, name := range slices.Sorted(maps.Keys(graph)) {
		path = path[:0]
		for current, ok := name, true; ok && state[current] != acyclic; current, ok = graph[current] {
			if state[current] == onPath {
				return fmt.Errorf("proxy [%s] has circular dialer-proxy dependency", name)
			}
			state[current] = onPath
			path = append(path, current)
		}
		for _, p := range path {
			state[p] = acyclic
		}
	}
	return nil
}

func validateRuleProviders(raw *config.RawConfig) (map[string]P.RuleProvider, error) {
	providers := make(map[string]P.RuleProvider, len(raw.RuleProvider))
	for _, name := range slices.Sorted(maps.Keys(raw.RuleProvider)) {
		mapping := raw.RuleProvider[name]
		if err := validateInlineRuleProvider(name, mapping); err != nil {
			return nil, err
		}
		rp, err := RP.ParseRuleProvider(name, mapping, safeParseRule, RB.MakeBundleFile)
		if err != nil {
			return nil, fmt.Errorf("rule provider %q: %w", name, err)
		}
		providers[name] = rp
	}
	return providers, nil
}

// The provider parsers log an unparsable inline entry and keep going, so an
// inline provider would otherwise validate while losing rules.
func validateInlineRuleProvider(name string, mapping map[string]any) error {
	if mapping["type"] != "inline" {
		return nil
	}
	schema := struct {
		Behavior string   `provider:"behavior"`
		Payload  []string `provider:"payload"`
	}{}
	decoder := structure.NewDecoder(structure.Option{TagName: "provider", WeaklyTypedInput: true})
	if err := decoder.Decode(mapping, &schema); err != nil {
		return fmt.Errorf("rule provider %q: %w", name, err)
	}
	behavior, err := P.ParseBehavior(schema.Behavior)
	if err != nil {
		return fmt.Errorf("rule provider %q: %w", name, err)
	}
	switch behavior {
	case P.Domain:
		builder := &trie.DomainSetBuilder{}
		for index, rule := range schema.Payload {
			if rule == "" {
				continue
			}
			if strings.ContainsRune(rule, '/') {
				return fmt.Errorf("rule provider %q: payload[%d]: invalid domain %q: slash is not allowed", name, index, rule)
			}
			if err := builder.Insert(rule); err != nil {
				return fmt.Errorf("rule provider %q: payload[%d]: %w", name, index, err)
			}
		}
	case P.IPCIDR:
		set := cidr.NewIpCidrSet()
		for index, rule := range schema.Payload {
			if rule == "" {
				continue
			}
			if err := set.AddIpCidrForString(rule); err != nil {
				return fmt.Errorf("rule provider %q: payload[%d] %q: %w", name, index, rule, err)
			}
		}
		if err := set.Merge(); err != nil {
			return fmt.Errorf("rule provider %q: payload: %w", name, err)
		}
	default:
		for index, rule := range schema.Payload {
			if rule == "" {
				continue
			}
			tp, payload, target, params := RC.ParseRulePayload(rule, false)
			switch tp {
			case "MATCH", "RULE-SET", "SUB-RULE":
				return fmt.Errorf("rule provider %q: payload[%d]: unsupported rule type on classical rule-set: %s", name, index, tp)
			}
			if ruleNeedsGeodata(tp, payload) {
				continue
			}
			if _, err := R.ParseRule(tp, payload, target, params, nil); err != nil {
				return fmt.Errorf("rule provider %q: payload[%d] %q: %w", name, index, rule, err)
			}
		}
	}
	return nil
}

func validateRules(raw *config.RawConfig, proxies map[string]C.Proxy, ruleProviders map[string]P.RuleProvider) error {
	subRuleNames := make(map[string]struct{}, len(raw.SubRules))
	subRules := make(map[string][]C.Rule, len(raw.SubRules))
	for name := range raw.SubRules {
		if name == "" {
			return errors.New("sub-rule name is empty")
		}
		subRuleNames[name] = struct{}{}
		subRules[name] = nil
	}
	for _, name := range slices.Sorted(maps.Keys(raw.SubRules)) {
		format := fmt.Sprintf("sub-rules[%s]", name)
		if err := validateRuleLines(raw.SubRules[name], format, proxies, ruleProviders, subRules, subRuleNames); err != nil {
			return err
		}
	}
	if err := validateSubRuleCycles(raw.SubRules); err != nil {
		return err
	}
	return validateRuleLines(raw.Rule, "rules", proxies, ruleProviders, subRules, subRuleNames)
}

func validateRuleLines(lines []string, format string, proxies map[string]C.Proxy, ruleProviders map[string]P.RuleProvider, subRules map[string][]C.Rule, subRuleNames map[string]struct{}) error {
	for index, line := range lines {
		tp, payload, target, params := RC.ParseRulePayload(line, true)
		if target == "" {
			return fmt.Errorf("%s[%d] [%s] error: format invalid", format, index, line)
		}
		if tp == "SUB-RULE" {
			if _, ok := subRuleNames[target]; !ok {
				return fmt.Errorf("%s[%d] [%s] error: sub-rule [%s] not found", format, index, line, target)
			}
		} else if _, ok := proxies[target]; !ok {
			return fmt.Errorf("%s[%d] [%s] error: proxy [%s] not found", format, index, line, target)
		}
		if ruleNeedsGeodata(tp, payload) {
			continue
		}
		parsed, err := R.ParseRule(tp, payload, target, params, subRules)
		if err != nil {
			return fmt.Errorf("%s[%d] [%s] error: %w", format, index, line, err)
		}
		for _, name := range parsed.ProviderNames() {
			if _, ok := ruleProviders[name]; !ok {
				return fmt.Errorf("%s[%d] [%s] error: rule set [%s] not found", format, index, line, name)
			}
		}
	}
	return nil
}

func validateSubRuleCycles(subRules map[string][]string) error {
	edges := make(map[string][]string, len(subRules))
	for name, lines := range subRules {
		for _, line := range lines {
			tp, _, target, _ := RC.ParseRulePayload(line, true)
			if tp == "SUB-RULE" {
				edges[name] = append(edges[name], target)
			}
		}
	}
	const onPath, acyclic = 1, 2
	state := make(map[string]uint8, len(subRules))
	var path []string
	var visit func(name string) error
	visit = func(name string) error {
		state[name] = onPath
		path = append(path, name)
		for _, next := range edges[name] {
			switch state[next] {
			case onPath:
				path = append(path, next)
				return fmt.Errorf("sub-rule error: circular references [%s]", strings.Join(path, "->"))
			case 0:
				if err := visit(next); err != nil {
					return err
				}
			}
		}
		path = path[:len(path)-1]
		state[name] = acyclic
		return nil
	}
	for _, name := range slices.Sorted(maps.Keys(subRules)) {
		if state[name] == 0 {
			if err := visit(name); err != nil {
				return err
			}
		}
	}
	return nil
}

// ruleNeedsGeodata reports the rules config.ParseRawConfig would load
// GeoIP/GeoSite/ASN data for. Logical rules embed their inner rule text in the
// payload, so the marker is looked for anywhere in it.
func ruleNeedsGeodata(tp, payload string) bool {
	switch tp {
	case "GEOSITE", "IP-ASN", "SRC-IP-ASN":
		return true
	case "GEOIP", "SRC-GEOIP":
		return !strings.EqualFold(strings.TrimSpace(payload), "lan")
	}
	upper := strings.ToUpper(payload)
	return strings.Contains(upper, "GEOIP,") || strings.Contains(upper, "GEOSITE,") || strings.Contains(upper, "IP-ASN,")
}

// safeParseRule keeps the rule provider parsers away from geodata too: a
// geodata rule becomes a placeholder, and its own payload check runs in
// validateInlineRuleProvider.
func safeParseRule(tp, payload, target string, params []string, subRules map[string][]C.Rule) (C.Rule, error) {
	if ruleNeedsGeodata(tp, payload) {
		return RC.NewMatch(target), nil
	}
	return R.ParseRule(tp, payload, target, params, subRules)
}

func validateDNS(raw *config.RawConfig, ruleProviders map[string]P.RuleProvider) error {
	cfg := raw.DNS
	parse := dns.ParseNameServer
	if parse == nil {
		return errors.New("dns: the nameserver parser is unavailable")
	}
	if cfg.Enable && len(cfg.NameServer) == 0 {
		return errors.New("dns: nameserver cannot be empty while dns is enabled")
	}
	if cfg.RespectRules && len(cfg.ProxyServerNameserver) == 0 {
		return errors.New("dns: proxy-server-nameserver cannot be empty while respect-rules is enabled")
	}
	if cfg.ServeExpiredTTL > 30*24*60*60 {
		return fmt.Errorf("dns: serve-expired-ttl must be at most %d seconds, got %d", 30*24*60*60, cfg.ServeExpiredTTL)
	}
	if maxTimeout := uint(resolver.DefaultDNSTimeout.Milliseconds()); cfg.ServeExpiredClientTimeout > maxTimeout {
		return fmt.Errorf("dns: serve-expired-client-timeout must be at most %d milliseconds, got %d", maxTimeout, cfg.ServeExpiredClientTimeout)
	}
	for _, list := range []struct {
		name    string
		servers []string
	}{
		{"nameserver", cfg.NameServer},
		{"fallback", cfg.Fallback},
		{"proxy-server-nameserver", cfg.ProxyServerNameserver},
		{"direct-nameserver", cfg.DirectNameServer},
	} {
		if _, err := parse(list.servers); err != nil {
			return fmt.Errorf("dns.%s: %w", list.name, err)
		}
	}
	if err := validateNameServerPolicy("dns.nameserver-policy", cfg.NameServerPolicy, ruleProviders, parse); err != nil {
		return err
	}
	if err := validateNameServerPolicy("dns.proxy-server-nameserver-policy", cfg.ProxyServerNameserverPolicy, ruleProviders, parse); err != nil {
		return err
	}
	if cfg.ProxyServerNameserverPolicy != nil && cfg.ProxyServerNameserverPolicy.Len() != 0 && len(cfg.ProxyServerNameserver) == 0 {
		return errors.New("dns: proxy-server-nameserver cannot be empty while proxy-server-nameserver-policy is set")
	}
	if len(cfg.DefaultNameserver) == 0 {
		return errors.New("dns: default-nameserver needs at least one nameserver")
	}
	defaultServers, err := parse(cfg.DefaultNameserver)
	if err != nil {
		return fmt.Errorf("dns.default-nameserver: %w", err)
	}
	for index, server := range defaultServers {
		if !nameserverIsPureIP(server) {
			return fmt.Errorf("dns.default-nameserver[%d]: must be a pure IP address", index)
		}
	}
	fake4 := netip.Prefix{}
	if cfg.FakeIPRange != "" {
		fake4, err = netip.ParsePrefix(cfg.FakeIPRange)
		if err != nil {
			return fmt.Errorf("dns.fake-ip-range: %w", err)
		}
		if !fake4.Addr().Is4() {
			return errors.New("dns.fake-ip-range: must be an IPv4 prefix")
		}
	}
	fake6 := netip.Prefix{}
	if raw.IPv6 && systemIPv6() && cfg.FakeIPRange6 != "" {
		fake6, err = netip.ParsePrefix(cfg.FakeIPRange6)
		if err != nil {
			return fmt.Errorf("dns.fake-ip-range6: %w", err)
		}
		if !fake6.Addr().Is6() {
			return errors.New("dns.fake-ip-range6: must be an IPv6 prefix")
		}
	}
	if cfg.EnhancedMode == C.DNSFakeIP {
		if !fake4.IsValid() && !fake6.IsValid() {
			return errors.New("dns: fake-ip-range and fake-ip-range6 cannot both be empty in fake-ip mode")
		}
		if cfg.FakeIPFilterMode == C.FilterRule {
			if err := validateFakeIPRules(cfg.FakeIPFilter, ruleProviders); err != nil {
				return err
			}
		} else if err := validateDomainMatchers(cfg.FakeIPFilter, "dns.fake-ip-filter", ruleProviders); err != nil {
			return err
		}
	}
	if len(cfg.Fallback) != 0 {
		if len(cfg.FallbackFilter.IPCIDR) > 0 {
			set := cidr.NewIpCidrSet()
			for index, entry := range cfg.FallbackFilter.IPCIDR {
				if err := set.AddIpCidrForString(entry); err != nil {
					return fmt.Errorf("dns.fallback-filter.ipcidr[%d]: %w", index, err)
				}
			}
			if err := set.Merge(); err != nil {
				return fmt.Errorf("dns.fallback-filter.ipcidr: %w", err)
			}
		}
		if len(cfg.FallbackFilter.Domain) > 0 {
			builder := &trie.DomainSetBuilder{}
			for index, domain := range cfg.FallbackFilter.Domain {
				if err := builder.Insert(domain); err != nil {
					return fmt.Errorf("dns.fallback-filter.domain[%d]: %w", index, err)
				}
			}
		}
	}
	return nil
}

func validateNameServerPolicy(name string, policy *orderedmap.OrderedMap[string, any], ruleProviders map[string]P.RuleProvider, parse func([]string) ([]dns.NameServer, error)) error {
	if policy == nil {
		return nil
	}
	for pair := policy.Oldest(); pair != nil; pair = pair.Next() {
		if pair.Value == nil {
			return fmt.Errorf("%s[%q]: nameserver list is empty", name, pair.Key)
		}
		servers, err := utils.ToStringSlice(pair.Value)
		if err != nil {
			return fmt.Errorf("%s[%q]: %w", name, pair.Key, err)
		}
		if _, err := parse(servers); err != nil {
			return fmt.Errorf("%s[%q]: %w", name, pair.Key, err)
		}
		lower := strings.ToLower(pair.Key)
		switch {
		case strings.HasPrefix(lower, "geosite:"):
			for _, site := range strings.Split(pair.Key[len("geosite:"):], ",") {
				if strings.TrimSpace(site) == "" {
					return fmt.Errorf("%s[%q]: empty geosite name", name, pair.Key)
				}
			}
		case strings.HasPrefix(lower, "rule-set:"):
			for _, setName := range strings.Split(pair.Key[len("rule-set:"):], ",") {
				rp, ok := ruleProviders[setName]
				if !ok {
					return fmt.Errorf("%s[%q]: rule-set %q not found", name, pair.Key, setName)
				}
				if rp.Behavior() == P.IPCIDR {
					return fmt.Errorf("%s[%q]: rule-set %q must be domain or classical", name, pair.Key, setName)
				}
			}
		case strings.Contains(pair.Key, ","):
			for _, domain := range strings.Split(pair.Key, ",") {
				if _, err := trie.ValidAndSplitDomain(domain); err != nil {
					return fmt.Errorf("%s[%q]: %w", name, pair.Key, err)
				}
			}
		default:
			if _, err := trie.ValidAndSplitDomain(pair.Key); err != nil {
				return fmt.Errorf("%s[%q]: %w", name, pair.Key, err)
			}
		}
	}
	return nil
}

func nameserverIsPureIP(server dns.NameServer) bool {
	if server.Net == "system" {
		return true
	}
	if host, _, err := net.SplitHostPort(server.Addr); err == nil && net.ParseIP(host) != nil {
		return true
	}
	parsed, err := url.Parse(server.Addr)
	if err != nil {
		return false
	}
	if net.ParseIP(parsed.Host) != nil {
		return true
	}
	host, _, err := net.SplitHostPort(parsed.Host)
	return err == nil && net.ParseIP(host) != nil
}

// systemIPv6 mirrors mihomo's verifyIP6, which decides whether fake-ip-range6
// is parsed at all before the DNS config is built.
func systemIPv6() bool {
	if skip, _ := strconv.ParseBool(os.Getenv("SKIP_SYSTEM_IPV6_CHECK")); skip {
		return true
	}
	addrs, err := net.InterfaceAddrs()
	if err != nil {
		return true
	}
	for _, addr := range addrs {
		prefix, err := netip.ParsePrefix(addr.String())
		if err != nil {
			continue
		}
		if a := prefix.Addr().Unmap(); a.Is6() && a.IsGlobalUnicast() {
			return true
		}
	}
	return false
}

func validateFakeIPRules(lines []string, ruleProviders map[string]P.RuleProvider) error {
	for index, line := range lines {
		tp, payload, action, params := RC.ParseRulePayload(line, true)
		action = strings.ToLower(action)
		if action != fakeip.UseFakeIP && action != fakeip.UseRealIP {
			return fmt.Errorf("dns.fake-ip-filter[%d] [%s]: invalid action %q, must be %q or %q", index, line, action, fakeip.UseFakeIP, fakeip.UseRealIP)
		}
		if tp == "RULE-SET" {
			rp, ok := ruleProviders[payload]
			if !ok {
				return fmt.Errorf("dns.fake-ip-filter[%d] [%s]: rule-set %q not found", index, line, payload)
			}
			if rp.Behavior() == P.IPCIDR {
				return fmt.Errorf("dns.fake-ip-filter[%d] [%s]: rule-set behavior must be domain or classical", index, line)
			}
		}
		if ruleNeedsGeodata(tp, payload) {
			if tp != "GEOSITE" {
				return fmt.Errorf("dns.fake-ip-filter[%d] [%s]: rule type %s is not supported, only domain-based rules allowed", index, line, tp)
			}
			continue
		}
		parsed, err := R.ParseRule(tp, payload, action, params, nil)
		if err != nil {
			return fmt.Errorf("dns.fake-ip-filter[%d] [%s]: %w", index, line, err)
		}
		if !isDomainRule(parsed.RuleType()) && parsed.RuleType() != C.MATCH {
			return fmt.Errorf("dns.fake-ip-filter[%d] [%s]: rule type %q is not supported, only domain-based rules allowed", index, line, tp)
		}
	}
	return nil
}

func isDomainRule(ruleType C.RuleType) bool {
	switch ruleType {
	case C.Domain, C.DomainSuffix, C.DomainKeyword, C.DomainRegex, C.DomainWildcard, C.GEOSITE, C.RuleSet:
		return true
	}
	return false
}

func validateDomainMatchers(entries []string, name string, ruleProviders map[string]P.RuleProvider) error {
	builder := &trie.DomainSetBuilder{}
	for index, entry := range entries {
		lower := strings.ToLower(entry)
		switch {
		case strings.HasPrefix(lower, "geosite:"):
			for _, site := range strings.Split(entry[len("geosite:"):], ",") {
				if strings.TrimSpace(site) == "" {
					return fmt.Errorf("%s[%d] %q: empty geosite name", name, index, entry)
				}
			}
		case strings.HasPrefix(lower, "rule-set:"):
			for _, setName := range strings.Split(entry[len("rule-set:"):], ",") {
				rp, ok := ruleProviders[setName]
				if !ok {
					return fmt.Errorf("%s[%d] %q: rule-set %q not found", name, index, entry, setName)
				}
				if rp.Behavior() == P.IPCIDR {
					return fmt.Errorf("%s[%d] %q: rule-set behavior must be domain or classical", name, index, entry)
				}
			}
		default:
			if err := builder.Insert(entry); err != nil {
				return fmt.Errorf("%s[%d]: %w", name, index, err)
			}
		}
	}
	return nil
}

func validateIPCIDRMatchers(entries []string, name string, ruleProviders map[string]P.RuleProvider) error {
	set := cidr.NewIpCidrSet()
	for index, entry := range entries {
		lower := strings.ToLower(entry)
		switch {
		case strings.HasPrefix(lower, "geoip:"):
			for _, country := range strings.Split(entry[len("geoip:"):], ",") {
				if strings.TrimSpace(country) == "" {
					return fmt.Errorf("%s[%d] %q: empty geoip code", name, index, entry)
				}
			}
		case strings.HasPrefix(lower, "rule-set:"):
			for _, setName := range strings.Split(entry[len("rule-set:"):], ",") {
				rp, ok := ruleProviders[setName]
				if !ok {
					return fmt.Errorf("%s[%d] %q: rule-set %q not found", name, index, entry, setName)
				}
				if rp.Behavior() == P.Domain {
					return fmt.Errorf("%s[%d] %q: rule-set behavior must be ipcidr or classical", name, index, entry)
				}
			}
		default:
			if err := set.AddIpCidrForString(entry); err != nil {
				return fmt.Errorf("%s[%d]: %w", name, index, err)
			}
		}
	}
	if !set.IsEmpty() {
		if err := set.Merge(); err != nil {
			return fmt.Errorf("%s: %w", name, err)
		}
	}
	return nil
}

func validateSniffer(raw *config.RawConfig, ruleProviders map[string]P.RuleProvider) error {
	cfg := raw.Sniffer
	if len(cfg.Sniff) != 0 {
		for _, name := range slices.Sorted(maps.Keys(cfg.Sniff)) {
			if _, err := utils.NewUnsignedRangesFromList[uint16](cfg.Sniff[name].Ports); err != nil {
				return fmt.Errorf("sniffer.sniff[%q]: %w", name, err)
			}
			if !snifferTypeKnown(name) {
				return fmt.Errorf("sniffer.sniff[%q]: unknown sniffer", name)
			}
		}
	} else {
		if _, err := utils.NewUnsignedRangesFromList[uint16](cfg.Ports); err != nil {
			return fmt.Errorf("sniffer.port-whitelist: %w", err)
		}
		for index, name := range cfg.Sniffing {
			if !snifferTypeKnown(name) {
				return fmt.Errorf("sniffer.sniffing[%d]: unknown sniffer %q", index, name)
			}
		}
	}
	if err := validateDomainMatchers(cfg.ForceDomain, "sniffer.force-domain", ruleProviders); err != nil {
		return err
	}
	if err := validateIPCIDRMatchers(cfg.SkipSrcAddress, "sniffer.skip-src-address", ruleProviders); err != nil {
		return err
	}
	if err := validateIPCIDRMatchers(cfg.SkipDstAddress, "sniffer.skip-dst-address", ruleProviders); err != nil {
		return err
	}
	return validateDomainMatchers(cfg.SkipDomain, "sniffer.skip-domain", ruleProviders)
}

func snifferTypeKnown(name string) bool {
	for _, snifferType := range snifferTypes.List {
		if snifferType.String() == strings.ToUpper(name) {
			return true
		}
	}
	return false
}

func validateTunnels(raw *config.RawConfig, proxies map[string]C.Proxy) error {
	for index, tunnel := range raw.Tunnels {
		if tunnel.Proxy == "" {
			continue
		}
		if _, ok := proxies[tunnel.Proxy]; !ok {
			return fmt.Errorf("tunnel %d: proxy %q not found", index, tunnel.Proxy)
		}
	}
	return nil
}

func validateListeners(raw *config.RawConfig) error {
	names := make(map[string]int, len(raw.Listeners))
	for index, mapping := range raw.Listeners {
		inboundListener, err := listener.ParseListener(mapping)
		if err != nil {
			return fmt.Errorf("listener %d: %w", index, err)
		}
		name := inboundListener.Name()
		if first, duplicate := names[name]; duplicate {
			return fmt.Errorf("listener %d: duplicate name %q, already used by listener %d", index, name, first)
		}
		names[name] = index
	}
	return nil
}

func validateHosts(raw *config.RawConfig) error {
	tree := trie.New[resolver.HostValue]()
	local, _ := resolver.NewHostValueByIPs([]netip.Addr{netip.AddrFrom4([4]byte{127, 0, 0, 1})})
	_ = tree.Insert("localhost", local)
	for _, domain := range slices.Sorted(maps.Keys(raw.Hosts)) {
		value := raw.Hosts[domain]
		if value == nil {
			return fmt.Errorf("hosts[%q]: value is empty", domain)
		}
		hosts, err := utils.ToStringSlice(value)
		if err != nil {
			return fmt.Errorf("hosts[%q]: %w", domain, err)
		}
		if len(hosts) == 1 && hosts[0] == "lan" {
			continue
		}
		hostValue, err := resolver.NewHostValue(hosts)
		if err != nil {
			return fmt.Errorf("hosts[%q]: %v is not a valid value", domain, value)
		}
		if hostValue.IsDomain {
			node := tree.Search(hostValue.Domain)
			for node != nil && node.Data().IsDomain {
				if node.Data().Domain == domain {
					return fmt.Errorf("hosts[%q]: there is a cycle in domain name mapping", domain)
				}
				node = tree.Search(node.Data().Domain)
			}
		}
		_ = tree.Insert(domain, hostValue)
	}
	return nil
}

func validateController(raw *config.RawConfig) error {
	if path := raw.ExternalUI; path != "" && !C.Path.IsSafePath(path) {
		return C.Path.ErrNotSafePath(path)
	}
	if name := raw.ExternalUIName; name != "" && !filepath.IsLocal(name) {
		return fmt.Errorf("external-ui-name is not local: %s", name)
	}
	return nil
}
