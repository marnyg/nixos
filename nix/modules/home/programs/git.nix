{ pkgs, lib, config, ... }:
with lib;
let
  git-bare-clone = pkgs.writeShellApplication {
    name = "git-bare-clone";
    runtimeInputs = with pkgs; [ git coreutils ];
    text = ''
      url_decode() {
        local input="$1" result=""
        while [[ "$input" =~ (%)([0-9A-Fa-f][0-9A-Fa-f]) ]]; do
          result+="''${input%%"%"*}"
          printf -v decoded '%b' "\\x''${BASH_REMATCH[2]}"
          result+="$decoded"
          input="''${input#*"''${BASH_REMATCH[0]}"}"
        done
        result+="$input"
        printf '%s' "$result"
      }

      derive_dirname() {
        local url="$1"
        url="''${url%/}"
        url="''${url%.git}"
        local basename
        basename="''${url##*/}"
        basename="$(url_decode "$basename")"
        basename="''${basename//[[:space:]\/\\:%+]/_}"
        while [[ "$basename" == *__* ]]; do basename="''${basename//__/_}"; done
        basename="''${basename#_}"
        basename="''${basename%_}"
        echo "$basename"
      }

      if [[ $# -lt 1 ]]; then
        echo "Usage: git-bare-clone <repo-url> [directory]" >&2
        exit 1
      fi

      REPO_URL="$1"
      TARGET_DIR="''${2:-$(derive_dirname "$REPO_URL")}"

      if [[ -z "$TARGET_DIR" ]]; then
        echo "Error: Could not derive directory name from URL" >&2
        exit 1
      fi

      if [[ -d "$TARGET_DIR" ]]; then
        echo "Error: Directory '$TARGET_DIR' already exists" >&2
        exit 1
      fi

      echo "Bare-cloning into $TARGET_DIR/.git ..."
      git clone --bare "$REPO_URL" "$TARGET_DIR/.git"

      cd "$TARGET_DIR"
      git config core.bare true
      git config remote.origin.fetch "+refs/heads/*:refs/remotes/origin/*"

      echo "Fetching remote branches..."
      git fetch origin

      echo "Done. Ready for: git worktree add ./<dir> <branch>"
    '';
  };
in
{
  options.modules.my.git = {
    enable = mkEnableOption ''
      personal Git configuration.
      
      Configures Git with personal settings, aliases, and integrations.
      Includes GitHub CLI (gh), GitUI, and personal user information.
      Sets up useful Git aliases and configuration for daily development work
    '';
  };

  config = mkIf config.modules.my.git.enable {
    home.packages = [ git-bare-clone pkgs.git-credential-manager ];

    # The global config (~/.config/git/config) is a read-only store symlink,
    # so `git config --global` writes fail. Git Credential Manager does one
    # after every Azure DevOps sign-in (credential.azrepos:org/<org>.username)
    # and crashes on the failure. Git sends --global writes to ~/.gitconfig
    # when that file exists and still reads both, so keep a writable one
    # around for tool-written state. Its values override the ones set here.
    # Runs first after the write boundary so a failing later step cannot
    # skip it.
    home.activation.writableGitconfig = lib.hm.dag.entryBetween [ "linkGeneration" ] [ "writeBoundary" ] ''
      [ -e "$HOME/.gitconfig" ] || run touch "$HOME/.gitconfig"
    '';

    # programs.git-credential-oauth.enable = true;
    programs.gh = {
      enable = true;
      gitCredentialHelper.enable = true;
    };
    programs.gh-dash.enable = true;
    programs.mergiraf.enable = true;
    programs.mergiraf.enableGitIntegration = true;

    # Difftastic configuration (moved from programs.git)
    programs.difftastic = {
      enable = true;
      git.enable = true; # Explicitly enable git integration
    };

    programs.git = {
      package =
        if pkgs.stdenv.hostPlatform.isDarwin
        then pkgs.gitFull.override { svnSupport = false; }
        else pkgs.gitFull;
      enable = true;
      signing.format = null;
      ignores = [
        # Beads keeps its state in a Dolt DB that travels in the git
        # remote's refs/dolt/data, not in the worktree. Nothing under
        # .beads/ needs to be tracked; `bd bootstrap` reconstructs
        # config, hooks and the local DB from the remote on a fresh
        # clone. Note this shadows beads' own .beads/.gitignore, since
        # git never descends into an ignored directory.
        ".beads/"
        "**/.envrc"
        "**/scratch"
        ".envrc.local"
        "${config.home.homeDirectory}/git/sendra/**/flake.*"
        "${config.home.homeDirectory}/git/wellstarter/**/flake.*"
      ];
      #lsf.enabled =true;
      settings = {
        # User configuration (previously userName and userEmail)
        user = {
          name = "marius";
          email = "marnyg@proton.me";
        };

        # Aliases (previously programs.git.aliases)
        alias = {
          co = "checkout";
          b = "branch";
          ps = "push";
          pl = "pull";
          c = "commit";
          cm = "commit -m";
          a = "add";
          ai = "add -i";
          s = "status";
          undo = "reset HEAD~";
          lg =
            "log --graph --abbrev-commit --decorate --format=format:'%C(bold blue)%h%C(reset) - %C(bold green)(%ar)%C(reset) %C(white)%s%C(reset) %C(dim white)- %an%C(reset)%C(bold yellow)%d%C(reset)' --all";
          lg2 =
            "log --graph --abbrev-commit --decorate --format=format:'%C(bold blue)%h%C(reset) - %C(bold cyan)%aD%C(reset) %C(bold green)(%ar)%C(reset)%C(bold yellow)%d%C(reset)%n''          %C(white)%s%C(reset) %C(dim white)- %an%C(reset)' --all";
        };

        # Extra configuration (previously programs.git.extraConfig)
        init = {
          defaultBranch = "main";
        };
        credential = {
          # Git Credential Manager is the fallback helper for any host not
          # claimed below (Azure DevOps, Bitbucket, GitLab, ...). Git runs
          # helpers in config order and the global one comes first, so the
          # per-host entries start with "" to reset the list and keep GCM
          # out of the way for hosts that already have a dedicated helper.
          helper = "${pkgs.git-credential-manager}/bin/git-credential-manager";
          credentialStore = "cache";
          guiPrompt = false; # GCM: prompt in the terminal, works over SSH
          cacheOptions = "--timeout 72000"; # cache store default is 900s
          # Azure DevOps puts the org in the URL path, so credentials must
          # be keyed on the path too or orgs collide. `gcm configure` sets
          # this itself; we bypass that so set it here.
          "https://dev.azure.com".useHttpPath = true;
          # Forgejo (git.gw.mesh.internal) is the source of truth for the
          # owner's repos, GitHub a push-mirror replica (talos-config
          # decision z15k). Its SSH is off, so pushes are HTTP with a
          # per-host access token of user `mar`, kept in the OS keyring.
          # One-time per machine, token from
          #   forgejo admin user generate-access-token --username mar \
          #     --token-name <host> --scopes write:repository,write:issue,read:user --raw
          #   printf 'protocol=http\nhost=git.gw.mesh.internal\nusername=mar\npassword=<token>\n\n' | git credential approve
          # Both helpers ship with gitFull (libexec on darwin, bin on linux).
          "http://git.gw.mesh.internal".helper = [
            ""
            (if pkgs.stdenv.hostPlatform.isDarwin then "osxkeychain" else "libsecret")
          ];
        } // listToAttrs (map
          # GitHub stays exclusively on `gh auth git-credential`; override the
          # entries programs.gh generates so they reset the helper list first.
          (host: nameValuePair host {
            helper = mkForce [ "" "${config.programs.gh.package}/bin/gh auth git-credential" ];
          })
          config.programs.gh.gitCredentialHelper.hosts);
        push.autoSetupRemote = true;
        core.editor = "nvim";
        # Empty (not unset) stops git falling back to $SSH_ASKPASS, which NixOS
        # points at x11-ssh-askpass; prompts then go to the terminal.
        core.askPass = "";
        pull.rebase = true;
        merge.conflictStyle = "diff3"; # Shows common ancestor for better conflict resolution
      };
    };
    programs.gitui = {
      enable = true;
      keyConfig = ''
         (
            move_left: Some(( code: Char('h'), modifiers: "")),
            move_right: Some(( code: Char('l'), modifiers: "")),
            move_up: Some(( code: Char('k'), modifiers: "")),
            move_down: Some(( code: Char('j'), modifiers: "")),

            stash_open: Some(( code: Char('l'), modifiers: "")),
            open_help: Some(( code: F(1), modifiers: "")),

            status_reset_item: Some(( code: Char('U'), modifiers: "SHIFT")),
        )
      '';
    };
  };
}
