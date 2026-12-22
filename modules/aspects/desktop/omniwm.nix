{ lib, ... }:

{
  my.omniwm.homeManager =
    { config, pkgs, ... }:
    let
      writableConfig =
        name: source:
        let
          managed = "omniwm/${name}.nix.luau";
          live = "omniwm/${name}.luau";
          inConfigHome = path: lib.escapeShellArg "${config.xdg.configHome}/${path}";
        in
        lib.nameValuePair managed {
          inherit source;

          # Keep GUI edits on unchanged rebuilds and back them up before replacing them.
          onChange = ''
            run ${pkgs.coreutils}/bin/install --backup=numbered -m 0600 -- ${inConfigHome managed} ${inConfigHome live}
          '';
        };
    in
    {
      home.packages = [ pkgs.terminal-bridge ];

      launchd.agents.wm-session = {
        enable = true;
        config = {
          ProgramArguments = [
            "${pkgs.coreutils}/bin/timeout"
            "75s"
            (lib.getExe' pkgs.terminal-bridge "wm-session")
            "auto"
          ];
          EnvironmentVariables = {
            PATH = "${config.home.profileDirectory}/bin:/usr/bin:/bin";
            XDG_STATE_HOME = config.xdg.stateHome;
          };
          RunAtLoad = true;
          StartInterval = 60;
          StandardOutPath = "${config.home.homeDirectory}/Library/Logs/wm-session.log";
          StandardErrorPath = "${config.home.homeDirectory}/Library/Logs/wm-session.log";
        };
      };

      xdg.configFile = lib.listToAttrs [
        (writableConfig "settings" ./_omniwm/settings.luau)
        (writableConfig "shell/shell" ./_omniwm/shell.luau)
      ];
    };
}
