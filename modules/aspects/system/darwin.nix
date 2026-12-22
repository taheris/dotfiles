{ inputs, ... }:

{
  my.darwin =
    { host, ... }:
    {
      homeManager =
        { lib, pkgs, ... }:
        {
          home.packages = [ pkgs.cookie7 ] ++ lib.optional pkgs.stdenv.hostPlatform.isAarch64 pkgs.container;

          targets.darwin = {
            copyApps.enable = false;
            linkApps.enable = true;
          };
        };

      darwin =
        {
          config,
          lib,
          pkgs,
          ...
        }:
        let
          inherit (lib) mkBefore mkIf optional;
          inherit (host) builders;

          dockerCompat =
            pkgs.runCommand "${pkgs.podman.pname}-docker-compat-${pkgs.podman.version}"
              {
                inherit (pkgs.podman) meta;
                outputs = [
                  "out"
                  "man"
                ];
              }
              ''
                mkdir -p $out/bin
                ln -s ${pkgs.podman}/bin/podman $out/bin/docker

                mkdir -p $man/share/man/man1
                for f in ${pkgs.podman.man}/share/man/man1/*; do
                  basename=$(basename $f | sed s/podman/docker/g)
                  ln -s $f $man/share/man/man1/$basename
                done
              '';

          tailscaleEnv = pkgs.writeText "tailscaled-env.txt" ''
            TS_NO_LOGS_NO_SUPPORT=true
          '';

          nixBuilderProbe = pkgs.writeShellScript "nix-builder-probe" ''
            host="$1"
            port="$2"
            cache="''${TMPDIR:-/tmp}/nix-ssh-probe-$host"

            if [ -f "$cache" ]; then
              age=$(( $(date +%s) - $(stat -f %m "$cache" 2>/dev/null || echo 0) ))
              if [ "$age" -lt 300 ]; then
                echo "nix-builder-probe: $host is unreachable (cached)" >&2
                exit 1
              fi
              rm -f "$cache"
            fi

            if ! ${pkgs.coreutils}/bin/timeout 5 /usr/bin/nc -z "$host" "$port" 2>/dev/null; then
              touch "$cache"
              echo "nix-builder-probe: $host is unreachable" >&2
              exec cat /dev/null
            fi

            exec /usr/bin/nc "$host" "$port"
          '';
        in
        {
          environment = {
            etc = {
              "ssh/ssh_config.d/100-nix-builder.conf" = mkIf builders.nix.enable {
                text = ''
                  Host nix
                    ProxyCommand ${nixBuilderProbe} %h %p
                '';
              };

              "tailscale/tailscaled-env.txt".source = tailscaleEnv;
            };

            systemPackages = with pkgs; [
              coreutils
              curl
              dockerCompat
              wget
            ];

            systemPath = mkBefore [
              "/Library/TeX/texbin"
            ];

            variables = {
              LANG = "en_GB.UTF-8";
            };
          };

          homebrew = {
            enable = true;

            brews = [
              "podman"
              "podman-compose"
            ];

            casks = [
              "alacritty"
              "bazecor"
              "bettertouchtool"
              "calibre"
              "discord"
              "gpg-suite"
              "ibkr"
              "karabiner-elements"
              "keepassxc"
              "ledger-wallet"
              "librewolf"
              "little-snitch@6"
              "mactex"
              "mate-translate"
              "omniwm"
              "podman-desktop"
              "slack"
              "steam"
              "tailscale-app"
              "tidal"
              "trader-workstation"
              "ungoogled-chromium"
              "vlc"
              "wireshark-app"
              "zoom"
            ];

            masApps = {
              Bitwarden = 1352778147;
              Keynote = 361285480;
              Numbers = 361304891;
              Pages = 361309726;
            };

            onActivation = {
              autoUpdate = true;
              cleanup = "zap";
              extraFlags = [ "--verbose" ];
              upgrade = true;
            };

            taps = [
              {
                name = "barutsrb/tap";
                trusted = true;
              }
            ];
          };

          launchd = {
            user.agents.omniwm = {
              serviceConfig = {
                Label = "com.barutsrb.omniwm";
                ProgramArguments = [
                  "/usr/bin/open"
                  "-g"
                  "-a"
                  "OmniWM"
                ];
                RunAtLoad = true;
                KeepAlive = false;
              };
            };
          };

          nix = {
            enable = true;
            distributedBuilds = mkIf builders.nix.enable true;
            gc.automatic = true;
            optimise.automatic = true;

            linux-builder = mkIf builders.local.enable {
              enable = true;
              package = pkgs.darwin.linux-builder-vz;
              systems = [
                "aarch64-linux"
                "x86_64-linux"
              ];
              # M1/M2 support Rosetta translation but not nested KVM.
              supportedFeatures = [
                "benchmark"
                "big-parallel"
              ];
              config.virtualisation = {
                cores = 4;
                darwin-builder = {
                  memorySize = 8 * 1024;
                  diskSize = 64 * 1024;
                };
              };
            };

            buildMachines = optional builders.nix.enable {
              hostName = "nix";
              maxJobs = 8;
              sshUser = host.user;
              sshKey = "/etc/nix/nix_builder_key";
              systems = [
                "aarch64-linux"
                "x86_64-linux"
              ];
              supportedFeatures = [
                "benchmark"
                "big-parallel"
                "kvm"
                "nixos-test"
              ];
            };

            settings = {
              # Fetch substitutes on the host: the VZ guest can time out reaching
              # cache.nixos.org. Remove once direct guest downloads work reliably.
              builders-use-substitutes = mkIf builders.local.enable (lib.mkForce false);
              download-buffer-size = 500 * 1024 * 1024;
              experimental-features = "nix-command flakes";
              substituters = [
                "https://cache.nixos.org"
              ];
              trusted-public-keys = [
                "cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY="
              ];
              trusted-users = [
                "root"
                "@admin"
              ];
            };
          };

          nixpkgs.hostPlatform = host.system;

          programs.zsh = {
            enable = true;

            shellInit = ''
              eval "$(${config.homebrew.prefix}/bin/brew shellenv)"
            '';
          };

          security.pam.services.sudo_local = {
            reattach = true;
            touchIdAuth = true;
          };

          system = {
            configurationRevision = inputs.self.rev or inputs.self.dirtyRev or null;
            primaryUser = host.user;

            activationScripts.tailscaleEnv.text = ''
              install -d -o root -g wheel -m 0755 /private/var/root/Library/Containers/io.tailscale.ipn.macsys.network-extension/Data
              install -m 0644 ${tailscaleEnv} /private/var/root/Library/Containers/io.tailscale.ipn.macsys.network-extension/Data/tailscaled-env.txt
            '';

            defaults = {
              CustomUserPreferences."com.sweetpproductions.cookie.app" = {
                SUEnableAutomaticChecks = false;
                SUAutomaticallyUpdate = false;
              };

              NSGlobalDomain = {
                AppleICUForce24HourTime = true;
                AppleMeasurementUnits = "Centimeters";
                AppleMetricUnits = 1;
                ApplePressAndHoldEnabled = false;
                AppleScrollerPagingBehavior = true;
                AppleShowAllExtensions = true;
                AppleShowScrollBars = "WhenScrolling";
                AppleTemperatureUnit = "Celsius";
                InitialKeyRepeat = 15;
                KeyRepeat = 2;
                NSAutomaticCapitalizationEnabled = false;
                NSAutomaticDashSubstitutionEnabled = false;
                NSAutomaticInlinePredictionEnabled = false;
                NSAutomaticPeriodSubstitutionEnabled = false;
                NSAutomaticQuoteSubstitutionEnabled = false;
                NSAutomaticSpellingCorrectionEnabled = false;
                NSDocumentSaveNewDocumentsToCloud = false;
                NSNavPanelExpandedStateForSaveMode = true;
                NSNavPanelExpandedStateForSaveMode2 = true;
                NSTextShowsControlCharacters = true;
                "com.apple.mouse.tapBehavior" = 1;
                "com.apple.sound.beep.feedback" = 0;
                "com.apple.sound.beep.volume" = 0.0;
                "com.apple.trackpad.scaling" = 3.0;
              };

              WindowManager = {
                AutoHide = true;
                EnableStandardClickToShowDesktop = false;
              };

              controlcenter = {
                BatteryShowPercentage = true;
                Sound = true;
              };

              dock = {
                autohide = true;
                autohide-time-modifier = 0.5;
                expose-animation-duration = 0.0;
                mineffect = "scale";
                mru-spaces = false;
                show-recents = false;
                tilesize = 44;
                wvous-br-corner = 1;
              };

              finder = {
                AppleShowAllExtensions = true;
                FXPreferredViewStyle = "clmv";
                NewWindowTarget = "Home";
                _FXSortFoldersFirst = true;
              };

              loginwindow.GuestEnabled = false;
              magicmouse.MouseButtonMode = "TwoButton";

              menuExtraClock = {
                Show24Hour = true;
                ShowDayOfMonth = true;
                ShowDayOfWeek = true;
              };

              screencapture.include-date = false;
              screensaver.askForPasswordDelay = 5;

              trackpad = {
                ActuationStrength = 0;
                Clicking = true;
                FirstClickThreshold = 0;
                SecondClickThreshold = 0;
                TrackpadRightClick = true;
                TrackpadThreeFingerTapGesture = 0;
              };

              universalaccess.reduceMotion = true;
            };
          };
        };
    };
}
