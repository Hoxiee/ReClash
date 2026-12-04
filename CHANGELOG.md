# Changelog

<!-- Generated from release_notes/ by `dart run tool/changelog.dart changelog`. Edit the notes, not this file. -->

## v0.1.0

**Clean install required.** The update will not install over ReClash: Android rejects the RainClash package
(different application id and signature), and the desktop updater has no ReClash asset to install. Back up
ReClash, install RainClash manually, then restore.

### Breaking changes

- **New application identity**: RainClash uses `com.rainclash`, its own Windows AppId, macOS bundle and Helper, Linux
  package and application id, binaries, services and data directories. User-Agent, HWID input, TUN device, WebDAV
  root, backup names and update assets use the RainClash name. It installs beside ReClash, and existing ReClash
  settings are not read in place.
- **Manual migration**: ReClash does not auto-update to RainClash. Back up ReClash first, install RainClash, then use
  Restore. After a successful restore, remove the old ReClash installation yourself.
- **Links and provider contract**: The URL scheme is now `rainclash://`. Provider headers use the `rainclash-*`
  prefix; appearance, policy, power-button labels, wallpaper and widgets now come from the hosted file named by the
  `rainclash-config` header, not from the subscription response. Self-hosted update mirrors need
  `updates.prefer-mirror` to stay ahead of GitHub.

### New

- **Simple dashboard**: new installs open a big-button dashboard whose pages swipe for everyday controls, with an
  update button, adaptive glass, a traffic forecast that estimates when the quota runs out and a data usage sheet with
  7-day, 30-day and all-time charts. The smart power button reports Protected only after the connection is verified,
  heals a broken connection step by step, offers another server and resumes after renewal. The dashboard can also be
  installed as a local web page for your network.
- **Diagnostics**: a health card opens the connection path step by step, Android system checks (VPN access, competing
  VPNs, Private DNS, captive portals, battery restrictions, always-on VPN and lockdown), and environment conflicts
  with other VPNs, DPI bypass tools, hosts entries and foreign proxies, each with a fix, a retry and an undo. Reports
  can be sent, shared or saved.
- **Speed test**: latency, download and upload through a chosen route, with a history and a result page; the favorites
  band tests every favorite at once.
- **Profiles wallet**: profiles show as wallet passes with the provider logo and brand tint, while the classic grid
  stays behind a toggle, and each profile keeps its own favorites. Imports show a preview; a rejected import stays as
  a draft that retries and explains why. Android TV takes profiles from a phone instead of the camera.
- **Site lock**: pin sites or whole groups to chosen exits, with a kill switch that keeps them blocked outside the
  tunnel, presets that follow their own updates and a Claude preset.
- **Proxy chains**: build an entry, optional middle and exit chain, or use one a provider offers, and pick it in the
  main group.
- **Telegram without a VPN**: a local relay connects Telegram over WebSocket through a chain of secure and fallback
  routes, independent of the profile; on Android it survives kills, reboots and network changes.
- **Requests**: connections and DNS share one page with filters, path, timeline, traffic and address details, and
  actions to close connections or clear the DNS cache.
- **Auto routing**: scenarios that set groups, routes and per-network tunnel modes, imported as one bundle, edited on
  one page and followed live in the hub.
- **Desktop updates**: Windows, macOS and the Linux AppImage apply updates at launch, on quit or after idle time
  without interrupting a connection; the update sheet lists the notes of every skipped release, and mirrors race.
- **Provider platform**: providers deliver widgets, banners, notes, theme colors, power-button labels, favorites,
  chains and signed update mirrors through one hosted file.
- **Imports**: TrustTunnel links, extension nodes and share-link fields from MASQUE, Xray and INCY, mux.cool, freedom
  outbounds and WireGuard DNS and IPv6 endpoints import without dropping fields, and rain-core v1.19.34-rain.3
  (mihomo v1.19.34) validates a profile the way it will be applied.
- **Seasonal backgrounds, snow and donations**: seasonal effects behind the app, snowflakes you scatter by holding the
  power button during seasonal snow, and a donation page with regional payment cards, Tribute and crypto wallets.

### Improved

- **Defaults**: fresh installs use TUN takeover and strict routing on Windows; the Android VPN starts with IPv6 on and
  app bypass off, the system proxy stays off except on macOS, and page swipes are off.
- **macOS without a Developer ID**: ad-hoc builds install the privileged Helper and start the TUN after one
  administrator prompt.

### Fixed

- Linux: resizing or maximizing a window no longer freezes it on Wayland.
- Pinned proxy group headers no longer paint a rectangle over the wallpaper.
- Add-subscription and problem-report sheets keep their rounded card on a wide window.
- Adding or refreshing a profile waits for the Core to start, so the first import after setup works.

### Known issues

- Without a Developer ID, macOS builds stay ad-hoc: Gatekeeper blocks a downloaded DMG until Open Anyway, and an ad-hoc
  update asks for the administrator password again to refresh the Helper.
- Browsers with their own DNS-over-HTTPS can bypass the Linux site lock after an unexpected Core stop.
- On Windows, site-lock keyword and regex entries are enforced only while the Core runs.
