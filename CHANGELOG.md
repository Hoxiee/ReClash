# Changelog

<!-- Generated from release_notes/ by `dart run tool/changelog.dart changelog`. Edit the notes, not this file. -->

## v0.1.0

**Clean install required.** The update will not install over ReClash: Android rejects the RainClash package
(different application id and signature), and the desktop updater has no ReClash asset to install. Back up
ReClash, install RainClash manually, then restore.

### Breaking changes

- **New application identity**: RainClash uses `com.rainclash`, its own Windows AppId, macOS bundle and Helper, Linux
  package and application id, binaries, services and data directories. It installs beside ReClash instead of updating
  it in place.
- **Manual migration**: ReClash does not auto-update to RainClash. Back up ReClash first, install RainClash, then use
  Restore. After a successful restore, remove the old ReClash installation yourself.
- **Links and provider delivery**: The URL scheme is now `rainclash://`. Provider headers use the `rainclash-*`
  prefix, including `rainclash-config` and `rainclash-update`.
- **Storage and identity**: User-Agent, HWID input, TUN device, WebDAV root, backup names and update assets use the
  RainClash name. Existing ReClash settings are not read in place.
- **Repository**: Releases continue in the existing `Hoxiee/RainClash` repository; only the product identity changed.

### New

- RainClash naming across the app, platform packages, notifications, links, provider protocol, documentation and
  release assets.

### Known issues

- Without a Developer ID, macOS builds stay ad-hoc: Gatekeeper blocks a downloaded DMG until Open Anyway, and the
  Helper or TUN may ask for the administrator password after an update.
- Browsers with their own DNS-over-HTTPS can bypass the Linux site lock after an unexpected Core stop.
- On Windows, site-lock keyword and regex entries are enforced only while the Core runs.
