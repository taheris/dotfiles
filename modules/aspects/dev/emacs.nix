{ inputs, ... }:

# Depends on `my.secrets` being included alongside this aspect — the
# `sops.templates.authinfo` block reads `config.sops.placeholder.*`.
{
  my.emacs.homeManager =
    {
      config,
      lib,
      osConfig,
      pkgs,
      ...
    }:
    let
      inherit (lib) concatStringsSep mkIf mkMerge;
      inherit (lib.hm) dag;
      inherit (lib.meta) getExe;
      inherit (pkgs.stdenv.hostPlatform) isDarwin isLinux;

      package = emacsPackage.emacsWithPackages emacsPackages;
      emacsPackage = with pkgs; emacsPackagesFor emacs-pgtk;
      emacsPackages =
        epkgs: with epkgs; [
          jupyter
          pdf-tools
          vterm
        ];

      epdfinfoPackage = emacsPackage.pdf-tools;
      epdfinfo = pkgs.runCommand "epdfinfo" { } ''
        mkdir -p $out/bin
        cp ${epdfinfoPackage}/share/emacs/site-lisp/elpa/pdf-tools-${epdfinfoPackage.version}/epdfinfo \
          $out/bin/epdfinfo
      '';

      doom = "${config.xdg.configHome}/doom";
      emacs = "${config.xdg.configHome}/emacs";
      configHash = builtins.hashFile "sha256" ./_emacs/config.org;
      environmentHash = builtins.hashString "sha256" "${config.home.path}:${path}";

      # Activation has a minimal PATH, which Doom would otherwise persist for
      # GUI Emacs. Include user tools and the host's configured system paths.
      path = concatStringsSep ":" (
        [
          "${config.home.profileDirectory}/bin"
          "${config.programs.emacs.package}/bin"
          "${pkgs.git}/bin"
          "${emacs}/bin"
        ]
        ++ config.home.sessionPath
        ++ lib.optional isDarwin osConfig.environment.systemPath
        ++ [ "$PATH" ]
      );
    in
    {
      programs = {
        emacs = {
          enable = true;
          inherit package;
        };

        calibre = mkIf isLinux {
          enable = true;
        };
      };

      services.emacs = mkIf isLinux {
        enable = true;
        inherit package;
        client.enable = true;
      };

      programs.readline.variables = {
        editing-mode = "emacs";
      };

      dconf.settings = mkIf isLinux {
        "org/gnome/desktop/interface" = {
          gtk-key-theme = "Emacs";
        };
      };

      gtk = mkIf isLinux {
        gtk2.extraConfig = ''
          gtk-key-theme-name = "Emacs"
        '';

        gtk3.extraConfig = {
          gtk-key-theme-name = "Emacs";
        };
      };

      home = {
        activation.doomEmacs = dag.entryAfter [ "linkGeneration" "installPackages" ] ''
          PATH="${path}" \
          SSL_CERT_FILE=${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt \
          SSL_CERT_DIR=${pkgs.cacert}/etc/ssl/certs \
          run ${pkgs.bash}/bin/bash ${./_emacs/activate.sh} \
            ${lib.escapeShellArg emacs} ${lib.escapeShellArg doom} ${inputs.doom.rev} \
            ${getExe package} ${configHash} ${environmentHash}
        '';

        file = {
          doomSnippets = {
            text = "";
            target = "${doom}/snippets/.keep";
          };

          doomConfig = {
            source = ./_emacs/config.org;
            target = "${doom}/config.org";
          };

          ".config/emacs/.local/cache/tree-sitter".source =
            "${pkgs.emacsPackages.treesit-grammars.with-all-grammars}/lib";
        };

        packages =
          let
            basePackages = with pkgs; [
              (aspellWithDicts (dicts: [ dicts.en ]))
              codex-acp
              epdfinfo
              hunspell
              hunspellDicts.en-gb-large
              hunspellDicts.en-us-large
              ltex-ls-plus
              prettier
              sqlite
              tinymist
              tree-sitter-grammars.tree-sitter-typst
              (typst.withPackages (ps: [
                ps.fontawesome
                ps.moderner-cv
              ]))
              typstyle
              vscode-langservers-extracted
            ];

            langPackages = with pkgs; [
              d2
              marksman
              yaml-language-server
            ];
          in
          mkMerge [
            basePackages
            langPackages
          ];

        sessionPath = [ "${emacs}/bin" ];
        sessionVariables = {
          QT_QPA_PLATFORM_PLUGIN_PATH = "${pkgs.qt6.qtbase.outPath}/lib/qt-6/plugins";
        };
      };

      sops.templates.authinfo = {
        path = "${config.home.homeDirectory}/.authinfo";
        content = ''
          machine api.anthropic.com login apikey password ${config.sops.placeholder."llm/anthropic/api"}
          machine api.cerebras.ai login apikey password ${config.sops.placeholder."llm/cerebras"}
          machine generativelanguage.googleapis.com login apikey password ${
            config.sops.placeholder."llm/gemini"
          }
          machine api.mistral.ai login apikey password ${config.sops.placeholder."llm/mistral"}
          machine api.openai.com login apikey password ${config.sops.placeholder."llm/openai"}
          machine irc.libera.chat login proto1 password ${config.sops.placeholder.libera}
        '';
      };
    };
}
