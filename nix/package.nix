{
  pkgs,
  system ? pkgs.stdenv.hostPlatform.system,
}:

let
  release = import ./release.nix;
  packageArch =
    {
      x86_64-linux = "amd64";
      aarch64-linux = "arm64";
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
  inherit (release) version;

  src = pkgs.fetchurl {
    url = "https://github.com/Hoxiee/ReClash/releases/download/v${release.version}/ReClash-${release.version}-linux-${packageArch}.deb";
    hash = release.hashes.${system};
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
    platforms = builtins.attrNames release.hashes;
  };
}
