{
  pkgs,
  system ? pkgs.stdenv.hostPlatform.system,
}:

let
  release = import ./release.nix;
  bundleName = release.assetPrefix;
  packageArch =
    {
      x86_64-linux = "amd64";
      aarch64-linux = "arm64";
    }
    .${system} or (throw "rainclash: unsupported system ${system}");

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
  pname = "rainclash";
  inherit (release) version;
  passthru.bundleName = bundleName;

  src = pkgs.fetchurl {
    url = "https://github.com/Hoxiee/RainClash/releases/download/v${release.version}/${release.assetPrefix}-${release.version}-linux-${packageArch}.deb";
    hash = release.hashes.${system};
    name = "rainclash.deb";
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
    cp -a opt/${bundleName} "$out/opt/${bundleName}"
    ln -s ../opt/${bundleName}/${bundleName} "$out/bin/${bundleName}"
    install -Dm644 usr/share/applications/${bundleName}.desktop \
      "$out/share/applications/${bundleName}.desktop"
    cp -a usr/share/icons "$out/share/icons"
    runHook postInstall
  '';

  postFixup = ''
    autoPatchelf -- "$out"

    bundle="$out/opt/${bundleName}"
    manifest="$bundle/manifest.json"
    coreSha=$(sha256sum "$bundle/${bundleName}Core" | cut -d' ' -f1)
    helperSha=$(sha256sum "$bundle/${bundleName}HelperService" | cut -d' ' -f1)
    releasedCore=$(jq -r .coreSha256 "$manifest")
    if [ "$coreSha" != "$releasedCore" ]; then
      echo "error: ${bundleName}Core changed during patching ($coreSha != $releasedCore)" >&2
      exit 1
    fi
    jq --arg helperSha "$helperSha" '.helperSha256 = $helperSha' \
      "$manifest" > "$manifest.tmp"
    install -m 0444 "$manifest.tmp" "$manifest"
    rm "$manifest.tmp"
  '';

  meta = with pkgs.lib; {
    description = "RainClash proxy client";
    homepage = "https://github.com/Hoxiee/RainClash";
    license = licenses.gpl3Plus;
    mainProgram = bundleName;
    platforms = builtins.attrNames release.hashes;
  };
}
