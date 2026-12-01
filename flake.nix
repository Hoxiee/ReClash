{
  description = "ReClash Linux development environment (not a packaged application)";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/7687e73ff4391c39d61e37f5628756e47bfb0cdf";

  outputs =
    { nixpkgs, ... }:
    let
      systems = [
        "x86_64-linux"
        "aarch64-linux"
      ];
      forAllSystems = nixpkgs.lib.genAttrs systems;
    in
    {
      devShells = forAllSystems (
        system:
        let
          pkgs = import nixpkgs { inherit system; };
          lib = pkgs.lib;
          # Keep the shell on the release SDK: 3.50.1, the same line as CI.
          flutter = pkgs.flutter.override {
            supportedTargetFlutterPlatforms = [
              "universal"
              "linux"
            ];
          };
          rustToolchain =
            (builtins.fromTOML (builtins.readFile ./plugins/rust_api/rust/rust-toolchain.toml))
            .toolchain.channel;
          linuxLibraries = with pkgs; [
            gtk3
            glib
            gdk-pixbuf
            cairo
            pango
            atk
            harfbuzz
            libepoxy
            libayatana-appindicator
            libsecret
            libx11
            libxcursor
            libxrandr
            libxinerama
            libxi
            libxkbcommon
            wayland
            libglvnd
            dbus
            openssl
            zlib
            stdenv.cc.cc.lib
          ];
          prepare = pkgs.writeShellApplication {
            name = "reclash-prepare";
            text = ''
              if [[ ! -f plugins/rust_api/rust/rust-toolchain.toml || ! -f tool/prepare.dart ]]; then
                echo 'Run reclash-prepare from the ReClash repository root.' >&2
                exit 1
              fi
              if [[ ! -f upstream/mihomo/go.mod ]]; then
                echo 'Initialize the Core first: git submodule update --init --recursive' >&2
                exit 1
              fi
              rustup toolchain install ${lib.escapeShellArg rustToolchain} --profile minimal
              rustup target add --toolchain ${lib.escapeShellArg rustToolchain} ${lib.escapeShellArg pkgs.stdenv.hostPlatform.rust.rustcTarget}
              dart tool/prepare.dart
            '';
          };
        in
        {
          default = pkgs.mkShell {
            packages = with pkgs; [
              flutter
              go_1_27
              rustup
              clang
              cmake
              ninja
              pkg-config
              git
              curl
              unzip
              which
              yq-go
              nixfmt
              actionlint
              prepare
            ];
            buildInputs = linuxLibraries;
            GOTOOLCHAIN = "local";
            FLUTTER_ROOT = "${flutter.sdk}";
            RUSTUP_TOOLCHAIN = rustToolchain;
            LD_LIBRARY_PATH = lib.makeLibraryPath linuxLibraries;
            shellHook = ''
              export RUSTUP_HOME="$PWD/.dart_tool/nix/rustup"
              export CARGO_HOME="$PWD/.dart_tool/nix/cargo"
              printf '%s\n' \
                'ReClash Linux dev shell. First initialize submodules, then run reclash-prepare.' \
                'SDKs and native hooks require network access on first use. See .agents/nix.md.'
            '';
          };
        }
      );
    };
}
