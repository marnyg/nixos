# Needs agenix's home-manager module, which declares `age`. Each configuration
# imports it itself (nixos/core/users.nix, users/mar/home-mac.nix,
# flake-modules/home-manager.nix).
{ lib, config, ... }:
{
  options.modules.my.secrets.enable = lib.mkEnableOption ''
    encrypted secrets management via agenix.
    
    Sets up age-encrypted secrets for API keys (Claude, OpenRouter tokens)
    with proper file paths and identity configuration
  '';

  config = lib.mkIf config.modules.my.secrets.enable {
    age.secretsDir = "${config.home.homeDirectory}/.cache/agenix";
    age.identityPaths = [ "${config.home.homeDirectory}/.ssh/id_ed25519" ];

    age.secrets.claudeToken.file = ./claudeToken.age;
    age.secrets.openrouterToken.file = ./openrouterToken.age;
  };
}
