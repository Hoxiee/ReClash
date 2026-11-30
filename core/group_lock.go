package core

import (
	"encoding/json"
	"maps"
	"slices"
	"sync/atomic"

	"core/rcx"

	"github.com/metacubex/mihomo/adapter/outboundgroup"

	C "github.com/metacubex/mihomo/constant"
	"github.com/metacubex/mihomo/tunnel"
)

var activeGroupLocks atomic.Pointer[map[string]string]

func groupTestURL(g outboundgroup.ProxyGroup) string {
	var base struct {
		URL string `json:"testUrl"`
	}
	if data, err := g.MarshalJSON(); err == nil && json.Unmarshal(data, &base) == nil && base.URL != "" {
		return base.URL
	}
	return C.DefaultTestURL
}

func proxyGroupTestURL(proxy C.Proxy) string {
	if g := scriptedGroupOf(proxy); g != nil {
		return g.testURL()
	}
	if g, ok := proxyGroupOf(proxy); ok {
		return groupTestURL(g)
	}
	return C.DefaultTestURL
}

func groupLocksFor(names []string, proxies map[string]C.Proxy) map[string]string {
	locks := make(map[string]string, len(names))
	for _, name := range names {
		locks[name] = proxyGroupTestURL(proxies[name])
	}
	return locks
}

func groupLockTestURL(name string) string {
	if locks := activeGroupLocks.Load(); locks != nil {
		return (*locks)[name]
	}
	return ""
}

func reportGroupLocks(status *rcx.Status) {
	status.LockedGroups = []string{}
	if locks := activeGroupLocks.Load(); locks != nil && len(*locks) > 0 {
		status.LockedGroups = slices.Sorted(maps.Keys(*locks))
	}
}

func checkGroupLockDial(p C.Proxy, m *C.Metadata) error {
	if m == nil || m.GroupLockTestURL == "" {
		return nil
	}
	if m.NetWork == C.UDP && !p.SupportUDP() {
		return tunnel.ErrGroupLock
	}
	if isProxyGroupType(p.Type()) {
		if g := scriptedGroupOf(p); g != nil && m.NetWork == C.UDP && g.disableUDP {
			return tunnel.ErrGroupLock
		}
		return nil
	}
	if p.Type() < C.Shadowsocks || !p.AliveForTestUrl(m.GroupLockTestURL) {
		return tunnel.ErrGroupLock
	}
	return nil
}
