{ my, ... }:

{
  den.hosts.m2 = import ./_apple-silicon.nix;
  den.aspects.m2.includes = [ my.apple-silicon ];
}
