# rain-core verification results

Historical run: 2026-12-01, on the Linux lab host. See the correction below
before using the multi-node rows as evidence. The automated part is
`python3 tool/rain_lab/run.py all`; the rows marked “external” were run by a
separate peer harness against stock Xray 26.11.9 / 24.12.31 and are recorded
with their configs under `/tmp/xraylab` at the time of the audit.

## Historical live matrix (automated, 26 claimed nodes)

Each row passed HTTP `200 RAIN-ORIGIN-OK /lab` and UDP `UDP-ECHO:rain-lab-udp`
through the Core's mixed listener.

| Family | Nodes |
| --- | --- |
| VLESS | tcp, tls, reality, reality+ML-DSA-65, vision, ws, wss, grpc, grpc+tls, xhttp, xhttp+tls, httpupgrade |
| VMess | ws |
| Trojan | tcp+tls, ws+tls |
| Shadowsocks | 2022-blake3-aes-128-gcm |
| sing-box | hysteria2 (+salamander), tuic (bbr), anytls |
| ECH | VLESS TLS with `ech-opts` |
| Format paths | Xray JSON (reality, xhttp, trojan), sing-box JSON (hy2, tuic, anytls) |

## Converter assertions (automated)

- 5 adversarial links produce 0 nodes and the expected skip kind/security flag:
  `type=quic`, REALITY without `pbk`, REALITY fields with `security=tls`,
  malformed ECH, malformed ML-DSA key.
- Xray JSON = 3 nodes, sing-box JSON = 3 nodes, WireGuard/AmneziaWG = 1 node.

## External peer checks

| Surface | Result |
| --- | --- |
| XHTTP h2 auto / packet-up / stream-up / stream-one (matching modes) | pass, TCP+UDP |
| XHTTP auto vs stream-up/stream-one server | fails identically with a stock Xray client (upstream semantics) |
| XHTTP h3 (QUIC) auto and packet-up | pass |
| XHTTP download-settings via a second address | pass |
| XHTTP h2-flow / h2-flow-control | accepted, live; client-side only |
| REALITY vs 24.12.31 with forced ML-KEM | fail-closed; adaptive policy recovers next dial |
| REALITY ML-DSA correct pin | pass; wrong pin / pin without seed fail closed |
| ECH config and DNS query-server forms | pass, real `0xfe0d` on the wire |
| ECH + REALITY | ECH inert; stock Xray does the same |
| fragment-opts (VLESS, Trojan) | pass; ClientHello split 23/23/16 bytes |
| mux.cool `xudp-proxy-udp443` reject/allow/skip | reject blocks, allow shares the carrier, skip bypasses the pool |
| MASQUE (h2 + Basic auth) vs Xray masque inbound | pass, full L3 TCP+UDP |
| WireGuard vs Xray wireguard inbound | pass, full L3 TCP+UDP |
| freedom outbound (patch 0070) | pass TCP+UDP, also with fragment |
| PROTOCOL tls/http/quic rules | pass for host targets; HTTP to an IP target was fixed and now passes |

## Defects found and closed

| # | Finding | Fix |
| --- | --- | --- |
| 1 | Xray JSON import emitted a Vision+XUDP `mux.cool` block without `enabled: true`; the Core ignored it. | `xray_config.dart` emits `enabled: true`; tests assert it. |
| 2 | The Core's pasted-link decoder read only `pbk`; Xray's `password` alias produced a keyless REALITY node. | rain-core `xray/0071`. |
| 3 | The Core's pasted-link decoder turned `security=reality` without a key into plain TLS, passed invalid keys to the Core, and kept quic/kcp transports that dial as TCP. | rain-core `xray/0072`: per-link validation, remediation, SS/TUIC/VMess/HTTP fixes. |
| 4 | `PROTOCOL,http` never matched an HTTP request to an IP-literal destination. | rain-core `xray/0073`. |
| 5 | The Dart importer dropped `pbk`/`sid`/`pqv` when `security` was absent/none with no loss flag. | Rejects the node with a security loss. |
| 6 | An all-skipped share-link or Xray import lost its skip names and security flag. | Empty-node results keep `skippedNodes` and both loss flags. |
| 7 | Dart accepted an ECH value the Core's strict base64 rejects, which failed the whole profile. | Strict standard-base64 validation; URL/DNS/PEM forms unchanged. |
| 8 | Xray `xhttpSettings.headers` were dropped whenever `extra` was present. | Headers are merged; top-level wins. |
| 9 | Every chrome REALITY import forced `support-x25519mlkem768: true`, which fails closed against pre-26.9 REALITY servers. | The flag is adaptive again; only an explicit link parameter pins it. |
| 10 | sing-box `udp_over_tcp` was silently dropped. | Mapped to `udp-over-tcp` / `udp-over-tcp-version`. |

## Deliberately not changed

- `xudp-proxy-udp443: skip` bypasses the mux pool but the packet still rides
  mihomo's XUDP-over-Mux carrier. It is functionally correct against Xray; the
  README wording, not the code, is what needs the nuance.
- A subscription's `hosts` entries are merged at apply time by the host layer.
  That is product behavior with a provider use case, not an import defect; it
  is called out for a product decision.
- Clash passthrough with duplicate proxy names is accepted by the importer and
  rejected by the Core validator. Renaming would rewrite a user's whole
  document; the save path already surfaces the Core error.

## Correction from the 2026-12-05 audit

The original harness looked up `LAB_PROXY` but never selected it in `PROXY`.
The four non-first rows (`x-xhttp`, `x-trojan`, `sb-tuic`, `sb-anytls`) therefore
proved only that the first node in their profile worked. Reproduction: set
`x-trojan`'s port to 1 in the converted Xray profile and run the old harness
with `LAB_PROXY=x-trojan`. It still returns HTTP 200 and the UDP echo, with
`proxy_type: Trojan`, while routing through `x-reality`.

The old runner also accepted any HTTP 200 and UDP-ECHO prefix, ignored process
exit status and could reuse stale result/profile files. The corrected runner
requires exact payloads, successful exits, matching conversion hashes and all
required case IDs. It retains failure logs and runs a blocked-peer control for
every selected node. Startup now rejects occupied ports and cleans up partial
starts; persisted PID ownership is checked before signalling.

Historical external rows above remain observations, not automated regression
coverage. Their `/tmp` fixtures were not retained. In particular, the automated
ECH row alone cannot establish ECH negotiation, and the WireGuard format count
cannot establish a usable WireGuard tunnel. See README for the full limits.

The first corrected run exposed a product bug in sing-box JSON import:
`sb-anytls` lacked `udp: true`. Its TCP used AnyTLS, but mihomo skipped the
UDP-ineligible MATCH target and fell through to DIRECT. With the AnyTLS peer
changed to port 1, TCP failed while the UDP echo still succeeded; the log
explicitly reported `doesn't match any rule using DIRECT`. The converter now
preserves AnyTLS UDP support, with a regression in
`test/subscriptions/singbox_conversion_test.dart`. The AnyTLS share-link path
already enabled UDP and did not have this defect.

## Corrected live run: 2026-12-05

Linux, stock Xray 26.11.9 (`676eaf6`), sing-box 1.13.0 (`6da7e538`),
rain-core `05388e305dc0b35ec460ba72d01905e7a421cc00`, application base
`0f606e8753f6c7207690afdb104110da53d5be7b` plus the audit fixes in this change.

- All 26 selected nodes passed exact TCP and UDP payload checks.
- All 26 blocked-peer controls stopped both transports, including `sb-anytls`.
- A deliberate `MATCH,DIRECT` mutation was rejected by the negative control.
- Five rejected-link assertions and three import-format counts passed.
- The final harness used a temporary mihomo home instead of the user cache.
- Eleven runner regression tests passed; the importer file passed 21 tests.
- The changed-test selector passed 4,139 tests across 281 selected files after
  automatically rerunning `provider_profile_ui_test.dart` alone. Its initial
  failure was temporary-directory cleanup (`Directory not empty`).
- Flutter analysis passed with one existing informational lint in `egg.dart`.

The final matrix, peer versions and binary hashes remain in ignored
`state/results.json`; each probe has JSON and a log under `state/out/` and
`state/logs/`. All laboratory peers were stopped; `state/pids.json` is empty.
The website's canonical compatibility documents were corrected in all three
source languages. Website snapshots are synchronized separately after the
application source commit; unrelated website changes are outside this audit.
