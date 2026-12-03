# Subscription import / share-link / validation attack report

Scope: RainClash product import (`convertSubscriptionImport`) and the Core's
second link route (`core/share_link.go` → `common/convert` → mihomo), plus the
Core validator (`core/validate.go`).

All work is in `/tmp/fmtlab`; the repo was not edited. (The working tree
contained concurrent uncommitted edits by other agents in
`xray_config.dart`, `xray_security.dart` and `subscription_links.dart`; all
results below were re-run against that tree, and the cited line numbers are
from it.)

## How to reproduce

```bash
# Dart importer over the corpus (writes /tmp/fmtlab/state/out/<id>.yaml + summary.json)
cd /home/hoshi/Projects/_NEW_NEW_NEW_/dev/_rainclash/RainClash
RAIN_LAB_DIR=/tmp/fmtlab/state flutter test tool/rain_lab/convert_test.dart -r failures-only

# Core link route: one file per link, body is the link text
cd core
FMT_DECODE_DIR=/tmp/fmtlab/links FMT_JSON=/tmp/fmtlab/res/links.json \
  /tmp/fmtlab/fmt.test -test.run TestFmtDecode

# Core validator over produced profiles
FMT_VALIDATE_DIR=/tmp/fmtlab/validate FMT_JSON=/tmp/fmtlab/res/validate.json \
  /tmp/fmtlab/fmt.test -test.run TestFmtValidate
```

The probe test used for the Core route is `/tmp/fmtlab/probe/fmt_probe_test.go`
(injected through `/tmp/fmtlab/overlay.json`; binary `/tmp/fmtlab/fmt.test`).
It calls the real `validateConfigFile` and `handleDecodeShareLinks`.

Corpus: `/tmp/fmtlab/state/cases/cases.json` (128 cases). The same link bodies
used against the Core route are in `/tmp/fmtlab/state/cases/core-links/`;
Core-side profiles built from that route are in
`/tmp/fmtlab/state/cases/core-profiles/`; raw results are in
`/tmp/fmtlab/state/cases/evidence/`.

Verdict vocabulary used below: **clean accept** = importer returns a result with
`hasLosses=false`; **core-reject** = `validateConfigFile` returns an error for
the emitted profile.

---

## Findings

### F1 (High) — ECH validation accepts invalid base64, Core rejects the whole profile

**Corpus:** `vless-ech`, `xray-ech-lenient`, `singbox-ech-invalid`

Repro body (share link):

```
vless://b831381d-6324-4d53-ad4f-8cda48b30811@127.0.0.1:20002?encryption=none&security=tls&sni=localhost&fp=chrome&ech=not-a-config&type=tcp#ech
```

Observed: importer emits, with `hasLosses=false`,

```yaml
{"name": "ech", ..., "tls": true, "ech-opts": {"enable": true, "config": "not-a-config"}}
```

`validateConfigFile` → `proxy 0: base64 decode ech config string failed: illegal
base64 data at input byte 3`. The same value is accepted through the Xray JSON
(`tlsSettings.echConfigList`) and sing-box (`tls.ech.config`) paths, and both
produced profiles are core-rejected.

Why: `xrayEchConfigValid` only checks `compact.length % 4 == 0` and calls Dart's
`base64.decode`, which tolerates `-`/`_` and decodes `not-a-config` to 9 bytes
(verified: `dart` snippet). The Core uses strict std base64.

Expected: reject the value (security loss) at conversion time, as it already does
for `notbase64` (length 9 → rejected).

Suspicion: `lib/subscriptions/imports/config/xray_security.dart:148-162`
(`base64.decode(compact)` at :161). Call sites:
`subscription_links.dart:850-863` and `:1095-1107`,
`xray_config.dart:2360-2395`, `singbox_config.dart:792-805`.

Impact: a subscription that the importer certifies clean becomes a profile the
Core refuses to load; the failure names no node.

---

### F2 (High) — An all-skipped share-link import downgrades a security loss to an ordinary loss

**Corpus:** `vless-missing-pbk`, `vless-bad-pbk`, `vless-bad-pqv`,
`vless-password-alias-pqv`, contrast `links-mixed-security`

Repro body:

```
vless://b831381d-6324-4d53-ad4f-8cda48b30811@127.0.0.1:20003?encryption=none&security=reality&sni=localhost&fp=chrome&sid=0123456789abcdef&type=tcp#missing-pbk
```

Observed: `nodes=0`, `skipped=["reality: missing-pbk"]`,
**`hasSecurityLoss=false`**, `hasLosses=true`. With one good node added
(`links-mixed-security`) the same bad node yields `hasSecurityLoss=true`.

Why: `tryConvertShareLinks` returns `null` when every node is skipped, so
`_convert` takes the `converted == null` branch; `probeUnsupportedShareLinks`
re-scans and returns only `SkippedNode`s, and `_lossSummary` is called without
`hasSecurityLoss`/`hasOtherLosses`.

Expected: preserve the security flag (the `_UnsupportedLink(security: true)`
signal exists in `_scanShareLinks` at `subscription_links.dart:235-237`).

Suspicion: `lib/subscriptions/imports/import.dart:146-165` (the
`_lossSummary(reportable, ...)` at :162), and
`subscription_links.dart:132-136` (`probeUnsupportedShareLinks` drops flags).

Impact: the review UI reports "unsupported node" rather than "security was
dropped"; `SubscriptionImportPolicy` also treats it as ordinary. (`nodes == 0`
still forces review, so this is mislabeling, not silent auto-accept.)

---

### F3 (High) — An Xray import whose only outbounds are skipped fails with a generic error, losing names and reasons

**Corpus:** `xray-reality-missing-pbk`, `xray-reality-pbk-wrong-field`,
`xray-reality-in-tls-settings`, `xray-reality-good-mldsa-bad`,
`xray-reality-password-bad-shortid`, `xray-server-in-settings`,
`singbox-tls-disabled-reality`

Repro body (Xray JSON):

```json
{"outbounds":[{"tag":"x","protocol":"vless","settings":{"vnext":[{"address":"127.0.0.1","port":20003,"users":[{"id":"b831381d-6324-4d53-ad4f-8cda48b30811","encryption":"none"}]}]},
 "streamSettings":{"network":"tcp","security":"reality","realitySettings":{"serverName":"localhost","fingerprint":"chrome","shortId":"0123456789abcdef"}}}]}
```

Observed: `SubscriptionImportException('Recognized import is invalid')`. No
node name (`x`), no "reality" reason, no security-loss signal. With a second
valid outbound the same node is reported correctly
(`xray-reality-missing-pbk-mixed`: `skippedNodes=[{name: bad-reality, kind:
reality}]`, `hasSecurityLoss=true`).

Suspicion: `import.dart:153-157` filters `SkippedNodeReason.protocol` out for
Xray, then `:165` throws when the filtered list is empty. `SkippedNodeReason`
has no distinct "security" value; the security bit lives only in the
`_UnsupportedOutbound(security: true)` exception, so it is unrecoverable at this
layer.

Expected: a loss report (or a specific message) carrying the tag and reason.

---

### F4 (High) — Core link route silently turns `security=reality` without a valid `pbk` into plain TLS

**Corpus:** `vless-missing-pbk`, `vless-bad-pbk` (Core route)

Repro body: as F2.

Observed via `handleDecodeShareLinks`:

* missing `pbk` → `{"name":"missing-pbk","tls":true,"servername":"localhost",
  "client-fingerprint":"chrome",...}` — no `reality-opts`. `validateConfigFile`
  accepts it.
* `pbk=short` → `reality-opts:{"public-key":"short","short-id":...}`; the Core
  rejects the whole profile: `proxy 0: invalid REALITY public key`.

Dart rejects both links (F2/F3), so the two entry points disagree. If the
pasted-link route is used (`_fromShareLinks`), the missing-key case is saved as
an ordinary TLS node with no warning: the transport silently weakens from
REALITY to TLS.

Suspicion: `core/mihomo/common/convert/v.go:39-62` — `reality-opts` is created
only when `pbk != ""`, and no validation of `security=reality` or of key/sid
ever happens. (Contrast Dart `subscription_links.dart:821-851`.)

---

### F5 (High) — Core link route returns profiles the Core then rejects (invalid `pqv`, `pbk` without TLS)

**Corpus:** `vless-bad-pqv`, `vless-pbk-no-security` (Core route)

Observed:

* `...&security=reality&pbk=<32B>&sid=0123456789abcdef&pqv=<2600 chars>` →
  `reality-opts.mldsa65-verify` is passed through verbatim;
  `validateConfigFile` → `proxy 0: invalid REALITY ML-DSA-65 public key`.
* `...&security=none&pbk=<32B>&sid=0123456789abcdef` →
  `reality-opts` is emitted with `tls` absent; the Core rejects:
  `proxy 0: REALITY requires TLS`.

So one pasted link with an invalid ML-DSA key or a `pbk` without `security`
poisons the entire profile the user is assembling.

Suspicion: `core/mihomo/common/convert/v.go:39-62` (no validation, unconditional
`reality-opts` on `pbk`); patched `xray_params.go` only validates JSON shape of
`fm`.

---

### F6 (High) — Dart drops `pbk`/`sid`/`pqv` when `security` is absent or `none`, with no loss flag

**Corpus:** `vless-pbk-no-security`, `vless-pbk-tls-security`,
`trojan-with-pbk`

Repro body:

```
vless://b831381d-6324-4d53-ad4f-8cda48b30811@127.0.0.1:20003?encryption=none&security=none&sni=localhost&fp=chrome&pbk=Kpct8XmnqIj7PEnhksxxzGWMEOfRZUZ4QdKhk85Iy0I&sid=0123456789abcdef&type=tcp#pbk-none
```

Observed: emitted proxy has no `tls`, no `reality-opts`, `hasLosses=false` — a
plaintext VLESS node. With `security=tls` the same `pbk` is also dropped and a
plain TLS node is emitted, again with no loss flag. Trojan shows the same:
`trojan://...?sni=localhost&pbk=<key>&sid=...` (no `security=`) is
accepted as TLS-only with `hasLosses=false`, while the Core route carries
`reality-opts`.

Expected: either honour `pbk` (as the Core route does) or reject/report a
security loss. The `_applyIncySecurity` `spx`/`fm` path already reports losses.

Suspicion: `subscription_links.dart:793-819` (`_linkSecurity` fallback `none`),
`:821-851` (reality branch entered only for `security == 'reality'`);
trojan branch `:1043-1090`.

---

### F7 (Medium) — Clash passthrough accepts duplicate proxy names that the Core rejects

**Corpus:** `clash-dupenames`

Repro body:

```yaml
proxies:
  - {name: same, type: ss, server: 127.0.0.1, port: 20005, cipher: aes-128-gcm, password: x}
  - {name: same, type: ss, server: 127.0.0.1, port: 20006, cipher: aes-128-gcm, password: x}
proxy-groups:
  - {name: g, type: select, proxies: [same]}
rules:
  - MATCH,g
```

Observed: `format=clash`, `nodes=2`, `hasLosses=false`; profile bytes are the
input unchanged. `validateConfigFile` → `proxy 1 ("same"): duplicate name`.
The share-link and sing-box converters rename duplicates (`same 2`), the Clash
path does not (it delegates to mihomo).

Suspicion: `import.dart:121-128` (returns input bytes for `clash`) and
`_clashSummary` at `import.dart:322-381` (counts only).

Impact: a subscription the importer certifies clean cannot be applied.

---

### F8 (Medium) — Clash passthrough lets a subscription set `hosts`, `dns`, `tun`, `geox-url`, controller/secret

**Corpus:** `clash-leak`

Observed: the emitted profile (input, verbatim) contains `allow-lan: true`,
`bind-address: '*'`, `external-controller: 0.0.0.0:9090`, `secret:
leaked-secret`, `hosts: {evil.example: 10.0.0.1}`,
`dns.fallback: [tls://1.1.1.1]`, `geox-url.geoip: https://evil.example/...`,
`script.code: ...`, and `tun`. Importer reports `ignoredSections=[]`,
`hasLosses=false`.

At apply time the app overrides `external-controller`/`secret`/`allow-lan`,
`geox-url`, and much of `tun`/`dns` (`lib/common/task.dart:174-224,355-372`), but
subscription `hosts` entries are merged and kept (`task.dart:363-368`), and DNS
servers the profile names are merged into the effective config
(`task.dart:369-403`). `script` is not a mihomo config key, so it is dropped
silently by the Core.

Expected: at minimum report these as ignored/overridden sections, or strip
`hosts`/`dns`/`tun`/`allow-lan` from an imported profile; today the user has no
signal.

Suspicion: `import.dart:121-128`; `task.dart:363-368` (hosts merge),
`task.dart:377-403` (DNS merge).

---

### F9 (Medium) — Core shadowsocks route drops percent-encoded userinfo (valid SIP002)

**Corpus:** `ss-pct-userinfo`

Repro body:

```
ss://aes-128-gcm%3Arain%2Bpass%2F1%3D@127.0.0.1:20005#ss-pct
```

Observed: Dart → 1 node (`password: rain+pass/1=`). Core
`handleDecodeShareLinks` → `[]` (0 proxies). Go's `url.Parse` does not treat
`%3A` as the user/password separator, `Password()` returns false, the base64
fallback fails, and the link is skipped.

Suspicion: `core/mihomo/common/convert/converter.go:446-466`.

Impact: pasting such a link into an existing profile fails with a generic
"unreadable link" while the subscription importer accepts the same text.

---

### F10 (Medium) — Core vless route keeps unsupported transports as `network: quic`/`kcp`, which mihomo dials as TCP

**Corpus:** `vless-quic` (Core route)

Repro body:

```
vless://b831381d-6324-4d53-ad4f-8cda48b30811@127.0.0.1:20001?encryption=none&security=none&type=quic&quicSecurity=aes&key=abc#quic
```

Observed: Core route emits `{"network":"quic",...}`; `validateConfigFile`
accepts it. `adapter/outbound/vless.go` dispatches only ws/h2/grpc/xhttp/xdrive
and falls through to `dialTCP` (`vless.go:372-390`), so the node silently becomes
plain TCP. Dart skips `quic`/`kcp` with `reason: transport`.

Suspicion: `core/mihomo/common/convert/v.go:79-190` (network is copied, no
whitelist); `core/mihomo/adapter/outbound/vless.go:372-390` (default TCP).

---

### F11 (Medium) — Core vmess route requires `ps`, and drops `fp`/`allowInsecure`

**Corpus:** `vmess-nops` and `vmess-tls-fp` (Core route)

Observed:

* `{"v":"2","add":"127.0.0.1","port":"20007","id":"<uuid>","aid":"0","net":"tcp"}`
  (no `ps`) → Core returns 0 proxies; Dart imports it. `converter.go:302-308`
  requires `values["ps"].(string)`.
* `{"ps":"v-fp",...,"tls":"tls","sni":"localhost","fp":"chrome",
  "alpn":"h2,http/1.1","allowInsecure":true}` → Core emits `tls:true`,
  `alpn`, `skip-cert-verify:false`, `ws-opts.headers:{}`; `fp` (uTLS
  fingerprint) and `allowInsecure` are gone. Dart emits
  `client-fingerprint: chrome` and `skip-cert-verify: true`.

Suspicion: `converter.go:302-308` (`ps`), `:321-354` (tls block reads only
`tls`/`alpn`). Note `v.go:347` does handle `allowInsecure` for the
`vmess://uuid@host` (VMessAEAD) form, but not the base64-JSON form.

Impact: pasted vmess links lose uTLS fingerprinting (anti-censorship) and
self-signed servers fail; no `ps` node disappears entirely.

---

### F12 (Medium) — Core hysteria route writes `auth_str`; mihomo reads `auth-str` → auth lost

**Corpus:** `hysteria1` (Core route)

Repro body:

```
hysteria://127.0.0.1:21004?protocol=udp&auth=rain&peer=localhost&insecure=1&upmbps=10&downmbps=20#hy1
```

Observed: Core route → `{"type":"hysteria","auth_str":"rain",...}`; the profile
validates, but the mihomo option is `proxy:"auth-str"` (verified in
`adapter/outbound/hysteria.go:114`), so the password is dropped at runtime. Dart
emits `auth-str`.

Suspicion: `converter.go:56`.

---

### F13 (Medium) — Core tuic route ignores `allow_insecure`; Dart honours it

**Corpus:** `tuic` (Core route)

Observed: Go output has `sni`, `alpn`, `congestion-controller` but no
`skip-cert-verify`, although the link says `allow_insecure=1`; Dart emits
`skip-cert-verify: true`. `converter.go:118-140` (comment at :123 says the field
is removed from the unofficial standard).

Impact: pasted tuic links to self-signed servers fail; subscription import works.

---

### F14 (Medium) — Core socks/https route forces `skip-cert-verify: true` unconditionally

**Corpus:** `socks5` (Core route)

Repro body:

```
socks5://user:pass@127.0.0.1:20001#socks
```

Observed: `{"type":"socks5",...,"skip-cert-verify":true}` even though the link
has no TLS. For an `https://` link the same line sets `tls: true` plus
`skip-cert-verify: true`, i.e. a pasted HTTPS proxy is always certificate-bypass.
Dart sets `skip-cert-verify` only for `insecure=1/true`.

Suspicion: `converter.go:620-626`.

---

### F15 (Medium) — Core link route drops `wireguard://` links entirely

**Corpus:** `wg-link` (Core route)

Observed: Dart → 1 `wireguard` node; Core `handleDecodeShareLinks` → `[]`. The
scheme switch in `ConvertsV2Ray` has no `wireguard`/`wg` case
(`converter.go:36-...`). The paste flow then throws a generic
`shareLinksInvalid` (`profiles.dart:1226-1238`).

---

### F16 (Medium) — sing-box `udp_over_tcp` is silently ignored

**Corpus:** `singbox-udp-over-tcp`

Repro body (excerpt):

```json
{"type":"shadowsocks","tag":"ss-ut","server":"127.0.0.1","server_port":20005,
 "method":"aes-128-gcm","password":"x","udp_over_tcp":{"enabled":true,"version":2}}
```

Observed: emitted proxy has no `udp-over-tcp`/`udp-over-tcp-version`, and
`hasLosses=false`. Mihomo supports both options
(`adapter/outbound/shadowsocks.go:53-54`). This is a pure silent loss.

Suspicion: `singbox_config.dart:573-586` (shadowsocks branch reads only
method/password/plugin).

---

### F17 (Low-Medium) — sing-box selector/urltest groups vanish without a loss report

**Corpus:** `singbox-selector-missing`, `singbox-selector-missing-multi`

Observed: a `selector`/`urltest` whose members do not exist is removed by
`_planGroups`; when no main group survives, `_planGroups` returns `null` and the
profile gets only the synthetic `PROXY` group. `groups=1`, `hasLosses=false`.
The user's group name/structure disappears silently.

Suspicion: `singbox_config.dart:243-246` (main group missing → `null`), no
`hasOtherLosses` on that path; synthetic group comes from
`subscription_links.dart:1979-2050`.

---

### F18 (Low-Medium) — Unknown-format bodies are stored unvalidated

**Corpus:** `clash-proxies-map`, `clash-deep`, `unknown-html`

Observed: a Clash file with `proxies:` as a map (typo) is classified `unknown`
with `hasLosses=false`, `rejectCoreFallback=false`; the Core rejects it
(`cannot unmarshal !!map into []map[string]interface {}`). HTML likewise is
`unknown`, `hasLosses=false`, and the Core rejects it. The manual/file import
path commits with `allowInvalid: true`
(`providers/actions/profiles.dart:604,626`; `models/profile.dart:869`), so the
profile is saved even though the Core cannot load it.

Suspicion: `import.dart:110-127` (unknown passthrough; only JSON with
`outbounds` sets `rejectCoreFallback`).

---

### F19 (Low) — Recognized configs with no nodes are hard-rejected

**Corpus:** `xray-freedom-only`, `xray-inbounds-only` (ok),
`singbox-tls-disabled-reality`

Observed: an Xray client config whose only outbounds are `freedom`/`blackhole`/
`dns` (a valid direct-only client) produces `Recognized import is invalid`
rather than "recognized, no proxies"; a sing-box config whose only node has
`tls.enabled:false` + reality enabled likewise throws. `xray-inbounds-only` is
correctly rejected via `rejectCoreFallback`.

Suspicion: `import.dart:146-165`; no "recognized but empty" result type.

---

### F20 (Low) — Node names keep control characters from the fragment

**Corpus:** `links-control-real`

Repro body:

```
vless://<uuid>@127.0.0.1:20001?encryption=none&security=none&type=tcp#a%07b%00c%0Ad
```

Observed: name becomes `a\x07b\x00c\nd` (emitted as YAML escapes); the Core
validates the profile. No sanitisation in
`subscription_links.dart:241-250` (`_decodeComponent`/`_displayName`). Risk is
log/UI spoofing, not config failure.

---

### F21 (Medium) — `spx`/`spiderX` is dropped; only the Dart link route reports it

**Corpus:** `vless-spx`, `xray-reality-spiderx`

Observed: Dart's share-link parser drops `spx` and sets only `hasOtherLosses`
(not `hasSecurityLoss`); the Core link route drops it with no signal. The Xray
JSON path at least sets `x-s-security-loss` — in fact it flags it as a *security*
loss, so the same field is classified differently across the three import routes.

Expected: one classification for the field (it is a REALITY fallback path, not a
TLS check) and a report on every route.

Suspicion: `subscription_links.dart:847` and `:1088`
(`if ((params['spx'] ?? '').isNotEmpty) onLoss();`),
`xray_security.dart:56` (`spiderX` → `losses`), `v.go:39-62` (no `spx` read).

---

### F22 (Info) — Xray dedupe merges outbounds that differ only by tag; 20001 distinct-tag duplicates → 1 node, `hasLosses=false`

**Corpus:** `xray-20001`

Observed: 20001 outbounds with identical endpoint/uuid and different tags →
`nodes=1`, `hasLosses=false`. `_fingerprint` deliberately excludes only `name`
(`xray_config.dart:1315-1317`) and `_read` merges by key
(`xray_config.dart:752-777`). Rules/balancers that referenced the dropped tags
all resolve to the surviving proxy. Intended dedupe, but unreported.

---

### F23 (Info) — CRLF in ws host/path is preserved but neutralised by net/http

**Corpus:** `vless-crlf-host`

Observed: converted `ws-opts` contains `path: "/ws\r\nInjected: 1"` and
`headers.Host: "evil\r\nx"`, and the profile validates. A standalone Go probe
with the same values shows `http.Request.Write` escapes the path
(`/ws%0D%0AInjected:%201`) and replaces header newlines with spaces
(`X-Test: a  Injected: 1`), so there is no header injection in the mihomo
transport as written. No action required, but no converter-side validation
either.

---

## Parity matrix (same link: Dart importer vs Core `decodeShareLinks`)

| Link | Dart | Core route | Consequence |
|---|---|---|---|
| `security=reality` + valid `pbk` | reality node | reality node | parity (Core adds `xudp`) |
| `security=reality`, no `pbk` | rejected (security) | **TLS-only node** | F4 |
| `security=reality`, `pbk=short` | rejected (security) | core-reject profile | F4 |
| `security=reality`, bad `pqv` | rejected (security) | core-reject profile | F5 |
| `password=` as public key | reality node | TLS-only node | key alias unsupported in Core |
| `security=none` + `pbk` | plaintext node, no loss | core-reject profile | F5/F6 |
| `spx` | dropped, ordinary loss | dropped silently | F21 |
| `support-x25519mlkem768` | defaults to true for chrome reality | only when explicit | ClientHello divergence |
| `allowInsecure` on vless | `skip-cert-verify: true` | ignored (v.go) | handshake failure |
| `fp` on vmess JSON | `client-fingerprint` | dropped | F11 |
| `allowInsecure` on vmess JSON | `skip-cert-verify` | dropped | F11 |
| vmess without `ps` | imported | dropped | F11 |
| ss percent-encoded userinfo | imported | dropped | F9 |
| `wireguard://` | imported | dropped | F15 |
| `type=quic`/`kcp` | skipped (reported) | emitted, dials TCP | F10 |
| tuic `allow_insecure` | honoured | ignored | F13 |
| hysteria `auth` | `auth-str` | `auth_str` (dead key) | F12 |
| http/https proxy | no insecure flag | forced `skip-cert-verify: true` | F14 |
| ECH | invalid value accepted, clean | ECH dropped | F1 |

## Validator agreement (Dart accept vs Core apply)

All 110 emitted profiles were passed through `validateConfigFile`. 17 were
rejected, and 7 of those rejections were imports the Dart side had reported as
**clean accepts** (the rest were the expected raw-link/unknown passthroughs
where a loss had already been reported):

| Case | Result |
|---|---|
| `vless-ech` | Core reject: bad ECH base64 |
| `xray-ech-lenient` | Core reject: bad ECH base64 |
| `singbox-ech-invalid` | Core reject: bad ECH base64 |
| `clash-dupenames` | Core reject: duplicate proxy name |
| `clash-proxies-map` | Core reject: proxies is a map (Dart: unknown) |
| `unknown-html`, `unknown-random` | Core reject (Dart: unknown) |
| `encrypted-blob`, `masque`, `vless-bad-pbk`/`-bad-pqv`/`-missing-pbk`/`-quic`, `vless-password-alias-pqv`, `vmess-invalid-json`/`-noid`/`-truncated` | Core reject, but importer reported losses/errors |
| `clash-deep` | Core **accepts** an empty profile (unknown passthrough, no losses) |

A 20 000-node profile (`links-20001`) validates successfully, so the Core's own
node limit is not the blocker.

For the Core link route, these constructed profiles fail validation:
`vless-bad-pbk` (invalid REALITY public key), `vless-bad-pqv` (invalid ML-DSA
key), `vless-pbk-no-security` (REALITY requires TLS). `vless-missing-pbk` and
`vless-password-alias` validate as ordinary TLS nodes (the downgrade).

No case was found where the importer reported a clean accept and the Core
silently applied an *empty* profile, except the explicit unknown-passthrough
class (F18) which can be saved via `allowInvalid: true`.

## Defenses that held up

* 16 MiB body limit and 32 MiB converted limit; 16 MiB+ bodies rejected
  (`oversized-16mb`, `oversized-16mb-b64`).
* 20 000-node cap: 20 001 Clash nodes → error; 20 001 share links → 20 000
  nodes with `hasOtherLosses=true`.
* YAML alias bomb → `Import exceeds node limit` (bounded traversal).
* Duplicate names in link/sing-box conversion are renamed (`dup`, `dup 2`).
* Reserved names (`DIRECT`) in share links become `DIRECT node`.
* BOM, base64 std/url-safe/missing padding, whitespace, `#announce`/`://routing`
  directives, emoji/`#` in names, IPv6 brackets, `@` in SS password: parsed.
* Merge keys/anchors: Clash passthrough reaches the Core unchanged and
  validates (`clash-anchors`).
* Duplicate YAML keys and tab indentation are rejected (hard error, not
  silent).
* Xray mux mapping is faithful (`mux.cool` with max/xudp concurrency);
  `mux` on non-vless is reported as a loss.
* Xray balancer/rules/chains and `dialer-proxy` are carried; unresolvable
  chains are skipped with `hasSecurityLoss=true`.
* sing-box `multiplex` (`smux`), `detour` chains, `urltest` are carried;
  unknown outbound types are reported.
* WireGuard/AmneziaWG confs produce valid peers/keys/amnezia options.
* CRLF payloads are neutralised by net/http at dial time (F22).

## Highest-impact fixes

1. F1/F4/F5: validate REALITY public key / M-LDSA / ECH at the Core link
   boundary and use a strict base64 ECH check in Dart.
2. F6: never drop `pbk`/`sid`/`pqv` without a security-loss signal in Dart.
3. F2/F3: preserve the security bit and node names when everything is skipped.
4. F7/F8: validate or sanitise the Clash passthrough (duplicate names, `hosts`,
   `dns`, `tun`, controller/secret).
