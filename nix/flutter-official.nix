{ pkgs }:

pkgs.stdenv.mkDerivation rec {
  pname = "flutter";
  version = "3.50.1";

  src = pkgs.fetchurl {
    url = "https://storage.googleapis.com/flutter_infra_release/releases/stable/linux/flutter_linux_${version}-stable.tar.xz";
    hash = "sha256-StF/yEYvvO8roZ/0p4wKFrcUf94a3YV44mfqYs25Jng=";
  };

  nativeBuildInputs = with pkgs; [
    autoPatchelfHook
    gitMinimal
    which
  ];
  buildInputs = with pkgs; [
    atk
    cairo
    fontconfig
    freetype
    gdk-pixbuf
    glib
    glibc
    gtk3
    harfbuzz
    libepoxy
    libGL
    libx11
    libxkbcommon
    pango
    stdenv.cc.cc.lib
    wayland
    zlib
  ];

  dontStrip = true;
  dontPatchELF = true;

  installPhase = ''
        runHook preInstall
        mkdir -p $out
        cp -a . $out
        chmod -R u+w $out
        rm -- "$out/bin/flutter" "$out/bin/dart"
        ln --symbolic cache/dart-sdk/bin/dart "$out/bin/dart"
        cat > "$out/bin/flutter" <<EOF
    #!/bin/sh
    export FLUTTER_ROOT='$out'
    export FLUTTER_ALREADY_LOCKED=true
    export PUB_CACHE="\''${PUB_CACHE:-\$HOME/.pub-cache}"
    export PATH="${pkgs.which}/bin:${pkgs.gitMinimal}/bin:\$PATH"
    exec "$out/bin/cache/dart-sdk/bin/dart" \
      --disable-dart-dev \
      --packages="$out/packages/flutter_tools/.dart_tool/package_config.json" \
      "$out/bin/cache/flutter_tools.snapshot" "\$@"
    EOF
        chmod 0755 "$out/bin/flutter"
        patchShebangs $out/bin
        runHook postInstall
  '';

  meta = with pkgs.lib; {
    description = "Official Flutter SDK ${version} for Linux";
    homepage = "https://flutter.dev";
    license = licenses.bsd3;
    platforms = [ "x86_64-linux" ];
  };
}
