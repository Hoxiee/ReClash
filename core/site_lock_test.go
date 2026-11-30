package core

import (
	"context"
	"errors"
	"net/netip"
	"slices"
	"testing"

	"core/sitelock"

	"github.com/metacubex/mihomo/adapter"
	"github.com/metacubex/mihomo/adapter/outbound"
	"github.com/metacubex/mihomo/adapter/outboundgroup"
	"github.com/metacubex/mihomo/component/sniffer"
	"github.com/metacubex/mihomo/config"
	"github.com/metacubex/mihomo/constant"
	snifferTypes "github.com/metacubex/mihomo/constant/sniffer"
	"github.com/metacubex/mihomo/tunnel"
)

var lockedChatgpt = sitelock.Lock{
	ID: "chatgpt", Enabled: true,
	Match: []string{"DOMAIN-SUFFIX,chatgpt.com"},
	Exits: []sitelock.Exit{{Type: "socks5", Server: "10.0.0.1", Port: 1080}},
}

func setSiteLocks(locks []sitelock.Lock) SiteLockReport {
	configMu.Lock()
	defer configMu.Unlock()
	return applySiteLockEdit(locks)
}

func withSiteLockTunnel(t *testing.T) {
	t.Helper()
	pinned, err := outbound.NewSocks5(outbound.Socks5Option{Name: "pinned", Server: "10.0.0.1", Port: 1080})
	if err != nil {
		t.Fatal(err)
	}
	tunnel.UpdateProxies(map[string]constant.Proxy{
		"DIRECT": adapter.NewProxy(outbound.NewDirect()),
		"GLOBAL": namedProxy("GLOBAL"),
		"pinned": adapter.NewProxy(pinned),
	}, nil)
	mode := tunnel.Mode()
	t.Cleanup(func() {
		tunnel.SetMode(mode)
		tunnel.UpdateProxies(nil, nil)
		siteLocks.Store(nil)
	})
}

func routeOf(t *testing.T, host string) string {
	t.Helper()
	proxy, err := tunnel.ResolveRoute(&constant.Metadata{NetWork: constant.TCP, Type: constant.HTTP, Host: host, DstPort: 443})
	if err != nil {
		t.Fatalf("%s: %v", host, err)
	}
	return proxy.Name()
}

func TestSiteLockOutranksDirectAndGlobalModes(t *testing.T) {
	withSiteLockTunnel(t)
	if report := setSiteLocks([]sitelock.Lock{lockedChatgpt}); !report.Applied {
		t.Fatalf("locks refused: %+v", report.Problems)
	}

	for _, mode := range []tunnel.TunnelMode{tunnel.Direct, tunnel.Global} {
		tunnel.SetMode(mode)
		if got := routeOf(t, "chatgpt.com"); got != "pinned" {
			t.Errorf("%s mode routes chatgpt.com to %s, want pinned", mode, got)
		}
	}
	tunnel.SetMode(tunnel.Direct)
	if got := routeOf(t, "example.com"); got != "DIRECT" {
		t.Errorf("an unlocked host routes to %s, want DIRECT", got)
	}
}

func TestSiteLockOutranksAListenerProxyButNotTheInnerListener(t *testing.T) {
	withSiteLockTunnel(t)
	setSiteLocks([]sitelock.Lock{lockedChatgpt})

	for kind, want := range map[constant.Type]string{constant.SOCKS5: "pinned", constant.INNER: "DIRECT"} {
		metadata := &constant.Metadata{NetWork: constant.TCP, Type: kind, Host: "chatgpt.com", DstPort: 443, SpecialProxy: "DIRECT"}
		proxy, err := tunnel.ResolveRoute(metadata)
		if err != nil || proxy.Name() != want {
			t.Errorf("%s listener with proxy DIRECT routes to %v (%v), want %s", kind, proxy, err, want)
		}
	}
}

func TestSiteLockPolicyHoldsFakeRangesOnlyWhileNamesAreLocked(t *testing.T) {
	withSiteLockTunnel(t)
	configMu.Lock()
	saved := currentConfig
	currentConfig = &config.Config{DNS: &config.DNS{
		FakeIPRange:  netip.MustParsePrefix("198.18.0.1/16"),
		FakeIPRange6: netip.MustParsePrefix("fc00::/18"),
	}}
	configMu.Unlock()
	t.Cleanup(func() {
		configMu.Lock()
		currentConfig = saved
		configMu.Unlock()
	})
	if got := siteLockPolicy(""); got != nil {
		t.Fatalf("a core without locks yet reports %+v, want nil", got)
	}

	lock := lockedChatgpt
	lock.Match = append([]string{"IP-CIDR,198.51.100.7/24"}, lock.Match...)
	setSiteLocks([]sitelock.Lock{lock})
	policy := siteLockPolicy("")
	if want := []string{"198.51.100.0/24"}; !slices.Equal(policy.Addresses, want) {
		t.Errorf("addresses %v, want %v", policy.Addresses, want)
	}
	if want := []string{"198.18.0.0/16", "fc00::/18"}; !slices.Equal(policy.FakeRanges, want) {
		t.Errorf("fake ranges %v, want %v", policy.FakeRanges, want)
	}
	if !slices.Equal(policy.Names.Suffix, []string{"chatgpt.com"}) {
		t.Errorf("names %+v, want the chatgpt.com suffix", policy.Names)
	}

	if again := siteLockPolicy(policy.Revision); !again.Unchanged || again.Names != nil {
		t.Errorf("a host holding the revision gets %+v, want it unchanged and bare", again)
	}

	lock.Match = lock.Match[:1]
	setSiteLocks([]sitelock.Lock{lock})
	if again := siteLockPolicy(policy.Revision); again.Unchanged {
		t.Error("a changed policy keeps its revision")
	}
	addressOnly := siteLockPolicy("")
	if !slices.Equal(addressOnly.Addresses, []string{"198.51.100.0/24"}) || len(addressOnly.FakeRanges) != 0 {
		t.Errorf("address-only locks hold %v and %v, want no fake ranges", addressOnly.Addresses, addressOnly.FakeRanges)
	}
	if addressOnly.Revision == policy.Revision {
		t.Error("the revision ignores the fake ranges")
	}
	setSiteLocks(nil)
	if got := siteLockPolicy(""); got == nil || len(got.Addresses) != 0 || len(got.FakeRanges) != 0 || !got.Names.Empty() {
		t.Errorf("lifted locks keep %+v", got)
	}
}

func TestSiteLockRefusesWhenTheConfigHasNoExit(t *testing.T) {
	withSiteLockTunnel(t)
	lock := lockedChatgpt
	lock.Exits = []sitelock.Exit{{Type: "socks5", Server: "10.0.0.9", Port: 1080}}
	setSiteLocks([]sitelock.Lock{lock})
	tunnel.SetMode(tunnel.Direct)

	if got := routeOf(t, "chatgpt.com"); got != siteLockRefusal.Name() {
		t.Errorf("routes to %s, want the refusal", got)
	}
}

func TestFailedSiteLockEditKeepsTheLocksInForce(t *testing.T) {
	withSiteLockTunnel(t)
	setSiteLocks([]sitelock.Lock{lockedChatgpt})
	broken := lockedChatgpt
	broken.Match = []string{"RULE-SET,proxy"}

	report := setSiteLocks([]sitelock.Lock{broken})
	if report.Applied || len(report.Problems) != 1 {
		t.Fatalf("report %+v, want the edit refused with one problem", report)
	}
	tunnel.SetMode(tunnel.Direct)
	if got := routeOf(t, "chatgpt.com"); got != "pinned" {
		t.Errorf("after a refused edit routes to %s, want the lock still in force", got)
	}
}

func TestSiteLockEditCannotClearAnotherProfileOrSupersedeANewerEdit(t *testing.T) {
	withSiteLockTunnel(t)
	setSiteLocks([]sitelock.Lock{lockedChatgpt})
	scope, sequence := appliedRCXProfileScope, lastSiteLockCall
	t.Cleanup(func() { appliedRCXProfileScope, lastSiteLockCall = scope, sequence })
	appliedRCXProfileScope, lastSiteLockCall = "profile", 10
	for _, call := range []MethodCall{
		{seq: 11, Arguments: []byte(`{"profileScope":"-","locks":[]}`)},
		{seq: 9, Arguments: []byte(`{"profileScope":"profile","locks":[]}`)},
	} {
		if _, err := handleSiteLockEdit(&call); err == nil {
			t.Fatalf("accepted stale edit %s", call.Arguments)
		}
	}
	if got := routeOf(t, "chatgpt.com"); got != "pinned" {
		t.Fatalf("stale edit changed exit to %s", got)
	}
}

func TestSetupSiteLocksKeepWhenAbsentAndReportWhatTheyDrop(t *testing.T) {
	withSiteLockTunnel(t)
	applySetupSiteLocks(&[]sitelock.Lock{lockedChatgpt})
	applySetupSiteLocks(nil)
	if report := siteLockReport(true, nil); len(report.Locks) != 1 || report.Locks[0].Status != sitelock.StatusReady {
		t.Fatalf("absent setup locks left %+v, want the lock kept", report.Locks)
	}

	broken := lockedChatgpt
	broken.ID = "broken"
	broken.Exits = nil
	applySetupSiteLocks(&[]sitelock.Lock{lockedChatgpt, broken})
	report := siteLockReport(true, nil)
	if len(report.Locks) != 1 || len(report.Problems) != 1 || report.Problems[0].ID != "broken" {
		t.Errorf("report %+v, want the valid lock applied and the broken one reported", report)
	}

	applySetupSiteLocks(&[]sitelock.Lock{})
	tunnel.SetMode(tunnel.Direct)
	if got := routeOf(t, "chatgpt.com"); got != "DIRECT" {
		t.Errorf("an empty setup list routes to %s, want the locks lifted", got)
	}
}

func TestSiteLockSniffsWhileDomainLockIsOn(t *testing.T) {
	withSiteLockTunnel(t)
	configMu.Lock()
	saved := currentConfig
	currentConfig = &config.Config{Sniffer: &sniffer.Config{}}
	configMu.Unlock()
	t.Cleanup(func() {
		setSiteLocks(nil)
		configMu.Lock()
		currentConfig = saved
		configMu.Unlock()
	})

	setSiteLocks([]sitelock.Lock{lockedChatgpt})
	if !tunnel.IsSniffing() {
		t.Fatal("a domain lock over a config without a sniffer does not sniff")
	}
	if got := siteLockReport(true, nil).Warnings; len(got) != 0 {
		t.Errorf("warnings %+v, want none", got)
	}
	setSiteLocks(nil)
	if tunnel.IsSniffing() {
		t.Error("sniffing outlived the last domain lock")
	}
}

func TestSiteLockSnifferMergesWithAnEnabledProfile(t *testing.T) {
	own := &sniffer.Config{
		Enable: true,
		Sniffers: map[snifferTypes.Type]sniffer.SnifferConfig{
			snifferTypes.BITTORRENT: {},
		},
	}
	merged := mergeSiteLockSniffer(own)
	if !merged.Enable || !merged.ParsePureIp {
		t.Fatalf(
			"merged config enable=%v parsePureIp=%v, want both true",
			merged.Enable,
			merged.ParsePureIp,
		)
	}
	for _, tp := range []snifferTypes.Type{
		snifferTypes.TLS,
		snifferTypes.HTTP,
		snifferTypes.QUIC,
		snifferTypes.BITTORRENT,
	} {
		if _, ok := merged.Sniffers[tp]; !ok {
			t.Errorf("merged sniffer lacks %s", tp)
		}
	}
	if _, ok := own.Sniffers[snifferTypes.TLS]; ok {
		t.Error("merge mutated the profile's sniffer map")
	}
}

func TestGroupLockUsesTheMatchedGroupAndChecksTheActualExit(t *testing.T) {
	setupHome(t, `
proxies:
  - {name: node, type: socks5, server: 127.0.0.1, port: 1080, udp: true}
proxy-groups:
  - {name: inner, type: select, proxies: [node, DIRECT, PASS]}
  - {name: video, type: select, proxies: [inner], url: 'https://check.test/'}
rules:
  - DOMAIN,video.test,video
  - MATCH,DIRECT
`, "")
	load, err := loadSetupConfig(defaultSetupParams())
	if err != nil {
		t.Fatal(err)
	}
	cfg := load.cfg
	attachScriptedGroups(cfg, nil)
	locks := groupLocksFor([]string{"video"}, cfg.Proxies)
	oldLocks := activeGroupLocks.Swap(&locks)
	oldMode, oldProxies, oldProviders := tunnel.Mode(), tunnel.Proxies(), tunnel.ProvidersSnapshot()
	oldRules, oldRuleProviders := tunnel.Rules(), tunnel.RuleProvidersSnapshot()
	t.Cleanup(func() {
		activeGroupLocks.Store(oldLocks)
		tunnel.UpdateRules(oldRules, nil, oldRuleProviders)
		tunnel.UpdateProxies(oldProxies, oldProviders)
		tunnel.SetMode(oldMode)
	})
	tunnel.SetMode(tunnel.Rule)
	tunnel.UpdateProxies(cfg.Proxies, cfg.Providers)
	tunnel.UpdateRules(cfg.Rules, cfg.SubRules, cfg.RuleProviders)
	selector := cfg.Proxies["inner"].Adapter().(outboundgroup.SelectAble)
	for _, network := range []constant.NetWork{constant.TCP, constant.UDP} {
		for _, selected := range []string{"DIRECT", "PASS", "node"} {
			if err := selector.Set(selected); err != nil {
				t.Fatal(err)
			}
			m := &constant.Metadata{NetWork: network, Host: "video.test", DstPort: 443, Type: constant.HTTP}
			target, err := tunnel.ResolveRoute(m)
			if err != nil || target != cfg.Proxies["video"] || m.GroupLockTestURL != "https://check.test/" {
				t.Fatalf("%s via %s: target %v, check %q, error %v", network, selected, target, m.GroupLockTestURL, err)
			}
			if selected == "node" {
				if err := checkGroupLockDial(cfg.Proxies[selected], m); err != nil {
					t.Fatal(err)
				}
				// The selector may move after rule matching and before the socket opens.
				if err := selector.Set("DIRECT"); err != nil {
					t.Fatal(err)
				}
			}
			if network == constant.UDP {
				_, err = target.ListenPacketContext(context.Background(), m)
			} else {
				_, err = target.DialContext(context.Background(), m)
			}
			if !errors.Is(err, tunnel.ErrGroupLock) {
				t.Fatalf("%s via %s: %v", network, selected, err)
			}
		}
	}
	if got := routeOf(t, "other.test"); got != "DIRECT" {
		t.Fatalf("unmatched host used %s", got)
	}
	node := cfg.Proxies["node"]
	ctx, cancel := context.WithCancel(context.Background())
	cancel()
	_, _ = node.URLTest(ctx, locks["video"], nil)
	if err := checkGroupLockDial(node, &constant.Metadata{GroupLockTestURL: locks["video"]}); !errors.Is(err, tunnel.ErrGroupLock) {
		t.Fatalf("unhealthy exit accepted: %v", err)
	}
	activeGroupLocks.Store(nil)
	oldSites := siteLocks.Swap(nil)
	oldConfig := siteLockGroupConfig.Swap(&cfg.Proxies)
	t.Cleanup(func() { siteLocks.Store(oldSites); siteLockGroupConfig.Store(oldConfig) })
	lock := lockedChatgpt
	lock.Exits = []sitelock.Exit{{Type: "group", Name: "video"}}
	if report := setSiteLocks([]sitelock.Lock{lock}); !report.Applied {
		t.Fatal(report)
	}
	if err := selector.Set("DIRECT"); err != nil {
		t.Fatal(err)
	}
	for _, mode := range []tunnel.TunnelMode{tunnel.Direct, tunnel.Global, tunnel.Rule} {
		tunnel.SetMode(mode)
		m := &constant.Metadata{NetWork: constant.TCP, Host: "chatgpt.com", DstPort: 443, Type: constant.HTTP}
		target, err := tunnel.ResolveRoute(m)
		if err != nil || target != cfg.Proxies["video"] || m.GroupLockTestURL != locks["video"] {
			t.Fatalf("site group exit in %v: %v, %v, %q", mode, target, err, m.GroupLockTestURL)
		}
		if _, err := target.DialContext(context.Background(), m); !errors.Is(err, tunnel.ErrGroupLock) {
			t.Fatalf("unprotected group chosen by a site lock allowed DIRECT: %v", err)
		}
	}
	siteLockGroupConfig.Store(nil)
	if got := routeOf(t, "chatgpt.com"); got != siteLockRefusal.Name() {
		t.Fatalf("group during profile change: %s", got)
	}
	lock.Exits[0].Name = "node"
	if report := setSiteLocks([]sitelock.Lock{lock}); report.Locks[0].Status != sitelock.StatusNoExit {
		t.Fatalf("a same-name server was accepted as a group: %+v", report)
	}
	if err := selector.Set("PASS"); err != nil {
		t.Fatal(err)
	}
	if got := routeOf(t, "video.test"); got != "DIRECT" {
		t.Fatalf("unprotected PASS used %s", got)
	}
}
