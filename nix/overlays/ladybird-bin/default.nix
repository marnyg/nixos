# Ladybird browser, packaged from the upstream prebuilt releases (nixpkgs'
# `ladybird` lags far behind, and a from-source build is a multi-hour
# C++/Rust job). Versions, URLs and sha256s come from
# https://download.ladybird.org/releases.json -- to bump, change `version`
# and the three hashes (`nix hash convert --hash-algo sha256 --to sri <hex>`).
#
# macOS: the notarized .app is copied verbatim (any patching would break
# the signature). Linux: the upstream AppImage, run through appimageTools.
{ lib
, stdenv
, fetchurl
, _7zz
, appimageTools
, makeWrapper
}:

# NB: only the macOS half has been built and run. The Linux half evaluates,
# and its hashes and the paths it installs were checked against the x86_64
# AppImage, but it has not been built or started on a Linux machine yet.

let
  pname = "ladybird";
  version = "2026.52.0";

  sources = {
    aarch64-darwin = fetchurl {
      url = "https://download.ladybird.org/macos/${version}/ladybird-${version}-macOS-arm64.dmg";
      hash = "sha256-fiCtpGnoSqGjvHKfF0AwuffmRVbMX4x4Tddh1hy3cP8=";
    };
    x86_64-linux = fetchurl {
      url = "https://download.ladybird.org/linux/${version}/ladybird-${version}-Linux-x86_64.AppImage";
      hash = "sha256-wO2FNaj6xkMmrEF0HHvA+Ej8ycITaaWTb/5kNFKRLOg=";
    };
    aarch64-linux = fetchurl {
      url = "https://download.ladybird.org/linux/${version}/ladybird-${version}-Linux-aarch64.AppImage";
      hash = "sha256-lRd1liyRtOhFMdNjie/iBOyp6KD6Q+71M0Do9Hr0kFQ=";
    };
  };

  src = sources.${stdenv.hostPlatform.system}
    or (throw "ladybird: unsupported system ${stdenv.hostPlatform.system}");

  meta = {
    description = "Ladybird web browser (upstream prebuilt release)";
    homepage = "https://ladybird.org";
    license = lib.licenses.bsd2;
    platforms = lib.attrNames sources;
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
    mainProgram = "ladybird";
  };
in
if stdenv.hostPlatform.isDarwin then
  stdenv.mkDerivation
  {
    inherit pname version src meta;

    nativeBuildInputs = [ _7zz makeWrapper ];

    # -snld: the image carries an /Applications symlink that 7zz otherwise
    # refuses as "dangerous".
    unpackCmd = "7zz x -snld -bso0 -bsp0 $curSrc";
    sourceRoot = ".";

    dontConfigure = true;
    dontBuild = true;
    # Leave the bundle byte-identical: it is signed and notarized.
    dontFixup = true;

    installPhase = ''
      runHook preInstall

      # 7zz writes each extended attribute out as a sidecar file
      # (`Info.plist:com.apple.provenance`); those are not in the bundle's
      # seal, so `codesign --verify` fails until they are gone.
      find Ladybird.app -name '*:com.apple.*' -delete

      mkdir -p $out/Applications $out/bin
      cp -R Ladybird.app $out/Applications/
      makeWrapper $out/Applications/Ladybird.app/Contents/MacOS/ladybird $out/bin/ladybird

      runHook postInstall
    '';
  }
else
  let
    contents = appimageTools.extract { inherit pname version src; };
  in
  appimageTools.wrapType2 {
    inherit pname version src meta;

    # The desktop entry already says `Exec=ladybird %U` and
    # `Icon=org.ladybird.Ladybird`.
    extraInstallCommands = ''
      install -Dm444 -t $out/share/applications \
        ${contents}/usr/share/applications/org.ladybird.Ladybird.desktop
      mkdir -p $out/share
      cp -r ${contents}/usr/share/icons $out/share/
    '';
  }
