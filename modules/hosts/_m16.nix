# Archived, not auto-imported: Nixpkgs 26.11 dropped Intel Mac support.
# Restore only with a compatible package set and Darwin inputs.
# https://nixos.org/manual/nixpkgs/unstable/release-notes#x86_64-darwin-26.11
{ my, ... }:

{
  den.hosts.m16 = {
    system = "x86_64-darwin";
    user = "shaun";
    fontSize = 16;
    users.shaun = { };
  };

  den.aspects.m16.includes = [
    my.bettertouchtool
    my.darwin
    my.font
    my.gpg
    my.karabiner
    my.leader-key
    my.obs-video-crop
    my.stylix
  ];
}
