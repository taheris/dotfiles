{ ... }:

{
  flake-file.description = "taheris dotfiles";
  flake-file.auto-follow.enable = true;

  flake-file.inputs = {
    # Keep the lock on 26.11 until Home Manager moves to 27.05 and Loom's
    # prek-hook-status.patch supports prek 0.5.11 (or its successor).
    nixpkgs.url = "git+ssh://git@github.com/nixos/nixpkgs.git?ref=nixpkgs-unstable&shallow=1";
    nixpkgs-lib.follows = "nixpkgs";
    nixpkgs-stable.url = "git+ssh://git@github.com/nixos/nixpkgs.git?ref=nixos-25.11&shallow=1";

    darwin = {
      url = "git+ssh://git@github.com/LnL7/nix-darwin.git?ref=master&shallow=1";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    den.url = "git+ssh://git@github.com/denful/den.git?shallow=1";

    dms = {
      url = "git+ssh://git@github.com/AvengeMedia/DankMaterialShell.git?ref=stable&shallow=1";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    dms-plugin-registry = {
      url = "git+ssh://git@github.com/AvengeMedia/dms-plugin-registry.git?ref=master&shallow=1";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    flake-file.url = "git+ssh://git@github.com/vic/flake-file.git?shallow=1";

    flake-parts = {
      url = "git+ssh://git@github.com/hercules-ci/flake-parts.git?ref=main&shallow=1";
      inputs.nixpkgs-lib.follows = "nixpkgs";
    };

    hex = {
      url = "github:anomalyco/hex";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.home-manager.follows = "home-manager";
    };

    home-manager = {
      url = "git+ssh://git@github.com/nix-community/home-manager.git?ref=master&shallow=1";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    import-tree.url = "git+ssh://git@github.com/vic/import-tree.git?shallow=1";

    loom = {
      url = "git+ssh://git@github.com/taheris/loom.git?ref=main&shallow=1";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.flake-parts.follows = "flake-parts";
      inputs.wrix.follows = "wrix";
    };

    niri = {
      url = "git+ssh://git@github.com/sodiboo/niri-flake.git?ref=main&shallow=1";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    nix-flatpak.url = "git+ssh://git@github.com/gmodena/nix-flatpak.git?ref=main&shallow=1";

    sops-nix = {
      url = "git+ssh://git@github.com/Mic92/sops-nix.git?ref=master&shallow=1";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    stylix = {
      url = "git+ssh://git@github.com/nix-community/stylix.git?ref=master&shallow=1";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    secrets = {
      url = "git+ssh://git@github.com/taheris/secrets.git?ref=main&shallow=1";
      flake = false;
    };

    wrix = {
      url = "git+ssh://git@github.com/taheris/wrix.git?ref=main&shallow=1";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.flake-parts.follows = "flake-parts";
    };
  };
}
