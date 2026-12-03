<div align="center">

<img src="assets/images/icon.png" alt="RainClash" width="88">

# RainClash

**Xray compatibility. Clash routing. Tested with real servers.**

RainClash is a free, open-source proxy client for Android, Windows, macOS and Linux,
powered by **rain-core**, its patched mihomo (Clash Meta) engine. VLESS REALITY, XHTTP,
Xray JSON and sing-box JSON import, rule routing and provider integration in one app.
No ads, account or registration. Bring your own server or subscription.

**English** · [Русский](README_ru.md) · [简体中文](README_zh_CN.md)

[![Release](https://img.shields.io/github/v/release/Hoxiee/RainClash?include_prereleases&style=flat-square&label=release)](https://github.com/Hoxiee/RainClash/releases)
[![Downloads](https://img.shields.io/github/downloads/Hoxiee/RainClash/total?style=flat-square&logo=github)](https://github.com/Hoxiee/RainClash/releases)
[![License](https://img.shields.io/github/license/Hoxiee/RainClash?style=flat-square)](LICENSE)

[Website](https://rainclash.pages.dev) · [Download](#download) · [Documentation](#documentation) · [Compatibility](docs/en/compatibility/README.md) · [Changelog](CHANGELOG.md) ·
[Build from source](#build-from-source)

<a href="https://t.me/RainClashApp"><img alt="Telegram channel" src="https://img.shields.io/badge/Channel-releases_%26_news-26A5E4?style=for-the-badge&logo=telegram&logoColor=white"></a>
<a href="https://t.me/+YcBp-q29GIU5ODcy"><img alt="Telegram chat" src="https://img.shields.io/badge/Chat-questions_%26_ideas-26A5E4?style=for-the-badge&logo=telegram&logoColor=white"></a>

New releases land in the channel first. Questions, setups and ideas go to the chat.

</div>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="snapshots/preview-dark.png">
    <img alt="RainClash dashboard in a desktop window and on a phone" src="snapshots/preview.png" width="92%">
  </picture>
</p>

> [!NOTE]
> RainClash 0.1.0 is the first release under the new application identity. ReClash installs do not auto-update; install RainClash manually and restore a backup.

## Xray compatibility, with evidence

RainClash ships [rain-core](https://github.com/Hoxiee/rain-core), a reviewable patch series on mihomo.
It adds client-side Xray features including REALITY with ML-DSA-65 verification, XHTTP,
VLESS Mux.Cool and XUDP, ECH, finalmask and fragmentation. Imported Xray and sing-box configurations
are converted to rain-core's configuration; support is bounded by the fields and transports the importer preserves.

The [rain-core laboratory](tool/rain_lab/README.md) checks the full path: **import → Core parse/apply → TCP and UDP**
against stock Xray and sing-box servers. A latency response alone does not pass: each live node must return the
expected HTTP body and UDP echo. The [recorded run of December 1, 2026](tool/rain_lab/RESULTS.md) covers
26 live nodes, 5 rejected adversarial links and format assertions. Separate peer audits cover additional surfaces.
The results are dated and scoped to the peer versions and configurations in the report.

- [Compatibility and limits](docs/en/compatibility/README.md): supported families, import behavior and test scope.
- [Reproduce the lab](tool/rain_lab/README.md) and [inspect the results](tool/rain_lab/RESULTS.md).
- This is a mihomo-based client with Xray compatibility. It does not embed the full Xray engine or support every Xray setting.

## TLS fingerprints and versions

The bundled rain-core is based on mihomo v1.19.34 and pins metacubex/utls v1.9.0-alpha.1. These are TLS ClientHello templates selected by `client-fingerprint`, not HTTP User-Agent strings or installed browser versions.

| Configuration name | ClientHello template |
| --- | --- |
| `chrome` / `chrome155` | Chrome 155 |
| `firefox` / `firefox160` | Firefox 160 |
| `firefox156` | Firefox 156 |
| `chrome133` | Chrome 133 |
| `firefox148` | Firefox 148 |
| `chrome120` / `firefox120` | Chrome 120 / Firefox 120 |
| `safari` | Safari 26.3 |
| `safari16` | Safari 16.0 |
| `ios` | iOS 14 |
| `android` | Android 11 OkHttp |
| `edge` | Edge 85 |
| `360` / `qq` | 360 7.5 / QQ 11.1 |

`firefox156` and `firefox160` use the same ClientHello layout in this series. Xray-style aliases include `hellochrome_155`, `hellofirefox_160` and their `_auto` names. `random` chooses Chrome, Safari or Firefox once per Core process; `randomized` generates a template without a fixed browser version. REALITY can adapt key shares according to its ML-KEM policy. These names do not promise a constant JA3/JA4 value or identical behavior to a browser.

Sources: the [browser default patch](rain-core/patches/xray/0044-default-browser-fingerprints.patch), [Firefox templates](rain-core/patches/xray/0043-tls-firefox160.patch) and the [pinned uTLS profile map](https://github.com/MetaCubeX/utls/blob/v1.9.0-alpha.1/u_common.go).

## What it does for you

- **Choose the exit servers for important sites.** [Site lock](docs/en/site-lock/README.md) routes matching traffic through
  your selected servers inside the core, ahead of modes and rules. It does not control provider-side exit IP changes
  or guarantee a fixed country. System protection has [platform and configuration limits](docs/en/site-lock/README.md#limitations).
- **Won't load? You see why.** Service checks show whether Google, YouTube, ChatGPT, Netflix and other services open
  through the current route, and how fast, so you know whether the server or the site is at fault.
- **Know if your data will last.** Remaining traffic and expiry are in plain sight, and a forecast tells you
  whether the data will last the period. Profiles stack like cards in a wallet.
- **One button or every number.** The simple dashboard has the connect button, the current location and what is left on
  the subscription. The detailed one is built from widgets: traffic, exit IP and its quality, the data forecast, a speed
  test, diagnostics, connections and service checks.
- **Direct at home, proxied on the go.** The proxy pauses on networks you trust and resumes everywhere else.
- **No ads, no paywalls.** Free and open source, with no account or registration.

## For providers

Your logo, your announcements, your users — in touch, not in tickets. One `rainclash-config` header in the subscription
response points to a manifest, and the client shows your logo, colors, wallpaper and connect button, your announcements
and maintenance notices, support and renewal links, and settings the user approves. No SDK and no app of your own.
Build the manifest on the [website](https://rainclash.pages.dev) and read the
[provider integration guide](docs/en/providers/README.md).

## More

- mihomo (Clash Meta) core with rule routing, proxy groups, latency tests, system proxy and TUN mode.
- Clash, INCY and Happ links, plain proxy URIs and several config formats import directly.
- Favorite servers at the top of each group, and chains that reach a foreign exit through a domestic entry.
- Profiles from a link or a file, with a built-in editor, override scripts and custom rules, proxies and groups.
- [Auto routing](docs/en/auto-routing/README.md), still taking shape: smart groups that switch servers by a policy
  you set up, and scenarios that change the mode per network and send chosen sites to their own group.
- Live connections, requests, DNS queries and logs; known DNS leak paths are closed.
- Updates inside the app, verified by SHA-256; a provider can serve a signed mirror of the releases.
- Backup and restore through WebDAV or a local file.
- Material You with Apple-style interaction: dynamic color, light and dark themes, continuous corners, sheets that snap
  between heights, and layouts that adapt from phones to desktops.
- Android: Quick Settings tile, per-app proxy, the system kill switch, launcher icon variants and Android TV. Desktop: tray
  menu and global hotkeys.

## A quick tour

<p align="center">
  <img alt="A tour of RainClash on the desktop" src="snapshots/tour-desktop.gif" width="100%">
  <br><sub>Desktop: a plain subscription, then Ember Line and Halo with their providers' styling</sub>
</p>

<p align="center">
  <img alt="A tour of RainClash on a phone" src="snapshots/tour-mobile.gif" width="300">
  <br><sub>The same on a phone</sub>
</p>

The subscriptions, servers and addresses in the screenshots are made up.

<details>
<summary><b>More screenshots</b></summary>
<br>

<table>
  <tr>
    <td width="20%" align="center" valign="top"><picture><source media="(prefers-color-scheme: dark)" srcset="snapshots/screens/mobile-dashboard-dark.webp"><img alt="Simple dashboard on a phone" src="snapshots/screens/mobile-dashboard-light.webp"></picture><br><sub>One button</sub></td>
    <td width="20%" align="center" valign="top"><img alt="Widgets tab with provider announcements on a phone" src="snapshots/screens/mobile-widgets-dark.webp"><br><sub>Provider announcements</sub></td>
    <td width="20%" align="center" valign="top"><img alt="Dashboard customized by a provider on a phone" src="snapshots/screens/mobile-branded-dark.webp"><br><sub>The provider's look</sub></td>
    <td width="20%" align="center" valign="top"><picture><source media="(prefers-color-scheme: dark)" srcset="snapshots/screens/mobile-profiles-dark.webp"><img alt="Subscriptions with traffic and expiry on a phone" src="snapshots/screens/mobile-profiles-light.webp"></picture><br><sub>Wallet cards</sub></td>
    <td width="20%" align="center" valign="top"><picture><source media="(prefers-color-scheme: dark)" srcset="snapshots/screens/mobile-proxies-dark.webp"><img alt="Favorites, chains and servers with latency on a phone" src="snapshots/screens/mobile-proxies-light.webp"></picture><br><sub>Favorites and chains</sub></td>
  </tr>
</table>

<table>
  <tr>
    <td width="50%" align="center" valign="top"><img alt="Dashboard customized by a provider on the desktop" src="snapshots/screens/desktop-branded-dark.webp"><br><sub>Provider branding on the desktop</sub></td>
    <td width="50%" align="center" valign="top"><picture><source media="(prefers-color-scheme: dark)" srcset="snapshots/screens/desktop-profiles-dark.webp"><img alt="Subscriptions with traffic and expiry on the desktop" src="snapshots/screens/desktop-profiles-light.webp"></picture><br><sub>Every subscription in one place</sub></td>
  </tr>
</table>

</details>

## Download

Get the latest build from [GitHub Releases](https://github.com/Hoxiee/RainClash/releases) or the
[website](https://rainclash.pages.dev). Every release lists a `SHA256SUMS` file to check the download against.

| Platform | Packages | Notes |
| --- | --- | --- |
| Android 7 and later | APK for `arm64-v8a`, `armeabi-v7a` and `x86_64` | Most phones use `arm64-v8a`. |
| Windows 10 and later | Installer (`-setup.exe`) or portable `.zip`, for x64 and ARM64 | Pick ARM64 on Snapdragon and other ARM laptops. Builds are not code-signed, so SmartScreen or Smart App Control may warn or block: in SmartScreen choose More info → Run anyway. |
| macOS 12 and later | DMG for Apple Silicon (`arm64`) and Intel (`amd64`) | Not from the App Store. Move RainClash to `/Applications` before enabling TUN; the installer refuses App Translocation. DMGs can be Developer ID signed; without that certificate the build is self-signed or ad-hoc. The first TUN toggle, and any update that changes the bundled Helper or Core (or the app executable in an ad-hoc build), asks for an administrator password once to install or refresh the local launchd Helper, so TUN does not need notarization. A downloaded build is still blocked by Gatekeeper until Open Anyway. On macOS 15 and later the context-menu Open no longer bypasses Gatekeeper: try to open the app once, then go to System Settings → Privacy & Security → Open Anyway. |
| Linux | `.deb`, `.rpm` and Arch `.pkg.tar.xz` for x64 and ARM64; AppImage for x64 | See the tray note below. |

<p>
  <a href="https://github.com/Hoxiee/RainClash/releases"><img alt="Get it on GitHub" src="snapshots/get-it-on-github.svg" height="56"></a>
</p>

RainClash uses its own package name and data folder, so it installs next to FlClash without touching it.

**Linux tray icon.** The `.deb` package installs its own dependencies. With the AppImage or the `.rpm`, install the
AyatanaAppIndicator library so the tray icon can show:

```bash
sudo apt-get install libayatana-appindicator3-1   # Debian and Ubuntu
sudo dnf install libayatana-appindicator-gtk3     # Fedora
```

**Unattended desktop.** RainClash starts the core only after the disclaimer is accepted. Where nobody can click it, such
as a container, set `FLCLASH_ACCEPT_DISCLAIMER=1` in the app's environment to accept it on first launch.

## Usage

**Import a subscription from a link.** Opening a link in this form imports the subscription. The `clash://` and
`clashmeta://` schemes work the same way, and so do INCY and Happ import links and plain proxy URIs such as `vless://`
or `hysteria2://`. The [website](https://rainclash.pages.dev) builds such a link from a subscription URL.

```text
rainclash://install-config?url=<URL-encoded subscription link>
```

**Control the app with links.** `rainclash://connect`, `rainclash://disconnect` and `rainclash://toggle` switch the proxy;
Tools › URL scheme lists the rest, including links that share an auto routing profile.

**Automate on Android.** Tasker, MacroDroid and similar apps can start, stop or toggle the proxy by starting an
activity with one of these actions:

```text
com.rainclash.action.START
com.rainclash.action.STOP
com.rainclash.action.TOGGLE
```

From a computer, the same works over adb:

```bash
adb shell am start -a com.rainclash.action.TOGGLE
```

## Documentation

The [website](https://rainclash.pages.dev) publishes the documentation in English and Russian; its source lives in
[`docs/`](docs/en/README.md).

- [Auto routing](docs/en/auto-routing/README.md): the mental model, profiles, scenarios, conditions and a cookbook.
- [Site lock](docs/en/site-lock/README.md): pinning sites to chosen exit servers and what each platform can enforce.
- [Provider integration](docs/en/providers/README.md) and [response headers](docs/en/providers/headers.md): what a
  subscription provider can tell the app and how it brands the client.

## Build from source

You need [Flutter](https://docs.flutter.dev/get-started/install) 3.50 (release builds use 3.50.1),
[Go](https://go.dev/dl/) 1.27 and [Rust](https://rustup.rs/) installed through rustup. Each platform builds on its own
host, except Android, which builds anywhere.

```bash
git clone --recursive https://github.com/Hoxiee/RainClash.git
cd RainClash
dart setup.dart android   # or windows, macos, linux
```

The script resolves dependencies, generates code and compiles the Go core and the Rust libraries as part of the Flutter
build. Packages land in `dist/`.

| Platform | Also needed |
| --- | --- |
| Android | Android SDK with the NDK. Add `--arch arm64` to build a single ABI. |
| Windows | GCC (MinGW-w64) for the core and [Inno Setup](https://jrsoftware.org/isinfo.php) 6 for the installer. |
| macOS | Xcode and Node.js. The script installs `appdmg` through npm. TUN uses the bundled Helper; without a Developer ID and Team ID the app is self-signed or ad-hoc and installs the Helper with one administrator prompt. |
| Linux | Debian or Ubuntu. The script installs the build packages with apt and downloads `appimagetool`. |

Run `dart setup.dart --help` for the remaining options, such as `--targets` to build only some package formats.
The screenshots are rendered from mock data with `tool/snapshots/render.sh`.

## Support

Starring the repository is the easiest way to support the project. Releases and news go to the
[Telegram channel](https://t.me/RainClashApp), questions and setup help to the [Telegram chat](https://t.me/+YcBp-q29GIU5ODcy); bugs and
feature requests go to [GitHub Issues](https://github.com/Hoxiee/RainClash/issues).

## Acknowledgements

RainClash exists because of the work of these projects and their maintainers.

**Application**

- [FlClash](https://github.com/chen08209/FlClash) by [chen08209](https://github.com/chen08209), the application RainClash is based on.
- [FlClashX](https://github.com/pluralplay/FlClashX) by [pluralplay](https://github.com/pluralplay), the client RainClash started from.
- [mihomo](https://github.com/MetaCubeX/mihomo) by [MetaCubeX](https://github.com/MetaCubeX), the proxy core the application is built on. RainClash ships [rain-core](https://github.com/Hoxiee/rain-core), its official patched mihomo core.
- [Koala Clash](https://github.com/coolcoala/koala-clash) by [coolcoala](https://github.com/coolcoala), the client that introduced me to mihomo.

**Core**

- [ClashFest](https://github.com/Nemu-x/ClashFest) by [Nemu-x](https://github.com/Nemu-x): its patches were ported into the core as Xray compatibility and diagnostics, with the original patch numbers kept.
- [Prizrak-Core](https://github.com/legiz-ru/Prizrak-Core) by [legiz-ru](https://github.com/legiz-ru): finalmask, Firefox fingerprints, XDRIVE, REALITY and the Xray share-link converter came from it.
- [veles](https://github.com/Rerowros/veles), [Citrus](https://github.com/getmikan/Citrus), [SlothClash](https://github.com/Nemu-x/SlothClash) and [Xray-core](https://github.com/XTLS/Xray-core) as the sources of individual patches; see [CREDITS.md](https://github.com/Hoxiee/rain-core/blob/main/CREDITS.md) for the breakdown.

**Remnawave** is the best subscription panel, and we recommend it. RainClash is tightly integrated with it: it understands Remnawave's subscription headers, HWID with `x-hwid` and the subscription page, and ships a [ready-made response rule](docs/en/providers/rollout.md#remnawave). There is no Remnawave code in RainClash, the subscription body stays plain mihomo, and other panels work the same way.

RainClash reads other clients' headers as aliases instead of porting their code: the headers of Happ, INCY, v2RayTun and [Karing](https://github.com/KaringX/karing), and the subscription pages of [3x-ui](https://github.com/MHSanaei/3x-ui) and [Marzban](https://github.com/Gozargah/Marzban).

RainClash is maintained independently. References to other projects describe technical lineage, compatibility, and dependencies; they do not imply endorsement.

The full dependency list and corresponding licenses are included with the application and in the repository.

## License

RainClash is released under the [GPL-3.0 license](LICENSE).
