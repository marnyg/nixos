# Entra device SSO for Ladybird on macOS: a WebExtension plus the native
# messaging host it talks to.
#
# Microsoft only supports Platform SSO in Safari, Edge, Chrome (through its
# BrowserCore native host, which checks that its parent process is Chrome or
# Edge) and Firefox (built in). Ladybird has its own network stack, so the SSO
# extension never sees its requests. This does what Firefox does: ask the SSO
# extension for the sign-in headers of an Entra login URL
# (ASAuthorizationSingleSignOnProvider, operation `get_sso_cookies`) and attach
# them to the request.
#
# Status: does not sign in. Company Portal's SSO extension (seen with
# 5.2611.30) checks the code-signing Team ID of whoever asks for
# `get_sso_cookies` against a built-in list (Microsoft, Mozilla, Google, ...)
# and answers this ad-hoc signed host with "the teamId  is not allowed"
# (MSALErrorDomain -50000, internal -42008). The Ladybird half works: with a
# stand-in host the headers land on navigations, redirects and form posts.
# Kept for the day Microsoft lists Ladybird or IT can allow-list a
# Developer-ID-signed host; off in users/mar/home-mac.nix until then.
#
# Outputs:
#   bin/ladybird-entra-sso-host                         the native host
#   lib/mozilla/native-messaging-hosts/<name>.json      its manifest
#   share/ladybird-entra-sso/extension/                 the unpacked extension
#
# Wired up by modules.my.ladybird.entraSso (nix/modules/home/programs/ladybird.nix).
{ lib
, stdenv
, writeText
  # Sign-in hosts. Must match the URLs of the device's SSO extension profile
  # (`/Library/Managed Preferences/com.apple.extensiblesso.plist`).
, hosts ? [ "login.microsoftonline.com" "login.microsoft.com" "sts.windows.net" ]
}:

let
  version = "0.1.0";
  extensionId = "entra-sso@marnyg.xyz";
  nativeHostName = "xyz.marnyg.entra_sso";

  urlPatterns = map (host: "https://${host}/*") hosts;

  manifest = writeText "manifest.json" (builtins.toJSON {
    manifest_version = 2;
    name = "Entra device SSO";
    inherit version;
    description = "Signs in to Microsoft Entra with this Mac's device registration (Platform SSO).";
    browser_specific_settings.gecko.id = extensionId;
    permissions = [ "nativeMessaging" "webRequest" "webRequestBlocking" ] ++ urlPatterns;
    background.scripts = [ "config.js" "background.js" ];
  });

  config = writeText "config.js" ''
    "use strict";
    const ENTRA_SSO_NATIVE_HOST = ${builtins.toJSON nativeHostName};
    const ENTRA_SSO_URLS = ${builtins.toJSON urlPatterns};
  '';
in
stdenv.mkDerivation {
  pname = "ladybird-entra-sso";
  inherit version;

  src = ./.;

  dontConfigure = true;

  buildPhase = ''
    runHook preBuild

    $CC -fobjc-arc -O2 -Wall -Wextra -Werror \
      -DENTRA_SSO_HOSTS='"${lib.concatStringsSep "," hosts}"' \
      -framework Foundation -framework AppKit -framework AuthenticationServices \
      host/main.m -o ladybird-entra-sso-host

    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall

    install -Dm755 ladybird-entra-sso-host $out/bin/ladybird-entra-sso-host

    ext=$out/share/ladybird-entra-sso/extension
    install -Dm444 ${manifest} $ext/manifest.json
    install -Dm444 ${config} $ext/config.js
    install -Dm444 extension/background.js $ext/background.js

    mkdir -p $out/lib/mozilla/native-messaging-hosts
    cat > $out/lib/mozilla/native-messaging-hosts/${nativeHostName}.json <<EOF
    ${builtins.toJSON {
      name = nativeHostName;
      description = "Entra device SSO for Ladybird";
      path = "@out@/bin/ladybird-entra-sso-host";
      type = "stdio";
      allowed_extensions = [ extensionId ];
    }}
    EOF
    substituteInPlace $out/lib/mozilla/native-messaging-hosts/${nativeHostName}.json \
      --replace-fail '@out@' "$out"

    runHook postInstall
  '';

  passthru = {
    inherit extensionId nativeHostName hosts;
    extensionDir = "share/ladybird-entra-sso/extension";
    nativeManifest = "lib/mozilla/native-messaging-hosts/${nativeHostName}.json";
  };

  meta = {
    description = "Microsoft Entra device SSO (macOS Platform SSO) for the Ladybird browser";
    platforms = lib.platforms.darwin;
    mainProgram = "ladybird-entra-sso-host";
  };
}
