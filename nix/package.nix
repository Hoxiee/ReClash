{
  pkgs,
  system ? pkgs.stdenv.hostPlatform.system,
}:

let
  release =
    {
      x86_64-linux = {
        url = "https://github.com/Hoxiee/ReClash/releases/download/v0.1.0-pre.15/ReClash-0.1.0-pre.15-linux-amd64.deb";
        hash = "sha256-byRCLqnLW46MTYxebHlVBhG+t+theNLzVGSdHWE4jJo=";
      };
      aarch64-linux = {
        url = "https://github.com/Hoxiee/ReClash/releases/download/v0.1.0-pre.15/ReClash-0.1.0-pre.15-linux-arm64.deb";
        hash = "sha256-Var5uDGEYxZhYu/CaWFoEy2WigVru1b5LARDGz9qGuU=";
      };
    }
    .${system} or (throw "reclash: unsupported system ${system}");

  runtimeLibraries = with pkgs; [
    atk
    cairo
    dbus
    fontconfig
    freetype
    gdk-pixbuf
    glib
    gtk3
    harfbuzz
    libayatana-appindicator
    libepoxy
    libGL
    libsecret
    libx11
    libxcursor
    libxinerama
    libxi
    libxkbcommon
    libxrandr
    openssl
    pango
    stdenv.cc.cc.lib
    wayland
    zlib
  ];
in
pkgs.stdenv.mkDerivation {
  pname = "reclash";
  version = "0.1.0-pre.15";

  src = pkgs.fetchurl {
    inherit (release) url hash;
    name = "reclash.deb";
  };

  nativeBuildInputs = with pkgs; [
    autoPatchelfHook
    dpkg
    jq
  ];
  buildInputs = runtimeLibraries;
  autoPatchelfIgnoreMissingDeps = [ "libjvm.so" ];

  dontUnpack = true;
  # The Helper hashes its installed Core and Helper against the bundle manifest
  # on startup, so patching must precede a manifest rewrite, not follow it.
  dontAutoPatchelf = true;

  installPhase = ''
    runHook preInstall
    mkdir source
    dpkg-deb -x "$src" source
    cd source
    mkdir -p "$out/opt" "$out/bin" "$out/share"
    cp -a opt/ReClash "$out/opt/ReClash"
    ln -s ../opt/ReClash/ReClash "$out/bin/ReClash"
    install -Dm644 usr/share/applications/ReClash.desktop \
      "$out/share/applications/ReClash.desktop"
    cp -a usr/share/icons "$out/share/icons"
    runHook postInstall
  '';

  postFixup = ''
    autoPatchelf -- "$out"

    bundle="$out/opt/ReClash"
    manifest="$bundle/manifest.json"
    coreSha=$(sha256sum "$bundle/ReClashCore" | cut -d' ' -f1)
    helperSha=$(sha256sum "$bundle/ReClashHelperService" | cut -d' ' -f1)
    releasedCore=$(jq -r .coreSha256 "$manifest")
    if [ "$coreSha" != "$releasedCore" ]; then
      echo "error: ReClashCore changed during patching ($coreSha != $releasedCore)" >&2
      exit 1
    fi
    jq --arg helperSha "$helperSha" '.helperSha256 = $helperSha' \
      "$manifest" > "$manifest.tmp"
    install -m 0444 "$manifest.tmp" "$manifest"
    rm "$manifest.tmp"
  '';

  meta = with pkgs.lib; {
    description = "ReClash proxy client";
    homepage = "https://github.com/Hoxiee/ReClash";
    license = licenses.gpl3Plus;
    mainProgram = "ReClash";
    platforms = [
      "x86_64-linux"
      "aarch64-linux"
    ];
  };
}
