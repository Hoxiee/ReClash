{
  description = "RainClash Linux development environment and NixOS package";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/7687e73ff4391c39d61e37f5628756e47bfb0cdf";

  outputs =
    { self, nixpkgs, ... }:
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
          # The official Linux tarball exists for x86_64 only; aarch64 stays on
          # Nixpkgs until Flutter publishes that artifact.
          flutter =
            if system == "x86_64-linux" then
              import ./nix/flutter-official.nix { inherit pkgs; }
            else
              pkgs.flutter.override {
                supportedTargetFlutterPlatforms = [
                  "universal"
                  "linux"
                ];
              };
          flutterRoot = if system == "x86_64-linux" then flutter else flutter.sdk;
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
            name = "rainclash-prepare";
            text = ''
              if [[ ! -f plugins/rust_api/rust/rust-toolchain.toml || ! -f tool/prepare.dart ]]; then
                echo 'Run rainclash-prepare from the RainClash repository root.' >&2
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
            FLUTTER_ROOT = "${flutterRoot}";
            RUSTUP_TOOLCHAIN = rustToolchain;
            LD_LIBRARY_PATH = lib.makeLibraryPath linuxLibraries;
            shellHook = ''
              export RUSTUP_HOME="$PWD/.dart_tool/nix/rustup"
              export CARGO_HOME="$PWD/.dart_tool/nix/cargo"
              printf '%s\n' \
                'RainClash Linux dev shell. First initialize submodules, then run rainclash-prepare.' \
                'SDKs and native hooks require network access on first use. See .agents/nix.md.'
            '';
          };
        }
      );

      packages = forAllSystems (
        system:
        let
          pkgs = import nixpkgs { inherit system; };
        in
        {
          default = import ./nix/package.nix { inherit pkgs system; };
        }
      );

      nixosModules.default =
        {
          config,
          lib,
          pkgs,
          ...
        }:
        import ./nix/nixos-module.nix {
          inherit config lib pkgs;
          packageDefault = self.packages.${pkgs.stdenv.hostPlatform.system}.default;
        };
    };
}
