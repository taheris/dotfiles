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
      xdg.configFile = lib.listToAttrs [
        (writableConfig "settings" ./_omniwm/settings.luau)
        (writableConfig "shell/shell" ./_omniwm/shell.luau)
      ];
    };
}
