# Run with `make test-builder` on a Mac after activating nix-darwin.
let
  inherit ((builtins.getFlake (toString ../.)).inputs.nixpkgs) legacyPackages;
  probe =
    arch:
    let
      system = "${arch}-linux";
    in
    legacyPackages.${system}.runCommand "builder-test-${system}-${toString builtins.currentTime}"
      { allowSubstitutes = false; }
      ''
        echo "Running $HOSTTYPE Linux shell for ${system}"
        test "$HOSTTYPE" = ${arch}
        touch "$out"
      '';
in
map probe [
  "aarch64"
  "x86_64"
]
