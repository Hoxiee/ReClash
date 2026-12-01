package core

import (
	"os"
	"path/filepath"
	"strings"
	"testing"

	"core/rcx"

	"github.com/metacubex/mihomo/component/geodata"
	"github.com/metacubex/mihomo/config"
	"github.com/metacubex/mihomo/constant"
	"github.com/metacubex/mihomo/log"
)

func validateConfigBody(t *testing.T, body string) error {
	t.Helper()
	raw, err := config.UnmarshalRawConfig([]byte(body))
	if err != nil {
		t.Fatalf("decode config: %v", err)
	}
	return validateRawConfig(raw)
}

func requireValidationError(t *testing.T, body string, fragments ...string) {
	t.Helper()
	err := validateConfigBody(t, body)
	if err == nil {
		t.Fatalf("validation accepted the config, want %v", fragments)
	}
	for _, fragment := range fragments {
		if !strings.Contains(err.Error(), fragment) {
			t.Errorf("validation error %q does not contain %q", err, fragment)
		}
	}
}

func withValidationHome(t *testing.T) {
	t.Helper()
	previous := constant.Path.HomeDir()
	constant.SetHomeDir(t.TempDir())
	t.Cleanup(func() { constant.SetHomeDir(previous) })
}

func writeValidationConfig(t *testing.T, body string) string {
	t.Helper()
	path := filepath.Join(t.TempDir(), "config.yaml")
	if err := os.WriteFile(path, []byte(body), 0o600); err != nil {
		t.Fatalf("write config: %v", err)
	}
	return path
}

// A geodata download during validation would make an import fetch megabytes;
// the URLs point at a closed port so a regression fails fast instead.
func guardGeoDataDownloads(t *testing.T) {
	t.Helper()
	mmdb, geoip, geosite, asn := geodata.MmdbUrl(), geodata.GeoIpUrl(), geodata.GeoSiteUrl(), geodata.ASNUrl()
	geodata.SetMmdbUrl("http://127.0.0.1:1/mmdb")
	geodata.SetGeoIpUrl("http://127.0.0.1:1/geoip")
	geodata.SetGeoSiteUrl("http://127.0.0.1:1/geosite")
	geodata.SetASNUrl("http://127.0.0.1:1/asn")
	t.Cleanup(func() {
		geodata.SetMmdbUrl(mmdb)
		geodata.SetGeoIpUrl(geoip)
		geodata.SetGeoSiteUrl(geosite)
		geodata.SetASNUrl(asn)
	})
}

func TestValidateConfigAcceptsAFullProfile(t *testing.T) {
	withValidationHome(t)
	guardGeoDataDownloads(t)
	body := `
mixed-port: 7890
dns:
  enable: true
  enhanced-mode: fake-ip
  fake-ip-range: 198.18.0.1/16
  default-nameserver: [223.5.5.5]
  nameserver: [https://dns.alidns.com/dns-query]
  nameserver-policy:
    "rule-set:cn-domain": [223.5.5.5]
proxies:
  - {name: node, type: socks5, server: 127.0.0.1, port: 1080}
  - {name: via-global, type: socks5, server: 127.0.0.1, port: 1081, dialer-proxy: GLOBAL}
proxy-providers:
  remote: {type: http, url: "https://example.com/proxies.yaml", path: ./remote.yaml}
rule-providers:
  cn-domain: {type: inline, behavior: domain, payload: ["+.cn"]}
  cn-ip: {type: inline, behavior: ipcidr, payload: ["10.0.0.0/8"]}
proxy-groups:
  - {name: PROXY, type: select, proxies: [node, INNER, AUTO]}
  - {name: INNER, type: url-test, use: [remote]}
  - {name: AUTO, type: url-test, include-all-proxies: true, filter: "^node$"}
rules:
  - RULE-SET,cn-domain,PROXY
  - RULE-SET,cn-ip,DIRECT
  - GEOIP,lan,DIRECT
  - GEOSITE,cn,PROXY
  - DOMAIN,global.example,GLOBAL
  - MATCH,PROXY
sub-rules:
  media:
    - DOMAIN-SUFFIX,netflix.com,PROXY
    - SUB-RULE,(NETWORK,tcp),media2
  media2:
    - DOMAIN-SUFFIX,example.com,PROXY
listeners:
  - {name: mixed-in, type: mixed, port: 7891, listen: 127.0.0.1}
tunnels:
  - "tcp,127.0.0.1:8080,example.com:80,PROXY"
  - "tcp,127.0.0.1:8081,example.com:81,GLOBAL"
sniffer:
  enable: true
  sniff:
    TLS: {ports: [443]}
  force-domain: ["+.example.com"]
  skip-src-address: [10.0.0.0/8]
hosts:
  "router.lan": 192.168.1.1
`
	if err := validateConfigBody(t, body); err != nil {
		t.Fatalf("validation rejected a valid profile: %v", err)
	}
}

func TestValidateConfigRejectsDuplicateProxyNames(t *testing.T) {
	requireValidationError(t, `
proxies:
  - {name: a, type: socks5, server: 127.0.0.1, port: 1}
  - {name: a, type: socks5, server: 127.0.0.1, port: 2}
`, "proxy 1", `"a"`, "duplicate name")
}

func TestValidateConfigRejectsReservedProxyNames(t *testing.T) {
	requireValidationError(t, `
proxies:
  - {name: DIRECT, type: socks5, server: 127.0.0.1, port: 1}
`, "proxy 0", "duplicate name")
}

func TestValidateConfigRejectsMissingGroupMember(t *testing.T) {
	requireValidationError(t, `
proxy-groups:
  - {name: G, type: select, proxies: [ghost]}
`, `proxy group "G"`, "'ghost' not found")
}

func TestValidateConfigRejectsGroupLoop(t *testing.T) {
	requireValidationError(t, `
proxy-groups:
  - {name: A, type: select, proxies: [B]}
  - {name: B, type: select, proxies: [A]}
`, "form a loop", "A", "B")
}

func TestValidateConfigRejectsDuplicateGroupNames(t *testing.T) {
	requireValidationError(t, `
proxy-groups:
  - {name: A, type: select, proxies: [DIRECT]}
  - {name: A, type: select, proxies: [REJECT]}
`, `proxy group "A"`, "duplicate name")
}

func TestValidateConfigRejectsMissingRuleTarget(t *testing.T) {
	requireValidationError(t, `
rules:
  - MATCH,ghost
`, "rules[0]", "proxy [ghost] not found")
}

func TestValidateConfigRejectsUnknownRuleType(t *testing.T) {
	requireValidationError(t, `
rules:
  - BOGUS,payload,DIRECT
`, "rules[0]", "unsupported rule type")
}

func TestValidateConfigRejectsMalformedRulePayload(t *testing.T) {
	requireValidationError(t, `
rules:
  - IP-CIDR,not-a-cidr,DIRECT
`, "rules[0]", "IP-CIDR")
}

func TestValidateConfigRejectsMissingRuleProvider(t *testing.T) {
	requireValidationError(t, `
rules:
  - RULE-SET,absent,DIRECT
`, "rules[0]", "rule set [absent] not found")
}

func TestValidateConfigRejectsMissingSubRule(t *testing.T) {
	requireValidationError(t, `
rules:
  - SUB-RULE,(NETWORK,tcp),ghost
`, "rules[0]", "sub-rule [ghost] not found")
}

func TestValidateConfigRejectsSubRuleLoop(t *testing.T) {
	requireValidationError(t, `
sub-rules:
  a: ["SUB-RULE,(NETWORK,tcp),b"]
  b: ["SUB-RULE,(NETWORK,tcp),a"]
`, "circular references", "a", "b")
}

func TestValidateConfigRejectsBrokenInlineRuleProvider(t *testing.T) {
	requireValidationError(t, `
rule-providers:
  bad: {type: inline, behavior: classical, payload: ["IP-CIDR,not-a-cidr,DIRECT"]}
`, `rule provider "bad"`, "payload[0]")

	requireValidationError(t, `
rule-providers:
  bad: {type: inline, behavior: domain, payload: ["a/b"]}
`, `rule provider "bad"`, "payload[0]", "slash")
}

func TestValidateConfigRejectsBadProxyProvider(t *testing.T) {
	withValidationHome(t)
	requireValidationError(t, `
proxy-providers:
  bad: {type: nope}
`, `proxy provider "bad"`)
	requireValidationError(t, `
proxy-providers:
  bad: {type: inline, payload: [{name: x, type: nope}]}
`, `proxy provider "bad"`)
}

func TestValidateConfigRejectsDialerProxyProblems(t *testing.T) {
	requireValidationError(t, `
proxies:
  - {name: a, type: socks5, server: 127.0.0.1, port: 1, dialer-proxy: ghost}
`, "dialer-proxy [ghost] not found")
	requireValidationError(t, `
proxies:
  - {name: a, type: socks5, server: 127.0.0.1, port: 1, dialer-proxy: b}
  - {name: b, type: socks5, server: 127.0.0.1, port: 2, dialer-proxy: a}
`, "circular dialer-proxy")
}

func TestValidateConfigRejectsTunnelProxyMissing(t *testing.T) {
	requireValidationError(t, `
tunnels:
  - "tcp,127.0.0.1:8080,example.com:80,ghost"
`, "tunnel 0", `proxy "ghost" not found`)
}

func TestValidateConfigRejectsDuplicateListenerNames(t *testing.T) {
	requireValidationError(t, `
listeners:
  - {name: dup, type: socks, port: 1081}
  - {name: dup, type: http, port: 1082}
`, "listener 1", `duplicate name "dup"`)
}

func TestValidateConfigRejectsUnknownSniffer(t *testing.T) {
	requireValidationError(t, `
sniffer:
  enable: true
  sniff:
    BOGUS: {ports: [443]}
`, "sniffer.sniff", "unknown sniffer")
	requireValidationError(t, `
sniffer:
  enable: true
  sniff:
    TLS: {ports: [nope]}
`, "sniffer.sniff", "invalid range")
}

func TestValidateConfigRejectsNullHostValue(t *testing.T) {
	requireValidationError(t, `
hosts:
  "a.example":
`, `hosts["a.example"]`, "empty")
}

func TestValidateConfigRejectsHostCycle(t *testing.T) {
	requireValidationError(t, `
hosts:
  "a.example": "b.example"
  "b.example": "a.example"
`, "cycle in domain name mapping")
}

func TestValidateConfigRejectsBadDNS(t *testing.T) {
	cases := []struct {
		name      string
		body      string
		fragments []string
	}{
		{
			name:      "nameserver required",
			body:      "dns: {enable: true, nameserver: []}",
			fragments: []string{"dns:", "nameserver"},
		},
		{
			name:      "unknown scheme",
			body:      "dns: {nameserver: [\"nope://1.1.1.1\"]}",
			fragments: []string{"dns.nameserver", "unsupport scheme"},
		},
		{
			name:      "default nameserver must be an IP",
			body:      "dns: {default-nameserver: [dns.google]}",
			fragments: []string{"dns.default-nameserver[0]", "pure IP"},
		},
		{
			name:      "fake-ip needs a range",
			body:      "dns: {enable: true, enhanced-mode: fake-ip, fake-ip-range: \"\", fake-ip-range6: \"\", nameserver: [1.1.1.1]}",
			fragments: []string{"dns:", "fake-ip-range"},
		},
		{
			name:      "policy rule-set must exist",
			body:      "dns: {nameserver: [1.1.1.1], nameserver-policy: {\"rule-set:absent\": [1.1.1.1]}}",
			fragments: []string{"dns.nameserver-policy", "rule-set", "not found"},
		},
		{
			name:      "policy value must not be null",
			body:      "dns: {nameserver: [1.1.1.1], nameserver-policy: {\"a.example\": }}",
			fragments: []string{"dns.nameserver-policy", "empty"},
		},
		{
			name:      "respect-rules needs a proxy nameserver",
			body:      "dns: {respect-rules: true, nameserver: [1.1.1.1]}",
			fragments: []string{"dns:", "proxy-server-nameserver"},
		},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			requireValidationError(t, tc.body, tc.fragments...)
		})
	}
}

func TestValidateConfigSkipsGeodataDownloads(t *testing.T) {
	guardGeoDataDownloads(t)
	geoIP, geoSite, asn := geodata.GeoIpEnable(), geodata.GeoSiteEnable(), geodata.ASNEnable()

	err := validateConfigBody(t, `
rules:
  - GEOIP,CN,DIRECT
  - GEOSITE,cn,DIRECT
  - IP-ASN,13335,DIRECT
  - MATCH,DIRECT
`)
	if err != nil {
		t.Fatalf("validation rejected geodata rules: %v", err)
	}
	if geodata.GeoIpEnable() != geoIP || geodata.GeoSiteEnable() != geoSite || geodata.ASNEnable() != asn {
		t.Error("validation initialized geodata")
	}
}

func TestHandleValidateConfigAcceptsALocalStrategyGroupTarget(t *testing.T) {
	rcxMu.Lock()
	previous := rcxUser
	rcxUser = rcx.UserLayer{
		LocalGroups: map[string]rcx.LocalStrategyGroup{
			"Local": {Members: []string{"DIRECT"}},
		},
		Strategies: map[string]string{
			"Local": "version: 1\nlevels:\n  - pick: first\n",
		},
	}
	rcxMu.Unlock()
	t.Cleanup(func() {
		rcxMu.Lock()
		rcxUser = previous
		rcxMu.Unlock()
	})

	path := writeValidationConfig(t, "rules:\n  - MATCH,Local\n")
	if err := handleValidateConfig(path); err != nil {
		t.Fatalf("validation rejected a rule targeting a local strategy group: %v", err)
	}
}

func TestHandleValidateConfigIgnoresALocalGroupThatBreaksTheParse(t *testing.T) {
	withValidationHome(t)
	rcxMu.Lock()
	previous := rcxUser
	rcxUser = rcx.UserLayer{
		LocalGroups: map[string]rcx.LocalStrategyGroup{
			"p": {Members: []string{"DIRECT"}},
		},
		Strategies: map[string]string{
			"p": "version: 1\nlevels:\n  - pick: first\n",
		},
	}
	rcxMu.Unlock()
	t.Cleanup(func() {
		rcxMu.Lock()
		rcxUser = previous
		rcxMu.Unlock()
	})

	path := writeValidationConfig(t, `
proxy-providers:
  p: {type: http, url: "https://example.com/p.yaml", path: ./p.yaml}
rules: ["MATCH,DIRECT"]
`)
	if err := handleValidateConfig(path); err != nil {
		t.Fatalf("validation rejected a profile whose local group the load drops: %v", err)
	}
}

func TestHandleValidateConfigRejectsAnUnknownStrategyGroupTarget(t *testing.T) {
	rcxMu.Lock()
	previous := rcxUser
	rcxUser = rcx.UserLayer{}
	rcxMu.Unlock()
	t.Cleanup(func() {
		rcxMu.Lock()
		rcxUser = previous
		rcxMu.Unlock()
	})

	path := writeValidationConfig(t, "rules:\n  - MATCH,Local\n")
	if err := handleValidateConfig(path); err == nil {
		t.Fatal("validation accepted a rule with no target")
	}
}

// The validator mirrors parse rules config.ParseRawConfig keeps unexported, so
// this matrix is the drift alarm: an engine bump that changes one side without
// the other shows up as a verdict mismatch. Geodata rules are excluded because
// parsing them downloads data; TestValidateConfigSkipsGeodataDownloads covers
// that boundary.
var validationAgreementCases = []struct {
	name string
	body string
}{
	{"empty", "mixed-port: 7890\n"},
	{"simple", `
proxies:
  - {name: a, type: socks5, server: 127.0.0.1, port: 1080}
proxy-groups:
  - {name: G, type: select, proxies: [a, DIRECT]}
rules: ["MATCH,G"]
`},
	{"nested groups", `
proxies:
  - {name: a, type: socks5, server: 127.0.0.1, port: 1080}
proxy-groups:
  - {name: G, type: select, proxies: [H, a]}
  - {name: H, type: url-test, proxies: [a], url: "https://www.gstatic.com/generate_204", interval: 300}
rules: ["MATCH,G"]
`},
	{"include all proxies", `
proxies:
  - {name: a, type: socks5, server: 127.0.0.1, port: 1080}
proxy-groups:
  - {name: G, type: url-test, include-all-proxies: true, filter: "^a$"}
rules: ["MATCH,G"]
`},
	{"empty fallback", `
proxy-groups:
  - {name: G, type: select, proxies: [DIRECT], empty-fallback: COMPATIBLE}
rules: ["MATCH,G"]
`},
	{"providers", `
proxy-providers:
  remote: {type: http, url: "https://example.com/p.yaml", path: ./p.yaml}
rule-providers:
  d: {type: inline, behavior: domain, payload: ["+.cn"]}
  i: {type: inline, behavior: ipcidr, payload: ["10.0.0.0/8"]}
  c: {type: inline, behavior: classical, payload: ["DOMAIN-SUFFIX,a.com", "IP-CIDR,10.0.0.0/8"]}
proxy-groups:
  - {name: G, type: url-test, use: [remote]}
rules:
  - RULE-SET,d,G
  - RULE-SET,i,G
  - RULE-SET,c,G
  - MATCH,G
`},
	{"dns", `
dns:
  enable: true
  enhanced-mode: fake-ip
  fake-ip-range: 198.18.0.1/16
  default-nameserver: [223.5.5.5]
  nameserver: ["https://doh.pub/dns-query", "system://"]
  nameserver-policy:
    "rule-set:d": [223.5.5.5]
rule-providers:
  d: {type: inline, behavior: domain, payload: ["+.cn"]}
rules: ["MATCH,DIRECT"]
`},
	{"dns fallback", `
dns:
  enable: true
  nameserver: [223.5.5.5]
  fallback: [1.1.1.1]
  fallback-filter: {geoip: false, ipcidr: [240.0.0.0/4], domain: ["+.a.com"]}
rules: ["MATCH,DIRECT"]
`},
	{"listeners", `
listeners:
  - {name: l1, type: socks, port: 1081, listen: 127.0.0.1}
  - {name: l2, type: mixed, port: 1082}
rules: ["MATCH,DIRECT"]
`},
	{"sniffer", `
sniffer:
  enable: true
  sniff:
    TLS: {ports: [443]}
  force-domain: ["+.a.com"]
  skip-src-address: [10.0.0.0/8]
rules: ["MATCH,DIRECT"]
`},
	{"tunnels", `
proxies:
  - {name: a, type: socks5, server: 127.0.0.1, port: 1080}
tunnels:
  - "tcp,127.0.0.1:8080,example.com:80,a"
rules: ["MATCH,a"]
`},
	{"tunnel object", `
proxies:
  - {name: a, type: socks5, server: 127.0.0.1, port: 1080}
tunnels:
  - {network: [tcp, udp], address: "127.0.0.1:8080", target: "example.com:80", proxy: a}
rules: ["MATCH,a"]
`},
	{"hosts", `
hosts:
  "a.example": "1.2.3.4"
  "b.example": "c.example"
rules: ["MATCH,DIRECT"]
`},
	{"subrules", `
sub-rules:
  s1: ["DOMAIN-SUFFIX,a.com,DIRECT"]
rules:
  - SUB-RULE,(NETWORK,tcp),s1
  - MATCH,DIRECT
`},
	{"logical rules", `
rules:
  - AND,((NETWORK,tcp),(DOMAIN-SUFFIX,a.com)),DIRECT
  - OR,((DST-PORT,443),(DST-PORT,80)),DIRECT
  - NOT,((NETWORK,udp)),DIRECT
  - PROTOCOL,bittorrent,REJECT
  - MATCH,DIRECT
`},
	{"group options", `
proxies:
  - {name: a, type: socks5, server: 127.0.0.1, port: 1080}
proxy-groups:
  - {name: G, type: url-test, proxies: [a], expected-status: "200-299", exclude-type: "Direct|Reject", lazy: false}
rules: ["MATCH,G"]
`},
	{"provider filters", `
proxy-providers:
  p: {type: http, url: "https://example.com/p.yaml", path: ./p.yaml, filter: "^HK", exclude-filter: "expired", exclude-type: "ss|ssr"}
rule-providers:
  r: {type: http, url: "https://example.com/r.yaml", path: ./r.yaml, behavior: domain, format: text, interval: 86400}
proxy-groups:
  - {name: G, type: url-test, use: [p], filter: "^HK"}
rules: ["RULE-SET,r,DIRECT", "MATCH,G"]
`},
	{"global targets", `
proxies:
  - {name: a, type: socks5, server: 127.0.0.1, port: 1, dialer-proxy: GLOBAL}
tunnels:
  - "tcp,127.0.0.1:1,example.com:80,GLOBAL"
rules:
  - MATCH,GLOBAL
`},
	{"global proxy overwritten", `
proxies:
  - {name: GLOBAL, type: socks5, server: 127.0.0.1, port: 1, dialer-proxy: ghost}
rules: ["MATCH,GLOBAL"]
`},
	{"auth", `
authentication: ["user:pass"]
skip-auth-prefixes: [127.0.0.1/32]
allow-lan: true
lan-allowed-ips: [0.0.0.0/0]
rules: ["MATCH,DIRECT"]
`},
	{"invalid group filter", `
proxy-groups:
  - {name: G, type: url-test, include-all-proxies: true, filter: "["}
`},
	{"invalid provider filter", `
proxy-providers:
  p: {type: http, url: "https://example.com/p.yaml", path: ./p.yaml, filter: "["}
`},
	{"duplicate proxy", `
proxies:
  - {name: a, type: socks5, server: 127.0.0.1, port: 1}
  - {name: a, type: socks5, server: 127.0.0.1, port: 2}
`},
	{"missing group member", `
proxy-groups:
  - {name: G, type: select, proxies: [ghost]}
`},
	{"group loop", `
proxy-groups:
  - {name: A, type: select, proxies: [B]}
  - {name: B, type: select, proxies: [A]}
`},
	{"duplicate group", `
proxy-groups:
  - {name: A, type: select, proxies: [DIRECT]}
  - {name: A, type: select, proxies: [REJECT]}
`},
	{"bad expected status", `
proxy-groups:
  - {name: G, type: url-test, proxies: [DIRECT], expected-status: "nope"}
`},
	{"bad rule target", "rules:\n  - MATCH,ghost\n"},
	{"bad rule type", "rules:\n  - BOGUS,payload,DIRECT\n"},
	{"bad cidr", "rules:\n  - IP-CIDR,not-a-cidr,DIRECT\n"},
	{"missing ruleset", "rules:\n  - RULE-SET,absent,DIRECT\n"},
	{"subrule loop", `
sub-rules:
  a: ["SUB-RULE,(NETWORK,tcp),b"]
  b: ["SUB-RULE,(NETWORK,tcp),a"]
`},
	{"bad provider", "proxy-providers: {p: {type: nope}}\n"},
	{"bad inline provider", "proxy-providers: {p: {type: inline, payload: [{name: x, type: nope}]}}\n"},
	{"dialer missing", `
proxies:
  - {name: a, type: socks5, server: 127.0.0.1, port: 1, dialer-proxy: ghost}
`},
	{"tunnel missing", `
tunnels: ["tcp,127.0.0.1:1,a.com:80,ghost"]
`},
	{"listener duplicate", `
listeners:
  - {name: x, type: socks, port: 1081}
  - {name: x, type: http, port: 1082}
`},
	{"sniffer unknown", "sniffer: {enable: true, sniff: {BOGUS: {ports: [443]}}}\n"},
	{"hosts cycle", "hosts: {\"a.com\": \"b.com\", \"b.com\": \"a.com\"}\n"},
	{"dns no nameserver", "dns: {enable: true, nameserver: []}\n"},
	{"dns bad scheme", "dns: {nameserver: [\"nope://1.1.1.1\"]}\n"},
	{"dns default host", "dns: {default-nameserver: [dns.google]}\n"},
	{"dns fakeip empty", "dns: {enable: true, enhanced-mode: fake-ip, fake-ip-range: \"\", fake-ip-range6: \"\", nameserver: [1.1.1.1]}\n"},
	{"dns policy missing", "dns: {nameserver: [1.1.1.1], nameserver-policy: {\"rule-set:absent\": [1.1.1.1]}}\n"},
	{"dns respect", "dns: {respect-rules: true, nameserver: [1.1.1.1]}\n"},
}

func TestValidateConfigAgreesWithParse(t *testing.T) {
	previousHome := constant.Path.HomeDir()
	previousNames := config.GetProxyNameList()
	previousLevel := log.Level()
	constant.SetHomeDir(t.TempDir())
	log.SetLevel(log.SILENT)
	t.Cleanup(func() {
		constant.SetHomeDir(previousHome)
		config.SetProxyNameList(previousNames)
		log.SetLevel(previousLevel)
	})
	t.Setenv("SKIP_SYSTEM_IPV6_CHECK", "1")

	for _, tc := range validationAgreementCases {
		t.Run(tc.name, func(t *testing.T) {
			validated, err := config.UnmarshalRawConfig([]byte(tc.body))
			if err != nil {
				t.Fatalf("decode config: %v", err)
			}
			validateErr := validateRawConfig(validated)

			parsed, err := config.UnmarshalRawConfig([]byte(tc.body))
			if err != nil {
				t.Fatalf("decode config: %v", err)
			}
			_, parseErr := parseRawConfig(parsed)

			if (validateErr == nil) != (parseErr == nil) {
				t.Fatalf("verdict mismatch: validate=%v (%v), parse=%v (%v)",
					validateErr == nil, validateErr, parseErr == nil, parseErr)
			}
		})
	}
}

// mihomo logs an unparsable inline entry and keeps the rest; the validator
// fails the import instead, so this divergence is deliberate.
func TestValidateConfigRejectsWhatParseDrops(t *testing.T) {
	withValidationHome(t)
	previousLevel := log.Level()
	log.SetLevel(log.SILENT)
	t.Cleanup(func() { log.SetLevel(previousLevel) })

	body := `
rule-providers:
  bad: {type: inline, behavior: classical, payload: ["IP-CIDR,not-a-cidr,DIRECT"]}
`
	if err := validateConfigBody(t, body); err == nil {
		t.Fatal("validation accepted an inline rule the load drops")
	}
	parsed, err := config.UnmarshalRawConfig([]byte(body))
	if err != nil {
		t.Fatalf("decode config: %v", err)
	}
	if _, err := parseRawConfig(parsed); err != nil {
		t.Fatalf("parse rejected the config, so this is not the deliberate divergence: %v", err)
	}
}
