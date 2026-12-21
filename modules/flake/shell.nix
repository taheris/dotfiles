{ ... }:

{
  perSystem =
    { config, pkgs, ... }:
    {
      devShells.default = pkgs.mkShellNoCC {
        packages = with pkgs; [
          deadnix
          git
          gnumake
          jq
          nixfmt
          shellcheck
        ];
      };

      formatter = pkgs.nixfmt-tree;
      packages.default = pkgs.linkFarm "dotfiles-checks" config.checks;
    };
}
