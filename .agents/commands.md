# Commands

## Building

Update submodules first. `upstream/mihomo/` is pristine upstream; the build uses the generated `core/mihomo/`
prepared from `rain-core/` by `dart tool/mihomo.dart apply` (or any `dart tool/prepare.dart` run).

```bash
git submodule update --init --recursive
dart tool/mihomo.dart apply
```

Full package build, including Go core, Flutter, and packaging, runs through `setup.dart`. Prepare a fresh checkout first;
`setup.dart` also refreshes generated sources before packaging:

```bash
dart tool/prepare.dart
dart setup.dart macos
dart setup.dart linux
dart setup.dart windows
dart setup.dart android
```

On Windows, `setup.dart` checks the staged native dependencies and the final ZIP. Release CI also installs, launches,
upgrades and uninstalls both architectures before publishing. To repeat that check in a disposable Windows account:

```powershell
./tool/check_windows_package.ps1 -ZipPath <archive.zip> -SetupPath <setup.exe> -Arch amd64 -AllowInstall
```

Omit `-AllowInstall` for payload/signature inspection alone; add `-RequireSigned` to require valid Authenticode signatures.
The installation check refuses an existing installation or user data and seeds its own settings with TUN, proxy and
autostart disabled. It exercises the shipped GUI and Core; UAC, TUN and clean-OS dependencies still need native acceptance.

### macOS Helper signing

A Developer ID certificate and Team ID keep the `SMAppService`/`SMJobBless` path. Set `RAINCLASH_MACOS_TEAM_ID` and
`RAINCLASH_MACOS_SIGNING_IDENTITY` for `setup.dart`, or the matching `FLUTTER_XCODE_*` settings for a direct Xcode build.

Without a Developer ID, create a Code Signing identity in Keychain Access (Certificate Assistant → Create a Certificate →
Self Signed Root → Code Signing), open the certificate's Trust settings and choose **Always Trust** for Code Signing, then
pass its name as `RAINCLASH_MACOS_SIGNING_IDENTITY`, leaving `RAINCLASH_MACOS_TEAM_ID` unset. The app is self-signed at build
time, and the first TUN enable installs the Helper as a root launchd daemon after one administrator prompt. Move RainClash
to `/Applications` first; the installer refuses App Translocation. The Helper pins the app certificate SHA-256 and the
Helper/Core SHA-256, so a rebuild that changes either bundled binary asks for the administrator password again to
refresh the launchd Helper; a rebuild with identical Helper and Core binaries reuses it.

With no signing identity at all, Xcode leaves the app ad-hoc. That build also installs the launchd Helper, but the Helper
pins the running app executable SHA-256 plus the Helper/Core SHA-256, so every app update needs one administrator prompt
to refresh the Helper.
Gatekeeper still blocks a downloaded unsigned or self-signed DMG until the user chooses Open Anyway; notarization needs
Developer ID. The self-signed and ad-hoc launchd Helper never shares an installation between macOS accounts: a second
account is refused until the first account removes it. Developer ID `SMAppService` mode remains system-wide.

The desktop Go core and the Rust helper build automatically: Flutter runs
`plugins/setup/hook/build.dart` on every `flutter build` and `flutter test`,
and the hook drives `CoreBuilder` from the `setup_hooks` package in
`plugins/setup/setup_hooks/`. Artifacts land in `libclash/`. Android's Core is
the AAR the `:core` Gradle module builds with `gomobile bind` before anything
compiles against it; that needs `go` on `PATH` and nothing else, since the
gomobile tools come from `core/go.mod` and the NDK from AGP. The hook reruns only when Go, Rust, or
`setup_hooks` inputs change; the fingerprint cache lives in
`.dart_tool/setup_build_cache/`. To force a rebuild, delete that directory:

```bash
rm -rf .dart_tool/setup_build_cache
```

Flutter hides the hook's output on success, so to see why the Core was or was
not rebuilt read `.dart_tool/setup_build_cache/hook.log`; each invocation starts
with a `===` line carrying its timestamp and target.

The hook runs for `flutter test` and for `dart run` of any root-package script
too, so a pure Dart test run needs the Go toolchain, and on Linux and Windows
also `cargo` and `rustc` — the Helper fingerprint shells out to both even on a
cache hit. The hook protocol carries no build mode and no caller, so the only
switch is the user-define in the root `pubspec.yaml`:

```yaml
hooks:
  user_defines:
    setup:
      build_assets: true   # false turns the Go core and Helper hook into a no-op
    rust_api:
      build_assets: true   # false does the same for the Rust library
```

CI flips `setup` to `false` with `yq` in its throwaway checkout before
`dart run tool/changelog.dart` and `dart run tool/test.dart`; no test loads the Go core. `rust_api`
stays on there because the editor tests in `test/plugins/code_forge/` and the socket
test in `test/core/desktop/ipc_native_test.dart` load the Rust library the hook
builds; the release-notes job, which runs no tests, flips both.
Never commit `false`: a build with it set stages whatever `libclash/` already
holds and bundles no Rust library, which is why `setup.dart` refuses to package
while it is set. Locally, `false` is worth setting for a Dart-only test loop,
but the hook cache keys on the user-define, so the first build afterwards runs
the hooks again. The editor and IPC socket tests still need the Rust library: keep `rust_api`
on, or point `FRB_DART_LOAD_EXTERNAL_LIBRARY_NATIVE_LIB_DIR` at a directory that
holds a `rust_api` library built from the same sources.

## Official Update Mirror

The GitHub release job uploads the same installers and signed release entries to R2. Configure these GitHub Actions
repository variables and secrets before building a tag with the mirror enabled.

- `UPDATE_MIRROR_URLS` contains comma-separated public HTTPS base URLs in catalog lookup order. Put the custom domain
  of the R2 bucket first. Local packaging reads the same environment variable before writing `env.json`.
- `UPDATE_R2_BUCKET` and `UPDATE_R2_ENDPOINT` select the bucket and its S3 API URL.
- `UPDATE_R2_ACCESS_KEY_ID` and `UPDATE_R2_SECRET_ACCESS_KEY` grant the release job read and write access to that bucket.
  `UPDATE_MANIFEST_KEY` is the existing release signing seed.

The public domain must serve `update-manifest.json` with validators and a short cache lifetime. In Cloudflare, set a
Cache Rule for the catalog that respects `Cache-Control`. Enable caching and byte ranges on `releases/*`, including
AppImage. An independent mirror can serve the same catalog and objects at `releases/<tag>/<sha256>/<filename>`.
Publish its catalog after copying the referenced installers. Keep the latest stable and prerelease assets when pruning
older versions. The manifest and installer objects are public and the S3 credentials are used only by CI.

## Flutter Development

Use the default Flutter SDK through the preparation entrypoint, or prepare once before direct Flutter commands:

```bash
dart tool/prepare.dart -- analyze --no-fatal-infos
dart tool/prepare.dart -- run --dart-define=SAFE_MODE=true
dart run tool/test.dart
```

Use `flutter test`, not `dart test`, because models pull in Flutter types.

A development build takes over the host exactly like a release: it creates the TUN device, sets the system proxy, on
macOS rewrites the system DNS, registers itself as the login item, and on Windows and Linux starts its Core through the
shared privileged Helper, which stops the Core an installed RainClash is running. Only the data directory is kept apart,
and only for some builds: a macOS and a Linux debug build are `com.rainclash.debug` (the GApplication ID, so a running
release is not activated in its place, and with it the data directory and lock) and an Android debug build
`com.rainclash.dev`, while profile and release builds, and every Windows build, share the directory and preferences of the
installed app. A Linux debug build still shares the privileged Helper, the TUN device and the loopback ports. Safe mode keeps all of the host changes off and never opens the Core's listeners or external
controller, so it does not compete with the installed app for the mixed, DNS, RESTful API and other loopback ports:

```bash
flutter run --dart-define-from-file=env.json --dart-define=SAFE_MODE=true
```

`.run/main_safe_mode.run.xml` is the same launch for IntelliJ, and `Flutter App (Safe Mode)` in `.zed/debug.json` (debugger) or `flutter run (Safe Mode)` in `.zed/tasks.json`
(plain run) for Zed. The build is bannered `SAFE MODE`, the tray shows the
`status_4` bug icon with a menu of only show and exit and no traffic title, and the settings keep their values, so
nothing has to be flipped back before a normal run. See the safe mode section of `architecture.md` for the owners that consult the flag.

To look at a screen without launching the app, render it headless inside `flutter_test` with the app theme and real
fonts, then open the PNG:

```bash
dart run tool/preview.dart <scenario.dart> [--size 412x915,1280x800] [--theme light,dark] [--locale en,ru]
```

A scenario defines `Widget preview()` and optionally `previewOverrides()`, `previewSetUp()`, and
`previewAct(WidgetTester)`; `tool/preview/examples/about_preview.dart` is a template, and `--help` lists the rest.
Images land in `.dart_tool/preview/out/`; a warm run takes about 4 s. Text painted without a theme or `fontFamily`
still renders as boxes, and `system.isDesktop` reflects the host. Do not run it alongside another `flutter test` in the
same checkout.

## Code Generation

Run from a fresh checkout and after changing localization, models, providers, or database schema:

```bash
dart tool/prepare.dart
```

This dependency-free entrypoint runs `flutter pub get`, ARB assembly, `intl_utils`, and `build_runner`, stopping at the
first failure. `--no-pub` skips dependency resolution, not generation. `build_runner` retains its incremental cache;
output existence alone never establishes freshness. `setup.dart`, `tool/test.dart` (except `--list`), `tool/preview.dart`,
Nix preparation, and application CI jobs use the same pipeline. `make prepare`, `make analyze`, `make test`, and
`make run` expose the local entrypoints; `make run` uses safe mode.

For a model/provider editing loop, the generator also supports watch mode:

```bash
dart run build_runner watch
```

Code generation covers:

- Riverpod providers through `riverpod_generator`.
- Models through `freezed` and `json_serializable`.
- Database tables through `drift_dev`.

The Dart-Rust bindings in `plugins/rust_api` are generated by `flutter_rust_bridge_codegen` from
`plugins/rust_api/flutter_rust_bridge.yaml`; rerun it from that directory after changing anything under
`rust/src/api/`:

```bash
cd plugins/rust_api && flutter_rust_bridge_codegen generate
```

Generated output paths, configured in `build.yaml`:

- `lib/models/generated/*.g.dart`, `*.freezed.dart`.
- `lib/providers/generated/*.g.dart`.
- `lib/database/generated/*.g.dart`.
- `lib/ui/generated/*.freezed.dart`.

Localization uses feature-owned ARB fragments. After editing a fragment, assemble the flat ARB inputs before regenerating
localization code:

```bash
dart run tool/assemble_l10n.dart
dart run intl_utils:generate
dart run tool/l10n_imports.dart
dart run tool/assemble_l10n.dart --check
```

`tool/l10n_imports.dart` points the generated facade at `material_ui`, because `intl_utils` still writes the deprecated
`package:flutter/material.dart` import.

`tool/l10n.dart` does the fragment edit and both steps in one call, and refuses a spec that misses a locale, mismatches
placeholders, or claims a key another fragment owns:

```bash
dart run tool/l10n.dart apply spec.json            # {"fragment", "set": {key: {locale: text, "@": metadata}}, "remove"}
dart run tool/l10n.dart apply spec.json --dry-run
dart run tool/l10n.dart get <key>...               # owner and value per locale
dart run tool/l10n.dart find '<text>'              # reuse an existing key before adding one
dart run tool/l10n.dart audit [--fragment <f>]     # locale gaps, placeholders, Han text; exit 1 on errors
```

Metadata (`@key`) lives in the English fragment only; `intl_utils` reads it from the main ARB alone.

`arb/intl_<locale>.arb`, `lib/l10n/`, and the application-generated Dart directories listed above are ignored outputs.
CI regenerates them from a clean checkout before analysis, tests and app builds, and rejects tracked app-generated files.
After checkout or a branch switch, run `dart tool/prepare.dart` before direct Flutter commands; IDE and ignored local
build scripts need the same preparation. Edit `arb_upstream/` only for vendor-base review, `arb/locales/` only for a new
downstream-only locale baseline, and `arb/fragments/<feature>/` for feature-owned messages. Keep `upstream_l10n/` and FRB
bindings tracked: they are vendor provenance and a separately generated cross-language contract, not these app outputs.

Application and tray icons are generated from `assets_source/images/icon/`; the
script requires `rsvg-convert` (librsvg) and ImageMagick 7 (`magick`) on `PATH`:

```bash
dart run tool/generate_status_icons.dart
```

`glyph.svg` produces the transparent `assets/images/icon.png` used by About,
the setup wizard, Linux packages and the website, and the background-free
Windows ICOs. It also
supplies the monochrome macOS tray icon and Android VectorDrawables for the
launcher, notifications and Quick Settings. `app.svg` and `app_fullbleed.svg`
provide backgrounds for Android legacy icons, circular masks, TV and Play Store.
Android rasters retain density-specific dimensions and lossless WebP; adaptive
icons have a separate monochrome layer for themed icons. `macos.png` supplies
the macOS AppIcon sizes.

`tv_banner.svg` produces the opaque 320x180 Android TV banner. Its dark diagonal
composition uses the shared glyph and outlined Noto Sans Bold lettering, with
no external images or installed fonts required at render time.

`status_1.svg`–`status_3.svg` represent stopped, running and TUN tray states;
`status_4.svg` retains the safe-mode icon. The generator writes PNGs with
`2.0x/`–`4.0x/` variants and multi-size Windows ICOs. macOS uses the black template
glyph and the safe-mode icon. Tray directories in `pubspec.yaml` remain
platform-scoped; add new states to `statusIconNames`.

## Testing

Tests use `package:test/test.dart` for pure Dart logic and `flutter_test` for provider and widget tests. `mocktail` is the mocking framework.

```bash
flutter test test/models/
flutter test test/core/
flutter test test/core/desktop/
flutter test test/providers/
flutter test test/common/
flutter test test/database/
flutter test test/widgets/
flutter test test/setup_test.dart
flutter test plugins/proxy/test/proxy_test.dart
```

For the whole suite, or a directory of more than a few files, use `tool/test.dart`, which is also what CI runs:

```bash
dart run tool/test.dart                                  # all of test/
dart run tool/test.dart test/widgets test/views          # some paths
dart run tool/test.dart -- --reporter expanded --coverage
```

Plain `flutter test` compiles each file into its own program and starts an engine for it, one file after another, and
that dominates a full run: 329 files took 128 s on a 12-core Mac with at most four running at once. `tool/test.dart`
imports the files into 32 generated entrypoints under `.dart_tool/test_bundles/` and runs those with one worker per
core: about 60 s for the same run, and 67 s instead of 180–213 s with `--coverage`. Files in one entrypoint share an
isolate, so a test can see state a file before it left behind; the script runs every file that failed there again on
its own, lets that run decide, and names the files that only failed together. See the Shared Test Isolate section of
`rules.md` before fixing one.

To run only what a change can break, let the script select the tests from the import graph:

```bash
dart run tool/test.dart --changed --summary-only         # working tree against HEAD, staged and untracked
dart run tool/test.dart --affected lib/views/about.dart  # explicit changed paths
dart run tool/test.dart --changed --list                 # print the selection with a reason per file, run nothing
```

A barrel's export counts only when the dependent names a declaration the change reaches, so a leaf file selects a
few dozen files while `lib/ui/shape.dart` or `lib/models/config.dart` still selects most of the suite. Any `lib/`
change adds `test/lint/`, ARB changes add the l10n tests, a `pubspec` change selects everything, and paths no rule
covers print as `unmapped:`; tests that read non-Dart fixtures are not traced. `--summary-only` prints only the counts
and each failed test's `file:line`, name, and first error lines, after the shared-isolate rerun has decided.

An agent reading `flutter test` output directly passes `-r failures-only`: passing tests then print nothing, while the
default reporter writes a line per test once output is not a terminal.

`plugins/setup/setup_hooks/` is a pure Dart package and is tested with `dart test` from its own directory, which is
also what CI runs; `tool/check_plugins.sh` does not descend into it. It must stay out of `flutter test`, because a test
run of `plugins/setup` would execute the build hook itself.

Native plugin code under `plugins/*/{linux,macos,windows}` is compiled by the CI `desktop` job, which runs
`flutter build <platform> --debug` on every branch push, and by the release matrix on a tag; `tool/check_plugins.sh`
only analyzes and tests the Dart side.

Root `flutter test` only discovers the root package's `test/` directory by default. Include bundled plugin Dart tests by passing paths explicitly, or run `flutter test` from that plugin package directory, or run `bash tool/check_plugins.sh` to analyze and test every plugin package the way CI does. Native plugin tests under platform folders are not run by `flutter test`.

For the current Core/service architecture, useful focused checks are:

```bash
flutter test test/core/desktop/
flutter test test/core/service_test.dart
flutter test test/core/protocol_contract_test.dart
flutter test test/manager/core_manager_test.dart
flutter test test/providers/action_test.dart test/providers/system_action_test.dart
flutter test test/widgets/core_status_button_test.dart
```

What those suites own:

- `test/core/desktop/`: replaceable IPC transport, RPC request correlation/failure, direct/Helper process leases, and
  latest-intent desktop lifecycle convergence. `ipc_native_test.dart` runs the transport over a real socket through
  the Rust `IpcServer`; the server's own behavior is covered by `cargo test` in `plugins/rust_api/rust`.
- `test/core/service_test.dart`: `CoreService` composition and terminal close behavior.
- `test/core/protocol_contract_test.dart`: shared Dart/Go method and event-envelope compatibility, including event batches.
- `test/providers/action_test.dart`: Core start/restart orchestration and overlapping restart requests.
- `test/providers/system_action_test.dart`: ordered, idempotent exit cleanup and watchdog behavior.
- `test/widgets/core_status_button_test.dart`: 600-millisecond connecting presentation hold, immediate failure display,
  long-running connecting state, and disconnected restart.

## Native Component Verification

The CI Go-wrapper checks can be reproduced without CGO, the Android files included:

```bash
cd core
CGO_ENABLED=0 go test .
CGO_ENABLED=0 go vet . ./cmd/...
GOOS=android GOARCH=arm64 CGO_ENABLED=0 go vet -tags=with_gvisor . ./mobile ./tun ./platform
```

The Windows Helper's loopback/session protocol tests are host-independent by default. Windows CI additionally enables its
service implementation:

```bash
cargo fmt --manifest-path services/helper/Cargo.toml -- --check
cargo test --manifest-path services/helper/Cargo.toml
cargo test --manifest-path services/helper/Cargo.toml --features windows-service
```

The last command requires Windows for meaningful service coverage. Native Android lifecycle edits should at minimum
compile the modules they touch, with the JDK 17 that CI installs. On macOS the Homebrew `openjdk@17` keg is not
registered with `java_home`, so export it by prefix:

```bash
cd android
export JAVA_HOME="$(brew --prefix openjdk@17)/libexec/openjdk.jdk/Contents/Home"   # elsewhere: any JDK 17
./gradlew :core:compileDebugKotlin -Ptarget-platform=android-arm64   # builds the gomobile AAR for one ABI
./gradlew :service:compileDebugKotlin
./gradlew :app:compileDebugKotlin
```

Always-on VPN entry, system VPN revoke, actual permission UI, and rapid device start/stop still require Android device or
emulator validation; Kotlin compilation cannot prove those system callbacks.

## Changelog And Release

CI validates the pubspec version against a release tag with `tool/check_release_version.dart` and rejects missing,
empty, or unexpected packages with `tool/check_release_assets.dart`. Linux pacman packages are queried and the x64
package is installed in an isolated Arch container; Windows packages retain the install/upgrade/launch checks on both
architectures. Every tag run produces `SHA256SUMS`, available as a separate Actions artifact. Stable tags publish a
GitHub release; prerelease tags publish a GitHub prerelease without changing the latest stable release.
Homebrew and F-Droid publishing require their configured secrets and remain stable-only; manual builds never publish.
Telegram announcements use the public Bot API with `TELEGRAM_BOT_TOKEN` only. The bot must be a channel administrator
with permission to post. `TELEGRAM_CHAT_ID` is an optional Actions variable (default `@RainClashApp`). No API ID, API hash,
local Bot API container, or Python dependencies are needed. Each announcement is a `sendPhoto` post: a 1280x720 release
card (`render card` writes the SVG, the pinned resvg CLI rasterizes it to `card.png`) with a caption of at most 1024
characters (`telegram.md` plus heading and links, highlights in an expandable quote), one button row (All files plus
Report a bug on prereleases or Download on stable), and runs only after GitHub release assets have been published.
Preview without sending: `TAG=v0.1.0-pre.1 python3 -I release_telegram.py --dry-run` (requires `telegram.md`,
`card.png`, and the complete release asset set plus SHA256SUMS in `dist/`). Offline tests run with
`python3 -I -m unittest discover -s test/tool -p changelog_telegram_test.py`.

Release text is authored, not derived from commits. Every tag ships `release_notes/<tag>.md`, which CI renders between
the `<!-- rainclash:changelog:begin/end -->` markers of the release body and which `CHANGELOG.md` is generated from, and
`release_summaries/<tag>.json`, which follows as the hidden `<!-- rainclash:update:json … -->` payload the update sheet
and the Telegram post read. The `release` skill holds the workflow and the writing rules.

```bash
tool/release.sh prepare pre                     # bump to the next -pre.N, skeletons, commit digest
tool/release.sh prepare stable [--version X.Y.Z]
dart run tool/changelog.dart digest [--tag vX]  # commits and earlier notes to write the notes from
dart run tool/changelog.dart changelog          # regenerate CHANGELOG.md from release_notes/
dart run tool/changelog.dart verify             # what CI checks on every push
dart run tool/changelog.dart render release --tag vX --out release.md
dart run tool/changelog.dart render telegram --tag vX --out telegram.md
dart run tool/changelog.dart render card --tag vX --out card.svg
tool/release.sh tag --dry-run                   # checks and the body the tag would ship
tool/release.sh tag --push                      # tag the prepare commit, push branch and tag
```

`prepare` commits nothing; the bump, both texts and `CHANGELOG.md` go into one `chore(release): prepare <tag>` commit,
and `tag` refuses unless HEAD carries both files for the pubspec version. Push the tag by name: release tags are
lightweight, and `--follow-tags` skips those silently, so the branch would land without firing the release workflow.
GitHub marks `-pre.N` tags as prereleases, not the latest stable release.

### Website

`../rainclash-site/` is the independent `Hoxiee/rainclash-site` repository; `site` is a relative symlink to it for local
navigation. Its Nuxt site is built and deployed by that repository, not by the application release jobs. Public behavior changes include the affected website documentation; read
[site-documentation.md](site-documentation.md) for canonical sources, snapshot synchronization and separate commit/push
boundaries. Read `../rainclash-site/AGENTS.md` before editing website code.

```bash
git clone https://github.com/Hoxiee/rainclash-site.git ../rainclash-site
npm --prefix ../rainclash-site ci
node tool/site_docs.mjs --sync
node tool/site_docs.mjs --check
npm --prefix ../rainclash-site run check
npm --prefix ../rainclash-site run test:e2e
```

Clone only when the sibling checkout is absent; keep an existing checkout on its working branch.
`tool/build_site.sh` delegates to the Nuxt build and produces `../rainclash-site/.output/public` without deleting a
caller-supplied output path. Preview the generated site with `npm --prefix ../rainclash-site run preview`; live development uses
`npm --prefix ../rainclash-site run dev`. Neither command deploys it. The documentation workflow checks out the website's default branch alongside the app.
Local changes in either repository need their own publication authority before CI can verify them together.

Fork Atlas is a separate, loopback-only maintenance tool, not public website content:

```bash
dart run tool/fork_atlas/server.dart
node --test tool/fork_atlas/test/model_test.mjs
flutter test tool/fork_atlas/test/server_test.dart
```

Its read boundaries and optional browser smoke check are documented in `tool/fork_atlas/README.md`.

## Verify

In the public repository every branch push runs the `dart` job; in the private
`origin` every check job runs only when started by hand (`workflow_dispatch`).
The `dart` job performs these root-package checks in order:

```bash
bash tool/hooks/test.sh
dart tool/prepare.dart
dart run tool/check_release_version.dart
dart tool/check_format.dart
flutter analyze --no-fatal-infos
dart run tool/changelog.dart verify
dart run tool/test.dart -- --reporter expanded --coverage
dart run tool/check_coverage.dart coverage/lcov.info 75
```

`tool/hooks/` holds the scripts the git hooks run, and `tool/hooks/test.sh` runs every `*_test.sh` beside them, so a
new hook script needs only its test file next to it, not a workflow step.

Run `flutter analyze --no-fatal-infos` before committing; CI runs the same command and fails on a warning or error.

Release builds run for `v*` tag pushes. Pull requests to `main` and `dev` run the checks.
A manual run checks the repository by default; enable `build_packages` to also build the complete package matrix
without publishing. Manual package artifacts are retained for seven days. Android packages without signing secrets
use the debug signing key and `com.rainclash.dev`; tag builds require release signing secrets.
Root analysis excludes `plugins/**`, and root tests do not discover nested
plugin packages, so parallel jobs validate the rest from their own package
directories: `plugins` (local Flutter packages and the setup build tool), `go`
(the Core wrapper, plus a vet of the Android files), `android` (JVM unit tests
for `:common`, `:service` and `:app`, with the Flutter compile tasks excluded
and the gomobile AAR built for one ABI), `rust` (both crates), and a
Windows runner for the helper's `windows-service` feature. On branch pushes a
`desktop` job also compiles a debug build per desktop platform; a tag skips it,
since its release matrix compiles the same native code. Automatic release builds run only in the public repository,
after the checks pass.
`upload` runs only on public release-tag pushes and waits for package validation as well.

`bash tool/check_plugins.sh` is that plugin gate, and CI runs the same script.
It discovers every `plugins/*/pubspec.yaml`, analyzes each package, and runs
`flutter test` wherever `test/*_test.dart` exists. Adding a plugin package needs
no workflow edit; enumerating packages by hand in the workflow is what
previously left `plugins/tray` unanalyzed and untested.

### CI Caches

A run restores only cache entries saved on its own branch or tag, or on the default branch (`main`), and the
repository holds 10 GB before evicting the least recently used entries. Every release is a new tag that no later run
reads from, so `BRANCH_CACHE` turns caching off in tag runs: one release used to write about 9 GB of such entries and
evict everything `dev` had saved. Release builds therefore start cold; branch runs, chiefly `dev`, keep the caches.

- setup-go keys its entry on the `cache-dependency-path` files alone and saves only on a miss, so jobs listing the
  same files share one entry holding the build cache of whichever finished first. `desktop` and `android` each add
  the file that drives their Core build to get an entry of their own.
- setup-gradle writes only on the default branch unless told otherwise, so `android` lets `dev` write as well. Its
  entries are keyed by job, which is one more reason the release build gains nothing from caching.

## Worktree Tooling

```bash
bash tool/worktrees.sh list       # every worktree with owner tool and dirty/clean state
bash tool/worktrees.sh prune      # remove clean worktrees; add --force to drop dirty ones too
```

## Feature Development Worktrees

Use one isolated worktree per active feature; keep parallel agents off the same branch/index:

```bash
git worktree add ../RainClash-tools -b feature/tools-workspace dev
bash tool/worktrees.sh list
```

Keep private work in one thematic commit. When it is ready, return to the integration checkout and fast-forward it. Publish
only after the user explicitly authorizes it, and remove the clean worktree/branch when appropriate:

```bash
git switch dev
git merge --ff-only feature/tools-workspace
git push origin dev
git worktree remove ../RainClash-tools
git branch -d feature/tools-workspace
```

For a pushed review branch with multiple commits, squash-merge it instead of rewriting shared history. Never use bare
`git push` on this checkout: `dev` can track `flclash/dev`.

## Fork Maintenance

- `dart tool/check_format.dart`: verify handwritten source formatting, excluding compiler-owned generated files.

- `dart run tool/fork.dart check`: validate contract/maintenance schema and show gaps; not readiness.
- `dart run tool/fork.dart --json report --changed`: owners, invariants, dependencies and check commands.
- `dart run tool/fork.dart --json review --source <local-raw-oid>`: read-only three-way product-review draft; `--after <recipe-id>` includes the recipe predecessor.
- `dart run tool/fork.dart sync prepare --id <id> --product-review <plan.json>`: replay the exact reviewed source with archived choices; no implicit fetch.
- `dart run tool/fork.dart --json review --id <id>`: candidate outcome-review draft, including additional changes introduced during replay.
- `dart run tool/fork.dart sync verify --id <id> --product-review <result.json> --reviewed <authorized-label>`: bind product outcomes and mapped checks to the committed candidate.
- `dart run tool/fork.dart --json status --id <id>`: read-only candidate blockers and evidence freshness.
- `dart run tool/fork.dart --json lineage --id <id>`: captured observation ancestry.
- `dart run tool/database_schema.dart inspect <db>` / `diff <before> <after>`: read-only SQLite shape inspection.
- `dart run tool/check_generated_contracts.dart`: check FRB generation hashes, versions and sibling outputs.
- `dart run tool/fork.dart context --paths <path>`: bounded intent packet; use `--changed` or `--staged` for existing edits.
- `dart run tool/fork.dart --json bootstrap --inspect --source <local-oid>`: read-only baseline audit.
- Vendor preparation/verification/acceptance and authority: [fork-maintenance.md](fork-maintenance.md).

## Nix Development Shell

See [nix.md](nix.md) for the separate Linux flake, toolchain pins, preparation command, and packaging limitations.
