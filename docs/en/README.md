# RainClash documentation

Guides to rain-core, Xray compatibility and the real-server laboratory, alongside RCX auto routing and subscription provider integration.

## Core and compatibility

[What rain-core supports and how it is tested](compatibility/README.md): VLESS REALITY, XHTTP, Xray and sing-box import, the real-peer laboratory and its limits.

## Machine-readable sources

| Resource | Use |
| --- | --- |
| [`provider-config.schema.json`](../../provider-config.schema.json) | JSON Schema of the provider manifest |
| [`rcx-profile.schema.json`](../../rcx-profile.schema.json) | JSON Schema of RCX profiles and scenarios |
| [`provider_standard.g.json`](../../provider_standard.g.json) | Generated registry of every provider header, alias and manifest field |

## Conventions

- Header names are case-insensitive. A header name in `code` links to its entry in the header reference.
- Every page is built from `docs/` in the RainClash repository; the source link on each page names the exact commit.
