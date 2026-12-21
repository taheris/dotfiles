{ ... }:

{
  my.agent.homeManager =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      inherit (pkgs.stdenv.hostPlatform) isDarwin;
    in
    {
      home.packages = [
        pkgs.pi-coding-agent
        (if isDarwin then pkgs.terminal-notifier else pkgs.libnotify)
      ];

      home.file.".agents/skills/socratic-tutor" = {
        source = ./_agent/skills/socratic-tutor;
        recursive = true;
      };

      programs.claude-code = {
        enable = true;
        configDir = "${config.home.homeDirectory}/.claude";

        settings = {
          model = "claude-opus-4-8";
          effortCalloutDismissed = true;
          enableAllProjectMcpServers = false;
          includeCoAuthoredBy = false;

          attribution = {
            commit = "";
            pr = "";
          };

          env = {
            ANTHROPIC_MODEL = "claude-opus-4-8";
            CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC = "1";
            DISABLE_AUTOUPDATER = "1";
            DISABLE_ERROR_REPORTING = "1";
            DISABLE_TELEMETRY = "1";
          };

          hooks = {
            Notification = [
              {
                matcher = "*";
                hooks = [
                  {
                    type = "command";
                    command =
                      if isDarwin then
                        "terminal-notifier -title 'Claude Code 🔔' -message 'Awaiting input...'"
                      else
                        "notify-send 'Claude Code 🔔' 'Awaiting input...'";
                  }
                ];
              }
            ];
          };

          permissions = {
            defaultMode = "acceptEdits";
            allow = [
              "Bash(cargo check:*)"
              "Bash(cargo build:*)"
              "Bash(cargo test:*)"
              "Bash(git diff:*)"
              "Bash(git log:*)"
              "Bash(git status:*)"
              "Bash(ls:*)"
              "Bash(make:*)"
              "Bash(yarn test)"

              "WebSearch"
            ];
            ask = [ ];
            deny = [
              "Bash(su:*)"
              "Bash(sudo:*)"
              "Bash(home-manager switch:*)"
              "Bash(nixos-rebuild switch:*)"

              "Read(~/.aws)"
              "Read(~/.authinfo)"
              "Read(~/.config/sops)"
              "Read(~/.config/sops-nix)"
              "Read(~/.gnupg)"
              "Read(~/.ssh)"

              "Read(~/**/.envrc)"
              "Read(~/**/.env)"
              "Read(~/**/.direnv)"
            ];
          };
        };
      };

      programs.codex = {
        enable = true;
        # Preserve trusted projects and other settings written interactively by Codex.
        mutableSettings = true;
        settings.tui.notifications = true;
      };

      # Mutable settings merge rather than prune. Remove this migration after
      # all hosts have switched away from the old generated callback.
      home.activation.removeLegacyCodexNotify = lib.hm.dag.entryAfter [ "codexMutableSettings" ] ''
        codexConfig="$HOME/.codex/config.toml"
        oldCallback='^notify = \["/nix/store/[a-z0-9]{32}-codex-notify"\]$'
        if [[ -f "$codexConfig" && ! -L "$codexConfig" ]] && grep -Eq "$oldCallback" "$codexConfig"; then
          run ${pkgs.gnused}/bin/sed -Ei "\|$oldCallback|d" "$codexConfig"
        fi
      '';
    };
}
