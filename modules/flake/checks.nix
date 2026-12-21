{
  config,
  inputs,
  lib,
  ...
}:

{
  perSystem =
    { pkgs, system, ... }:
    let
      # Force full system and activation derivations, not just individual options.
      configurations = {
        darwin = lib.mapAttrs (_: host: host.system.drvPath) config.flake.darwinConfigurations;
        nixos = lib.mapAttrs (
          _: host: host.config.system.build.toplevel.drvPath
        ) config.flake.nixosConfigurations;
        homes = lib.mapAttrs (_: home: home.activationPackage.drvPath) config.flake.homeConfigurations;
      };

      darwinHome = config.flake.darwinConfigurations.m1.config.home-manager.users.shaun;
      linuxHome = config.flake.homeConfigurations."shaun@nix".config;
      linuxSystem = config.flake.nixosConfigurations.nix.config;

      builderValid =
        host:
        let
          inherit (host.config) nix;
          builder = nix.linux-builder;
          vm = builder.package.nixosConfig.virtualisation;
        in
        builder.enable
        && nix.distributedBuilds
        && !nix.settings.builders-use-substitutes
        && vm.vz.rosetta.enable
        && vm.cores == 4
        && vm.memorySize == 8192
        && vm.diskSize == 65536
        && lib.any (
          machine:
          machine.hostName == "linux-builder"
          &&
            machine.systems == [
              "aarch64-linux"
              "x86_64-linux"
            ]
          && machine.maxJobs == 4
          && !(lib.elem "kvm" machine.supportedFeatures)
        ) nix.buildMachines;

      gcValid =
        lib.all (gc: gc.automatic && gc.dates == [ "weekly" ] && gc.options == "--delete-older-than 30d") [
          linuxSystem.nix.gc
          linuxHome.nix.gc
        ]
        && linuxSystem.systemd.timers.nix-gc.timerConfig.Persistent
        && linuxHome.systemd.user.timers.nix-gc.Timer.Persistent
        && lib.hasInfix "--delete-older-than 30d" linuxSystem.systemd.services.nix-gc.script;

      agent = darwinHome.launchd.agents.sccache;
      darwinSession = darwinHome.home.sessionVariables;
      linuxSession = linuxHome.home.sessionVariables;
      serverEnvironment = agent.config.EnvironmentVariables;

      darwinValid =
        agent.enable
        && agent.config.RunAtLoad
        && agent.config.KeepAlive
        && agent.config.ProgramArguments == [ darwinSession.RUSTC_WRAPPER ]
        &&
          serverEnvironment == {
            SCCACHE_START_SERVER = "1";
            SCCACHE_NO_DAEMON = "1";
            SCCACHE_IDLE_TIMEOUT = "0";
            SCCACHE_SERVER_PORT = darwinSession.SCCACHE_SERVER_PORT;
            SCCACHE_DIR = darwinSession.SCCACHE_DIR;
            SCCACHE_CACHE_SIZE = darwinSession.SCCACHE_CACHE_SIZE;
          }
        && darwinSession.SCCACHE_SERVER_PORT == "4226"
        && darwinSession.SCCACHE_DIR == "${darwinHome.home.homeDirectory}/.cache/sccache"
        && darwinSession.SCCACHE_CACHE_SIZE == "50G"
        && darwinSession.CARGO_INCREMENTAL == "0";

      linuxValid =
        !(linuxHome.launchd.agents ? sccache)
        && !(linuxSession ? SCCACHE_SERVER_PORT)
        && lib.hasSuffix "/bin/sccache" linuxSession.RUSTC_WRAPPER
        && linuxSession.SCCACHE_DIR == "${linuxHome.home.homeDirectory}/.cache/sccache"
        && linuxSession.SCCACHE_CACHE_SIZE == "50G"
        && linuxSession.CARGO_INCREMENTAL == "0";

      cargoWrapperLine = ''rustc-wrapper = "${darwinSession.RUSTC_WRAPPER}"'';
      cargoCompilerLine = ''rustc = "${lib.removeSuffix "/lib/rustlib/src/rust/library" darwinSession.RUST_SRC_PATH}/bin/rustc"'';
    in
    {
      # A report only: don't pull foreign systems into the native build closure.
      checks.host-configurations =
        assert lib.assertMsg (lib.all builderValid [
          config.flake.darwinConfigurations.m1
          config.flake.darwinConfigurations.m2
        ]) "invalid Apple Silicon Linux builder configuration";
        pkgs.writeText "host-configurations.json" (
          builtins.unsafeDiscardStringContext (builtins.toJSON configurations)
        );

      checks.lint =
        pkgs.runCommand "dotfiles-lint"
          {
            nativeBuildInputs = with pkgs; [
              nixfmt
              deadnix
              shellcheck
            ];
          }
          ''
            cd ${inputs.self}
            find . -name '*.nix' -exec nixfmt --check {} +
            deadnix --fail .
            find . -name '*.sh' -exec shellcheck {} +
            touch "$out"
          '';

      checks.doom-activation =
        pkgs.runCommand "doom-activation-test"
          {
            nativeBuildInputs = [ pkgs.gitMinimal ];
          }
          ''
            bash ${../aspects/dev/_emacs/test-activate.sh} ${../aspects/dev/_emacs/activate.sh}
            touch "$out"
          '';

      checks.doom-pin-update =
        pkgs.runCommand "doom-pin-update-test"
          {
            nativeBuildInputs = [ pkgs.gitMinimal ];
          }
          ''
            export HOME="$TMPDIR/home"
            source ${../aspects/cli/_zsh/doom-pin-update.sh}
            CONFIG_FILE="$TMPDIR/config.org"
            echo '(package! example :pin "abc123")' > "$CONFIG_FILE"

            git init -b main upstream
            git -C upstream -c user.name=test -c user.email=test@example.org commit --allow-empty -m initial
            rev=$(git -C upstream rev-parse HEAD)
            git init "$EMACS_DIR/example"
            git -C "$EMACS_DIR/example" remote add origin "$PWD/upstream"
            git -C "$EMACS_DIR/example" config remote.origin.followRemoteHEAD never

            main --dry-run
            grep -F abc123 "$CONFIG_FILE"
            DRY_RUN=false
            main
            grep -Fx "(package! example :pin \"$rev\")" "$CONFIG_FILE"
            main
            touch "$out"
          '';

      checks.nix-gc-configuration =
        assert lib.assertMsg gcValid "invalid Linux garbage collection policy";
        pkgs.runCommand "nix-gc-configuration-test" { } ''
          ${lib.optionalString (system == "x86_64-linux") ''
            grep -F -- '--delete-older-than 30d' ${lib.head linuxHome.systemd.user.services.nix-gc.Service.ExecStart}
          ''}
          touch "$out"
        '';

      checks.sccache-configuration =
        assert lib.assertMsg darwinValid "invalid Darwin sccache service configuration";
        assert lib.assertMsg linuxValid "sccache changed Linux behavior";
        pkgs.runCommand "sccache-configuration-test" { } ''
          ${lib.optionalString pkgs.stdenv.hostPlatform.isDarwin ''
            grep -F -- ${lib.escapeShellArg cargoCompilerLine} ${lib.escapeShellArg (toString darwinHome.home.file.cargo.source)}
            grep -F -- ${lib.escapeShellArg cargoWrapperLine} ${lib.escapeShellArg (toString darwinHome.home.file.cargo.source)}
          ''}
          touch "$out"
        '';
    };
}
