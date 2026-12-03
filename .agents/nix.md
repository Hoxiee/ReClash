# Nix Linux Development

`flake.nix` exposes `devShells.default`, `packages.default` and
`nixosModules.default` for `x86_64-linux` and `aarch64-linux`. The x86_64 shell's
Flutter SDK and the application package were built with Nix 2.20.6 against the
committed lock; both architectures evaluate. CI checks evaluation on both
architectures and runs the x86_64 shell.

## Dev Shell

Run from the repository root with Nix flakes enabled:

```bash
git submodule update --init --recursive
nix flake lock
nix develop
reclash-prepare
flutter analyze --no-fatal-infos
flutter build linux --release
```

For a host launch, use only safe mode:

```bash
flutter run -d linux --dart-define=SAFE_MODE=true
```

The shell does not download dependencies, initialize submodules, edit manifests,
or start the application on entry. `reclash-prepare` explicitly downloads the
pinned Rust toolchain for the native host and calls `dart tool/prepare.dart` to
resolve Pub dependencies and generate the ignored ARBs, localization Dart,
models, providers and database code. The Dart generators also run the normal
Go/Helper and Rust hooks; they may compile native artifacts and fetch Go modules
and Cargo crates. Leave both `build_assets` defines enabled. Run preparation
after switching branches or changing generator inputs; application-generated
Dart is not stored in Git.

## Toolchains And Host Integration

- `x86_64-linux` uses the official Flutter 3.50.1 Linux tarball, hash-pinned in
  `nix/flutter-official.nix`. The tarball's launchers write
  `bin/cache/engine.stamp` on every run and cannot live in the read-only store,
  so the derivation replaces `bin/flutter` with a wrapper around the bundled
  `flutter_tools.snapshot` and `bin/dart` with a link to the bundled Dart SDK.
  The wrapper sets `FLUTTER_ROOT`, `FLUTTER_ALREADY_LOCKED=true` and a
  `~/.pub-cache` default, and puts `which` and `git` on its path. `aarch64-linux`
  stays on the pinned Nixpkgs Flutter because Flutter publishes no official
  Linux tarball for that architecture. Both carry the 3.50.1 line that release
  CI uses. On aarch64 the Nixpkgs SDK previously failed
  `dart tool/prepare.dart` at `riverpod_generator` on a `dart:ui` type;
  that is not re-tested and is the main reason x86_64 moved to the
  official tarball.
- The Nixpkgs input is pinned to an exact revision and `flake.lock` is
  committed; CI resolves nothing. Do not hand-write a lock or a content hash:
  the Flutter tarball hash is the published stable checksum and the package
  hashes come from the release assets.
- Go comes from `go_1_27` (1.27.4 at the pinned revision), satisfying `core/go.mod`.
  `GOTOOLCHAIN=local` prevents Go from silently downloading a different compiler.
- Rust comes through Nixpkgs' Linux-patched `rustup`, not an unrelated Nixpkgs
  `rustc`. `RUSTUP_TOOLCHAIN` is read from the editor/IPC crate's exact
  `rust-toolchain.toml` pin (currently 1.99.0), also selecting it for the Helper.
  This preserves the native hook's `rustup run <channel>` contract. Rustup and
  Cargo caches live under the root's ignored `.dart_tool/nix/`; enter the shell
  from the root. `flutter clean` removes these caches. There is no global Rust
  override or installation, and first use requires access to Rust distribution
  servers. Other target toolchains are outside this Linux-only shell's scope.
- Clang, CMake, Ninja, pkg-config, GTK, AppIndicator, libsecret, X11 and runtime
  libraries support both the Flutter runner and the Rust editor/script/IPC/hotkey
  library.
- A graphical session and its D-Bus/keyring are host services, not supplied by the
  shell. Global hotkeys require X11/XWayland. Hardware graphics drivers remain a
  host concern; on non-NixOS, a host-compatible graphics wrapper such as nixGL
  may be necessary. Neither native graphics nor Wayland behavior is verified.
- Privileged TUN additionally requires the real host's systemd and polkit. Safe
  mode must remain the default for local launches next to an installed ReClash.

## Application Package

`packages.default` (`nix/package.nix`) wraps the release `.deb` from GitHub; it
does not build the application from source. It extracts the release, lets
`autoPatchelf` patch the app and the Helper for the Nix store, then rewrites
`manifest.json` with the patched Helper hash. That rewrite is load-bearing: the
Helper hashes both installed executables against its bundle manifest on startup
and refuses a bundle that does not match.

The Core must stay byte-identical to the release manifest, so the build asserts
it; the Helper embeds the Core hash at build time and refuses to spawn a Core
that differs. Never make the Core dynamic with patching. Bumping the release
needs only `version`, the two `.deb` URLs and their `sha256` SRI hashes.

Installing the package outside the module gives an unprivileged GUI only: the
Helper refuses to run outside
`/var/lib/reclash-helper-<uid>/bundles/<coreSha>-<helperSha>`, and a store path
never has that shape.

## NixOS Module

```nix
services.reclash = {
  enable = true;
  helperUsers.alice = {
    uid = 1000;
    gid = 1000;
  };
};
```

The module installs the package and one systemd unit per listed user, named
`reclash-helper-<uid>.service`. Activation, after user creation, resolves the
bundle id from the packaged manifest, copies the Helper, Core and manifest into a
root-owned `0555` directory, points `bundles/current` at it, and prunes stale
hash-addressed bundles. The unit executes through `current`, which the kernel
resolves to the real bundle path that the Helper validates. Each unit runs as the
owner with only `CAP_NET_ADMIN` and `CAP_NET_RAW`, under the same sandbox the
Helper installs for itself, with `STATE_DIRECTORY` in a user-owned `state`
directory. `restartTriggers` restarts the unit when the packaged manifest
changes.

The app's own Helper installer is deliberately not used: it writes
`/etc/systemd/system` and an `active.json` registration, which a declarative unit
would conflict with. With the module's service already running, the app's
readiness probe succeeds and it never calls the installer. Do not use the app's
uninstall action against a declarative Helper; remove the user from
`helperUsers` instead. The UID and GID must match the NixOS account because the
Helper checks its own real IDs and its socket and bundle paths.

## Packaging Boundary

The package is a fixed-output wrapper, not a reproducible source build. A source
build would still need fixed-output materialization for Pub (including the
`launch_at_startup` Git pin), Go's local mihomo submodule and generated patched
tree, both Cargo lockfiles, and sandbox-safe native hook downloads. Do not claim
the dev shell is an offline or reproducible application build. A bundle built in
the shell embeds the build host's Nix store in its RUNPATH and is not portable.

## Verification

Performed locally with Nix 2.20.6 (nix-portable) against the committed lock:

```bash
nix build .#packages.x86_64-linux.default
nix flake check --all-systems --no-build --no-update-lock-file
nix eval --raw .#devShells.x86_64-linux.default.drvPath
nix eval --raw .#devShells.aarch64-linux.default.drvPath
```

The built package's manifest carries the patched Helper hash and the released
Core hash. The official Flutter derivation was built and its `flutter --version`
and `dart --version` run from the read-only store. A `nixosSystem` using the
module, `services.reclash.enable = true` and one `helperUsers` entry evaluated to
a system derivation with its assertions; the generated
`reclash-helper-1000.service` passes `systemd-analyze verify` (with `ExecStart`
pointed at an existing binary, because activation creates the real path).

Not verified here: a full `nix develop` on a NixOS host, `dart tool/prepare.dart`,
`flutter build linux`, and both native architectures at runtime. On a Nix host,
run:

```bash
nix flake lock
nix flake check --all-systems --no-build --no-update-lock-file
nix develop --no-update-lock-file --command nixfmt --check flake.nix
nix develop --no-update-lock-file --command actionlint .github/workflows/nix.yaml
```

Nix ignores untracked files in a Git flake. Before using these commands on an
uncommitted implementation, stage the new Nix files or use `path:.` as the flake
reference. The latter copies the working directory, including ignored caches,
so a clean throwaway checkout is preferable. Never commit build outputs or SDK
caches.
