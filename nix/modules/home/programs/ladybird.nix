# Ladybird browser at the upstream release (on macOS the prebuilt bundle,
# overlays/ladybird-bin; on Linux built from source, overlays/ladybird), with
# WebExtensions loaded declaratively and, on a Platform-SSO-enrolled Mac,
# Microsoft Entra device SSO (see overlays/ladybird-entra-sso).
#
# Ladybird has no policy file or managed extension list, so extensions go in
# through `--load-extension <dir>` on every start. Three things it insists on
# (checked against 2026.52.0) shape this module:
#   - An extension ID is bound to the *resolved* directory it was first
#     loaded from; a different directory is refused until the browser is
#     started with `--forget-extension`, which also wipes the extension's
#     data. A store path changes with every rebuild, so a symlink to it is no
#     good.
#   - Files that are symlinks are not read ("The extension has no
#     manifest.json"), so `home.file ... recursive = true` is no good either.
#   - Changing the files in place is fine.
# Hence: activation copies each extension to a fixed directory under
# ~/.local/share/ladybird-extensions, and the launcher points there.
{ pkgs, config, lib, ... }:
with lib;
let
  cfg = config.modules.my.ladybird;
  inherit (pkgs.stdenv.hostPlatform) isDarwin;

  extensions = cfg.extensions // optionalAttrs cfg.entraSso.enable {
    entra-sso = "${cfg.entraSso.package}/${cfg.entraSso.package.extensionDir}";
  };

  extensionsDir = "${config.xdg.dataHome}/ladybird-extensions";

  flags = concatMap (name: [ "--load-extension" "${extensionsDir}/${name}" ]) (attrNames extensions);

  # Linux: same package, `ladybird` wrapped with the flags (the desktop entry
  # runs it by name).
  linuxPackage = pkgs.symlinkJoin {
    name = "ladybird-with-extensions-${cfg.package.version}";
    paths = [ cfg.package ];
    nativeBuildInputs = [ pkgs.makeWrapper ];
    postBuild = ''
      wrapProgram $out/bin/ladybird --add-flags ${escapeShellArg (escapeShellArgs flags)}
    '';
  };

  # macOS: the real bundle is signed and cannot carry arguments, so a small
  # launcher app opens it with them. The launcher exits at once; what runs
  # (Dock, Cmd-Tab, default browser) is the real Ladybird.app.
  realApp = "${cfg.package}/Applications/Ladybird.app";

  launcherScript = pkgs.writeScript "ladybird-launcher" ''
    #!/bin/sh
    exec /usr/bin/open -a ${escapeShellArg realApp} --args ${escapeShellArgs flags} "$@"
  '';

  launcherPlist = pkgs.writeText "Info.plist" (generators.toPlist { escape = true; } {
    CFBundleName = "Ladybird";
    CFBundleDisplayName = "Ladybird";
    CFBundleExecutable = "Ladybird";
    CFBundleIdentifier = "xyz.marnyg.ladybird-launcher";
    CFBundleIconFile = "app_icon";
    CFBundlePackageType = "APPL";
    CFBundleShortVersionString = cfg.package.version;
    CFBundleVersion = cfg.package.version;
    # No Dock icon of its own for the moment it runs.
    LSUIElement = true;
  });

  darwinPackage = pkgs.runCommand "ladybird-with-extensions-${cfg.package.version}"
    { nativeBuildInputs = [ pkgs.makeWrapper ]; }
    ''
      makeWrapper ${cfg.package}/bin/ladybird $out/bin/ladybird \
        --add-flags ${escapeShellArg (escapeShellArgs flags)}

      app=$out/Applications/Ladybird.app/Contents
      mkdir -p $app/MacOS $app/Resources
      install -m444 ${launcherPlist} $app/Info.plist
      install -m555 ${launcherScript} $app/MacOS/Ladybird
      install -m444 ${realApp}/Contents/Resources/app_icon.icns $app/Resources/app_icon.icns
    '';

  finalPackage =
    if flags == [ ] then cfg.package
    else if isDarwin then darwinPackage
    else linuxPackage;
in
{
  options.modules.my.ladybird = {
    enable = mkOption { type = types.bool; default = false; };

    package = mkOption {
      type = types.package;
      default = if isDarwin then pkgs.ladybird-bin else pkgs.ladybird;
      defaultText = literalExpression
        "if pkgs.stdenv.hostPlatform.isDarwin then pkgs.ladybird-bin else pkgs.ladybird";
      description = ''
        The Ladybird package. On macOS the prebuilt release, whose bundle is
        signed and notarized. On Linux the build from source, which also puts
        ladybird-driver on PATH; pkgs.ladybird-bin (the AppImage) works there
        too and compiles nothing, but exposes `ladybird` alone.
      '';
    };

    extensions = mkOption {
      type = types.attrsOf types.path;
      default = { };
      example = literalExpression ''{ my-extension = "''${pkgs.my-extension}/share/my-extension"; }'';
      description = ''
        Unpacked WebExtension directories (each holding a manifest.json) to
        load on every start, by a name of your choosing. Ladybird warns on
        stderr that they are unsigned, and loads them.
      '';
    };

    entraSso = {
      enable = mkOption {
        type = types.bool;
        default = false;
        description = ''
          Sign in to Microsoft Entra with this Mac's device registration.
          Needs the Mac to be enrolled in Platform SSO with Microsoft Company
          Portal (Intune); see overlays/ladybird-entra-sso.
        '';
      };

      package = mkOption {
        type = types.package;
        default = pkgs.ladybird-entra-sso;
        defaultText = literalExpression "pkgs.ladybird-entra-sso";
        description = "The extension and its native messaging host.";
      };
    };
  };

  config = mkIf cfg.enable (mkMerge [
    {
      assertions = [{
        assertion = cfg.entraSso.enable -> isDarwin;
        message = "modules.my.ladybird.entraSso uses macOS Platform SSO and is only available on Darwin.";
      }];

      home.packages = [ finalPackage ];

      # Real copies at a fixed path (see the header). The directory is this
      # module's alone, so it is rebuilt from scratch; that also drops
      # extensions that are no longer declared.
      home.activation.ladybirdExtensions = hm.dag.entryAfter [ "writeBoundary" ] ''
        run rm -rf ${escapeShellArg extensionsDir}
        ${concatStrings (mapAttrsToList (name: source: ''
          run mkdir -p ${escapeShellArg "${extensionsDir}/${name}"}
          run cp -RL ${escapeShellArg "${source}/."} ${escapeShellArg "${extensionsDir}/${name}/"}
          run chmod -R u+w ${escapeShellArg "${extensionsDir}/${name}"}
        '') extensions)}
      '';
    }

    (mkIf isDarwin {
      # The app lives in the read-only store: silence Sparkle's self-update.
      targets.darwin.defaults."org.ladybird.Ladybird".SUEnableAutomaticChecks = false;
    })

    (mkIf cfg.entraSso.enable {
      # Ladybird looks native messaging hosts up where Firefox does
      # (~/Library/Application Support/Mozilla/NativeMessagingHosts). The
      # manifest names the extension's ID in allowed_extensions, so Firefox
      # itself has no use for it.
      mozilla.firefoxNativeMessagingHosts = [ cfg.entraSso.package ];
    })
  ]);
}
