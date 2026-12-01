# rain-core laboratory

Reproducible evidence for the import paths and the Xray surfaces of rain-core.
`run.py` generates the keys and peer configs, starts stock Xray and sing-box
peers, converts a subscription corpus through the Dart importer, then drives
every resulting proxy through the Core's own parse/apply/listener path against
an HTTP origin and a UDP echo.

## What it proves

- A share link, an Xray JSON config and a sing-box JSON config survive the Dart
  importer and are applied by the Core without losing the transport.
- Each live node carries real TCP **and** UDP: 200 `RAIN-ORIGIN-OK` and an
  echoed `UDP-ECHO:` datagram are required, not a header-only delay probe.
- Xray peers: VLESS TCP/TLS/REALITY/REALITY+ML-DSA/Vision/WS/WSS/gRPC/XHTTP/
  HTTPUpgrade, VMess WS, Trojan TCP/WS, Shadowsocks 2022, ECH.
  sing-box peers: Hysteria2, TUIC, AnyTLS.
- Import-time hardening: REALITY without a usable key, REALITY fields outside
  `security=reality`, unsupported transports, and an ECH value the Core cannot
  decode are rejected per link with the security flag, not silently weakened.

## Requirements

- `go`, `flutter`, and a repository prepared with `dart tool/prepare.dart`.
- Xray 26.11.9 at `XRAY_BIN` (default `~/.cache/mihomo-patches/xray/Xray-linux-64-26.11.9/xray`).
- sing-box 1.13 at `SINGBOX_BIN` (default `tool/rain_lab/cache/sing-box`).

## Run

```bash
# everything: generate state, start peers, convert, assert, live matrix, stop
SINGBOX_BIN=/path/to/sing-box python3 tool/rain_lab/run.py all

# step by step
python3 tool/rain_lab/run.py prepare    # keys, certs, peer configs, cases
python3 tool/rain_lab/run.py start
python3 tool/rain_lab/run.py convert    # Dart importer
python3 tool/rain_lab/run.py verify     # adverse-case and format assertions
python3 tool/rain_lab/run.py matrix     # live TCP+UDP through the Core
python3 tool/rain_lab/run.py stop
```

`state/` is disposable and ignored by git. `prepare.py --force` regenerates the
keys; the peers must then be restarted.

## Peer constraints found while building this

- **REALITY ML-DSA-65** needs the cover certificate larger than 3500 bytes of
  DER. A small certificate makes even a stock Xray client fail; the generator
  pads the cover certificate instead of weakening the client.
- **ECH** public names need a dot: `xray tls ech --serverName localhost`
  produces a config Go clients reject (`validDNSName` refuses single labels).
  The generator uses `ech.lab.local`.
- **Xray freedom** blocks private targets for proxy inbounds by default
  (`finalRules`); the peer allows the loopback lab on purpose.
- **XHTTP `auto`** resolves to `packet-up`, or `stream-one` under REALITY.
  `auto` against a `stream-up`/`stream-one` server is upstream Xray semantics.
- **Hysteria2** is tested against sing-box because Xray 26.11.9 has no
  hysteria2 inbound.

## Evidence from this series

- `../../README.md` (rain-core) section “Verification”.
- The protocol matrix, adverse findings and their fixes are summarized in
  `RESULTS.md` next to this file.
