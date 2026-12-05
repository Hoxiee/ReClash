# rain-core laboratory

Reproducible evidence for the import paths and the Xray surfaces of rain-core.
`run.py` generates the keys and peer configs, starts stock Xray and sing-box
peers, converts a subscription corpus through the Dart importer, then drives
every resulting proxy through the Core's own parse/apply/listener path against
an HTTP origin and a UDP echo.

The goal is to make compatibility claims reproducible and expose failures that
matter to users. Auditing the lab found an AnyTLS import bug that let UDP bypass
the proxy while TCP used it. It also corrected four rows that had tested a
different node. The importer and tests were fixed; the [report](RESULTS.md)
records the evidence, corrections and limits. Every live row now includes a
blocked-peer control to detect traffic that bypasses the selected proxy.

## What it proves

- A share link, an Xray JSON config and a sing-box JSON config survive the Dart
  importer, are applied by the Core and reach the stock peers in these cases.
- Each live node is explicitly selected in the imported `PROXY` group and carries real TCP **and** UDP: 200 `RAIN-ORIGIN-OK` and an
  exact echoed `UDP-ECHO:rain-lab-udp` datagram are required. Every row also
  runs with only that node redirected to a closed loopback port; both probes
  must then fail. This catches accidental DIRECT routing or another selected node.
- Xray peers: VLESS TCP/TLS/REALITY/REALITY+ML-DSA/Vision/WS/WSS/gRPC/XHTTP/
  HTTPUpgrade, VMess WS, Trojan TCP/WS, Shadowsocks 2022, ECH.
  sing-box peers: Hysteria2, TUIC, AnyTLS.
- Import-time hardening: REALITY without a usable key, REALITY fields outside
  `security=reality`, unsupported transports, and an ECH value the Core cannot
  decode are rejected per link with skip reasons and security-loss flags where applicable.

## Requirements

- Linux (`/proc` is used to verify process ownership), `openssl`, `go`, `flutter`, and a repository prepared with `dart tool/prepare.dart`.
- Xray 26.11.9 at `XRAY_BIN` (default `~/.cache/rain-core/xray/Xray-linux-64-26.11.9/xray`).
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

The harness uses a temporary mihomo home, isolated from the user cache.
The runner rejects missing/duplicate matrix cases, changed conversion artifacts,
nonzero harness exits and occupied listener ports. Logs for every positive and
negative probe remain under `state/logs/`; `state/results.json` records both
matrices, peer versions, revision, dirty state, corpus and harness hashes. The
runner removes old probe results before launching each test. A failed startup
cleans up any peers already started. PID records include Linux process start
identity; legacy integer PID records require manual inspection before removal.

Run runner regression checks with:

```bash
python3 -m unittest discover -s tool/rain_lab -p '*_test.py'
```

## Limits

This is a short loopback interoperability smoke test. It does not exercise the
application's profile-save/UI path, TUN, system proxy, DNS, IPv6 destinations,
MTU/loss/reconnection, large transfers or concurrent sessions. Most TLS cases
allow self-signed certificates, so they cannot prove certificate validation.
ECH configuration plus successful traffic does not prove ECH was negotiated;
wire observation or a peer requiring the feature is needed. WireGuard/Amnezia
is an import/count assertion only, with placeholder keys and no live peer.

The 123-case `attack-cases.json` replay below is exploratory output, not an
asserted regression suite: it has no per-case expected verdicts and is not part
of `all`. External audits cited in the historical reports relied on untracked
`/tmp` fixtures and cannot be reproduced by `all`.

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

- `../../rain-core/README.md` section “Verification”.
- The protocol matrix, adverse findings and their fixes are summarized in
  `RESULTS.md`.
- `IMPORT_AUDIT.md` is the 128-case adversarial import audit and
  `PEER_AUDIT.md` the stock-Xray peer audit. Their raw `/tmp` logs are not
  committed; the reports name the exact repros.
- `attack-cases.json` is the committed subset of that adversarial corpus
  (123 cases; oversized bodies are omitted). To replay it:

  ```bash
  cp tool/rain_lab/attack-cases.json tool/rain_lab/state/cases/cases.json
  python3 tool/rain_lab/run.py convert
  jq -r 'to_entries[] | select(.value.error) | "\(.key): \(.value.error)"' \
    tool/rain_lab/state/out/summary.json
  ```

  The lab corpus is regenerated by `prepare.py` on the next normal run.
