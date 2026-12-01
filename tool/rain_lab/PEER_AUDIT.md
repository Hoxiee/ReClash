# Xray-specific surfaces of rain-core, tested against real Xray peers

Date: 2026-12-01. Repo untouched (read-only). All work under `/tmp/xraylab`.
Core under test: `core/.mihomo` @ `0455d0d2`, loaded through the repo harness
(`tool/rain_lab/harness/lab_harness_test.go`, prebuilt `/tmp/rainlab/lab.test`)
which applies YAML via the Core's own `ParseRawConfig` + `hub.ApplyConfig` +
`updateListeners`, then probes HTTP (mixed listener) and SOCKS5 UDP.

Peers:
- Xray 26.11.9 (`~/.cache/mihomo-patches/xray/Xray-linux-64-26.11.9/xray`), stock.
- Xray 24.12.31 in Docker (`ghcr.io/xtls/xray-core:24.12.31`).
- Origin target: container `rain-origin`, HTTP `172.19.0.8:18899`, UDP echo `172.19.0.8:18898`; UDP/443 echo container used for mux tests (`172.19.0.9:443`, stopped afterwards).
- Ports 22000–22499; every server pid recorded and stopped.

Result legend: **PASS** = TCP 200 `RAIN-ORIGIN-OK /lab` **and** UDP echo;
**FAIL** = one of them failed (exact bytes quoted); **N/A** = not expressible /
peer lacks the feature.

## Matrix

| # | Feature / case | Client config | Peer | Result | Evidence |
|---|---|---|---|---|---|
| 1 | XHTTP h2, server mode `auto`, client `auto` | `network: xhttp`, `alpn:[h2]`, `xhttp-opts.mode: auto` | Xray 26.11.9 | PASS | `res/t1-h2-sauto-cauto.json`, `logs/t1-h2-sauto-cauto*.log` |
| 1 | h2, server `packet-up`, client `auto` | same, mode auto | 26.11.9 | PASS | `res/t1-h2-spacket-up-cauto.json` |
| 1 | h2, server `packet-up`, client `packet-up` | mode packet-up | 26.11.9 | PASS | `res/t1-h2-spacket-up-cpacket-up.json` |
| 1 | h2, server `stream-up`, client `auto` | mode auto | 26.11.9 | **FAIL** | `res/t1-h2-sstream-up-cauto.json`; server log: `packet-up mode is not allowed` (`logs/t1-h2-sstream-up-cauto.log`) |
| 1 | h2, server `stream-up`, client `stream-up` | mode stream-up | 26.11.9 | PASS | `res/t1-h2-sstream-up-cstream-up.json` |
| 1 | h2, server `stream-one`, client `auto` | mode auto | 26.11.9 | **FAIL** | `res/t1-h2-sstream-one-cauto.json`; same server log |
| 1 | h2, server `stream-one`, client `stream-one` | mode stream-one | 26.11.9 | PASS | `res/t1-h2-sstream-one-cstream-one.json` |
| 1 | H3 (TLS ALPN h3 / QUIC), server `auto`, client `auto` | `alpn:[h3]` | 26.11.9 | PASS | `res/t1-h3-sauto-cauto.json` |
| 1 | H3, server `packet-up`, client `packet-up` | `alpn:[h3]`, mode packet-up | 26.11.9 | PASS | `res/t1-h3-spacket-up-cpacket-up.json` |
| 1 | H3, server `auto`, client `packet-up` | `alpn:[h3]`, mode packet-up | 26.11.9 | PASS | `res/t1-h3-sauto-cpacket-up.json` |
| 2 | `download-settings` split (download via second address) | `xhttp-opts.download-settings: {server,port=22025}` forwarder→same inbound | 26.11.9 | PASS | `res/t2d.json`; `logs/t2d-socat.log` (accepted conn on 22025 → 22021, transfer, exit 0) |
| 2 | `h2-flow-control: true` | h2, packet-up | 26.11.9 | PASS | `res/t2e-h2flow-control.json` |
| 2 | `h2-flow: {enabled, max-*-receive-window}` | h2, packet-up | 26.11.9 | PASS | `res/t2e-h2flow-block.json` |
| 2 | `h2-flow.enabled: false` | h2, packet-up | 26.11.9 | PASS | `res/t2e-h2flow-off.json` |
| 3 | REALITY old peer 24.12.31, no ML-KEM flag | `reality-opts` (chrome) | 24.12.31 | PASS (adaptive: first hello refused, memo flips) | `res/t3-old2412-auto.json`; `logs/t3-old2412-auto.client.log`: `handshake with X25519MLKEM768=true failed, next attempt uses false` → `X25519MLKEM768=false confirmed` |
| 3 | REALITY 24.12.31, forced `support-x25519mlkem768: true` | same + flag | 24.12.31 | **FAIL (fail-closed)** | `res/t3-old2412-force.json` (HTTP 502, UDP timeout); `logs/t3-old2412-force.client.log`: `x509: certificate signed by unknown authority`; server: `REALITY: processed invalid connection` |
| 3 | REALITY 26.11.9, auto / forced ML-KEM | same | 26.11.9 | PASS / PASS | `res/t3-new26-auto.json`, `res/t3-new26-force.json` |
| 4 | REALITY ML-DSA-65, correct `mldsa65-verify` | `reality-opts.mldsa65-verify` | 26.11.9 (`mldsa65Seed`) | PASS | `res/t4-correct.json` |
| 4 | ML-DSA-65 wrong pin | wrong verify key (same length) | 26.11.9 | **FAIL (fail-closed)** | `res/t4-wrong-pin.json`; `logs/t4-wrong-pin.client.log`: `x509: certificate has expired ...` then `x509: certificate signed by unknown authority` |
| 4 | pin set, server without seed | same | 26.11.9 | **FAIL (fail-closed)** | `res/t4-no-seed-server.json`, `logs/t4-no-seed-server.client.log` |
| 5 | ECH, `ech-opts.config` | `ech-opts: {enable, config}` | 26.11.9 (`echServerKeys`) | PASS; ECH ext `0xfe0d` on the wire | `res/t5b-ech-config.json`; `logs/ech-proxy.log` (`{"ech": true ... "0xfe0d" ...}`); control without ech-opts: `{"ech": false}` and PASS |
| 5 | ECH, `ech-opts.query-server` | `query-server: udp://127.0.0.1:22055` | 26.11.9 | PASS; DNS query type 65 + ECH ext | `res/t5q-query.json`; `logs/dns-ech.log` (`example.com type=65`); `logs/ech-proxy.log` |
| 5 | ECH + REALITY | reality-opts + ech-opts | 26.11.9 | PASS; ECH emitted but **inert** (server has no ECH keys) | `res/t5r-ech-reality.json`; `logs/ech-reality.log` (ECH ext present, SNI localhost); stock Xray client does the same: `logs/ech-reality-xray.log`, `srv/t5rc-client.json` |
| 6 | `fragment-opts`, VLESS | `packets: tlshello`, `length: "10-20"`, `delay: "30-50"` | 26.11.9 TLS | PASS; ClientHello split into 23/23/16-byte TCP segments ~45 ms apart | `res/t6-vless-frag.json`; `logs/t6b.pcap` (tcpdump on host lo, `length 23`, `length 23`, `length 16`, each ACKed); `logs/t6b-frag.client.log` |
| 6 | `fragment-opts`, Trojan | same | 26.11.9 TLS | PASS | `res/t6-trojan-frag.json`; `logs/t6-trojan.relay.log`: first 12 writes 15–24 bytes vs plain `[1501, 64, 90, ...]` |
| 6 | control: no fragment-opts (VLESS/Trojan) | — | 26.11.9 | PASS; no split | `res/t6-vless-plain.json`, `res/t6-trojan-plain.json`, `logs/t6-vless.relay.log` |
| 7 | mux.cool `xudp-proxy-udp443: reject`, UDP/443 | `mux.cool.enabled: true` | 26.11.9 | PASS for TCP, **UDP/443 rejected as designed** | `res/t7b-reject.json`; `logs/t7b-reject.client.log`: `mux.cool rejected UDP/443 traffic`; server has no 443 session (`logs/t7b-reject.log`) |
| 7 | `allow`, UDP/443 | same | 26.11.9 | PASS through the shared mux carrier | `res/t7b-allow.json`; `logs/t7b-allow.log`: same session id for `tcp:...18899` and `udp:...443` + `XUDP new` |
| 7 | `skip`, UDP/443 | same | 26.11.9 | PASS, but on a *new* mux.cool carrier (see D2) | `res/t7b-skip.json`; `logs/t7b-skip.log`: UDP session id differs from the TCP carrier, still `tcp:v1.mux.cool` + `common/mux` |
| 7 | control: stock Xray `xudpProxyUDP443: skip` | Xray client mux | 26.11.9 | `received request for udp:172.19.0.9:443` (no mux) | `logs/t7ctl-skip.srv.log`; allow control `logs/t7ctl-allow.srv.log` |
| 8 | mihomo `hysteria2` vs Xray hysteria2 inbound | — | 26.11.9 | **N/A** | `logs/t8-hysteria2-untestable.log`: `failed to load inbound detour config for protocol hysteria2 > unknown config id: hysteria2`; binary has no `proxy/hysteria2` strings |
| 8 | mihomo `masque` vs Xray masque inbound, HTTP/2 | `type: masque`, `network: h2`, `headers.Authorization: Basic …` | 26.11.9 | PASS, full L3 (TCP+UDP) | `res/t8b-masque-h2.json`; `logs/t8b-masque.log`: `processing from udp:10.77.0.2:65020 to udp:172.19.0.8:18898`; `yaml/t8b-masque-h2.yaml` |
| 8 | masque default (`network` unset, h3) vs h2-only inbound | `type: masque` | 26.11.9 | FAIL (expected: default is QUIC, server offers h2 only) | `logs/t8-masque.log`: `MASQUE: TLS handshake failed > EOF`; `res/` has no pass |
| 8 | mihomo `wireguard` vs Xray wireguard inbound | `type: wireguard`, `ip: 10.66.0.2` | 26.11.9 | PASS, full L3 (TCP+UDP) | `res/t8-wg.json`; `logs/t8-wg.log` |
| 9 | `type: freedom` (patch 0070) | `type: freedom`, `udp: true` | none (direct) | PASS TCP+UDP, `proxy_type: Freedom` | `res/t9-freedom.json` |
| 9 | `freedom` + `fragment-opts` path | `fragment: {packets: tlshello, …}` | none | PASS TCP+UDP | `res/t9-freedom-frag.json` |
| 10 | Sniffer `PROTOCOL,tls,pA` | `sniffer.enable`, TLS ports 22099; target `tls.lab` | 26.11.9 | PASS → pA | `logs/t10b-client.log`: `match Protocol(tls) using pA`; pA server log `received request for tcp:127.0.0.1:22099` (`logs/t10b-srv0.log`) |
| 10 | Sniffer `PROTOCOL,http,pB` | HTTP ports 18899; target `origin.lab` (Host: origin.lab) | 26.11.9 | PASS → pB | `logs/t10b-client.log`: `match Protocol(http) using pB`; `logs/t10b-srv1.log`: `received request for tcp:172.19.0.8:18899` |
| 10 | Sniffer `PROTOCOL,http,pB`, IP-addressed request | target `172.19.0.8:18899`, Host: 172.19.0.8 | 26.11.9 | **FAIL** (see D1) | `logs/t10c-client.log`: `[Sniffer] All sniffing sniff failed`, `match Match using DIRECT`; pB server log empty |
| 10 | Sniffer `PROTOCOL,quic,pC` | QUIC ports 443; real QUIC Initial (openssl, SNI example.com) | 26.11.9 | PASS → pC | `logs/t10b-client.log`: `match Protocol(quic) using pC`; `logs/t10b-srv2.log`: `udp:172.19.0.8:443` |

## Notes behind the matrix

**XHTTP `auto`.**
`auto` on the client (no REALITY) resolves to `packet-up`; REALITY+`auto` resolves
to `stream-one` (`stream-up` when `download-settings` is present). This matches
stock Xray, who fail identically: `logs/t1ctl-stream-up.log` and
`logs/t1ctl-stream-one.log` contain `packet-up mode is not allowed` for an Xray
26.11.9 client with `mode: "auto"`, while `mode: "auto"` vs an `auto` server
passes (`logs/t1ctl-auto.log`). Xray source `transport/internet/splithttp/dialer.go`
lines 335–341 (`auto` → `packet-up`; REALITY → `stream-one`/`stream-up`).
So auto-vs-stream-* FAIL is upstream semantics, not a regression.

**XHTTP `download-settings`.** A *second Xray inbound* is not a valid download
endpoint: XHTTP sessions (`requestHandler.sessions`) are per listener, so the
download GET reaches an empty session and hangs. Both mihomo and a stock Xray
26.11.9 client hang this way (`logs/t2-dl.client.log`,
`logs/t2b-client.log`). The working layout is the same inbound reachable at a
second address (TCP forwarder, like a CDN); that passes, and the forwarder log
proves the download connection used the second address: `logs/t2d-socat.log`
(`accepting connection ... 127.0.0.1:56542 on ... 22025`, `opening connection to
127.0.0.1:22021`, `starting data transfer loop`, `exiting with status 0`).

**`h2-flow` / `h2-flow-control`.** Accepted by the parser and live against stock
Xray in all forms tested (`h2-flow-control`, full `h2-flow` block, `enabled:
false`). The block is client-side HTTP/2 flow tuning; stock Xray 26.11.9 has no
`h2Flow` key (0 occurrences in the binary), so it is inert on the server and
traffic flows normally. `yaml/t2e-*.yaml`, `res/t2e-*.json`.

**REALITY ML-KEM.** Forced `support-x25519mlkem768: true` breaks 24.12.31: the
old REALITY server hands the unknown key share to its cover site and the client
sees the cover certificate (`x509: certificate signed by unknown authority`),
i.e. it fails closed. Auto policy recovers on the next dial by memo flip
(`component/tls/reality.go:180-215`, log lines in `logs/t3-old2412-auto.client.log`).
Same flag against 26.11.9 passes.

**ML-DSA-65.** Server `realitySettings.mldsa65Seed` + client
`reality-opts.mldsa65-verify` interop; wrong pin and pin-without-seed fail
closed. Constraint from Xray: the REALITY target certificate must be larger than
3500 bytes. With the small lab cert (~900 B) even a stock Xray 26.11.9 client
failed (`logs/t4c-srv.log`: `handshake did not complete successfully`), so the
tests use a 5241-byte RSA-8192 target certificate (`certs/big.pem`), and the
same target is used in the REALITY matrix.

**ECH.** `ech-opts.config` and `ech-opts.query-server` both put a real ECH
extension (`0xfe0d`) in the ClientHello and complete the handshake
(`logs/ech-proxy.log`, `logs/dns-ech.log`). ECH + REALITY: mihomo emits the ECH
extension but the REALITY server has no ECH keys and ignores it; traffic passes.
Stock Xray 26.11.9 behaves identically (its client also emits `0xfe0d` through
REALITY: `logs/ech-reality-xray.log`), so this is inherent to REALITY, not a
mihomo divergence.

**mux.cool UDP/443.** `reject` never dials (client error `mux.cool rejected
UDP/443 traffic`), `allow` rides the *same* carrier as TCP (same session id in
`logs/t7b-allow.log`), `skip` bypasses the pool (separate carrier, new session
id, `logs/t7b-skip.log`). See D2 for the wire difference from Xray.

**Sniffer defaults.** The harness starts from mihomo defaults
(`sniffer.override-destination: true`, `parse-pure-ip: true`,
`config/config.go:610-615`, with `ParsePureIp`/`OverrideDest` at 614-615). With defaults, a pure-IP destination is replaced by
the sniffed SNI/Host: a QUIC Initial with SNI `localhost` sent to
`172.19.0.8:443` was dialed as `127.0.0.1:443` (`logs/t10-client.log`,
`logs/t10-srv2.log`). With `override-destination: false` the original IP is kept
(`logs/t10b-client.log`, `logs/t10b-srv2.log`). This is upstream mihomo
behavior, recorded because it silently changes IP-addressed destinations.

## DEFECTS

### D1. `PROTOCOL,http` never matches HTTP sent to an IP-literal destination

**Repro (minimal):**
```yaml
log-level: debug
sniffer:
  enable: true
  override-destination: false
  sniff:
    HTTP: {ports: ["18899"]}
proxies:
  - {name: pB, type: vless, server: 127.0.0.1, port: 22082, uuid: <uuid>, tls: true,
     servername: localhost, skip-cert-verify: true}
rules:
  - PROTOCOL,http,pB
  - MATCH,DIRECT
```
Then `SOCKS5 CONNECT 172.19.0.8:18899` + `GET /lab HTTP/1.1\r\nHost: 172.19.0.8\r\n\r\n`.
Observed (`logs/t10c-client.log`):
```
level=debug msg="[Sniffer] All sniffing sniff failed with from [127.0.0.1:45372] to [172.19.0.8:18899]"
level=info  msg="[TCP] 127.0.0.1:45372 --> 172.19.0.8:18899 match Match using DIRECT"
```
pB receives nothing. The same request with `Host: origin.lab` (domain target)
matches `Protocol(http) using pB` (`logs/t10b-client.log`).

**Cause:** two cooperating limits.
1. `core/.mihomo/component/sniffer/http_sniffer.go:339-366` — `parseHost`
   returns `errHostIsIP` for an IP literal (`:364-365`); `SniffData` surfaces it,
   and `dispatcher.go:445-450` drops the candidate permanently instead of
   accepting an empty host with protocol `http` (the sniffer already does exactly
   that for a request with no `Host` line, `http_sniffer.go:176-182`).
2. For a pure-IP destination the grow-and-retry path is skipped: `TCPSniff`
   calls `classifyDomainProtocolTCP` only when `metadata.Host != ""`
   (`dispatcher.go:198-205`), and the protocol-only pass peeks a fixed 20 bytes
   (`dispatcher.go:290-309`, `protocolSniffWant = 20`), which cannot contain a
   request line plus `Host:` header.

**Impact:** `PROTOCOL,http` rules silently fall through for LAN/IP-addressed
HTTP; only domain-addressed HTTP classifies.

### D2. mux.cool `xudp-proxy-udp443: skip` still uses a Mux.Cool carrier on the wire

**Repro:** the item-7 client YAML with `xudp-proxy-udp443: skip`
(`yaml/t7b-skip.yaml`), UDP/443 echo target. Observed (`logs/t7b-skip.log`):
```
[Info] [2690548090] proxy/vless/inbound: received request for tcp:v1.mux.cool:0
[Info] [2690548090] common/mux: received request for tcp:172.19.0.8:18899
[Info] [1175437275] proxy/vless/inbound: received request for tcp:v1.mux.cool:0
[Info] [1175437275] common/mux: received request for udp:172.19.0.9:443
[Info] [1175437275] common/mux: XUDP new [...]
```
Stock Xray 26.11.9 with `xudpProxyUDP443: "skip"` against the same server emits a
plain VLESS UDP request instead (`logs/t7ctl-skip.srv.log`):
```
proxy/vless/inbound: received request for udp:172.19.0.9:443
```
(and `allow` shows the mux carrier, `logs/t7ctl-allow.srv.log`).

**Cause:** the skip branch hands the packet to the base proxy
(`core/.mihomo/adapter/outbound/muxcool.go:152-160`), but mihomo's VLESS UDP is
implemented as XUDP over a Mux.Cool carrier
(`core/.mihomo/adapter/outbound/vless.go:434-461`, `vmessSing.NewXUDPConn`), so
the "plain VLESS" path is still Mux.Cool framing. The pool *is* bypassed (new
carrier, separate session id), so the functional intent is met, but the wire is
not what `muxcool.go:32-33` ("skip (UDP/443 goes over plain VLESS)") and Xray
document `skip` to be; a server or middlebox that rejects Mux.Cool cannot be
served by `skip`. Severity: low/medium.

## Not defects (checked and explained)

- XHTTP `auto` client vs `stream-up`/`stream-one` servers: matches Xray exactly
  (server rejects `packet-up`; stock client fails the same way).
- `download-settings` needing the same inbound behind another address: Xray
  server session model, both clients behave the same.
- Forced REALITY ML-KEM vs old servers, with auto fallback: working as designed.
- ML-DSA-65 target-certificate size requirement (>3500 B): Xray constraint,
  reproduced with stock Xray client too.
- ECH + REALITY ECH extension being inert: stock Xray behaves identically.
- MASQUE `network: h2` requirement for an h2-only endpoint: alpn decides the
  HTTP version in Xray; default is QUIC/h3.
- mihomo `hysteria2` client vs Xray hysteria2 inbound: **untestable** — Xray
  26.11.9 has no hysteria2 inbound (`logs/t8-hysteria2-untestable.log`).

## Artifact index

- `yaml/*.yaml` client profiles, `srv/*.json` peer configs.
- `res/*.json` harness verdicts (`http`, `udp`, errors).
- `logs/*.log` client and peer logs; `logs/*.client.log` Core logs;
  `logs/t6b.pcap` fragmented ClientHello capture; `logs/ech-proxy.log`,
  `logs/dns-ech.log` ECH wire evidence.
- Helpers: `common.py`, `reality_common.py`, `echproxy.py`, `recvproxy.py`,
  `dns_ech.py`, `quiccap.py`, `t1..t10*.py`.
