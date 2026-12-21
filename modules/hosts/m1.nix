{ my, ... }:

{
  den.hosts.m1 = import ./_apple-silicon.nix;
  den.aspects.m1.includes = [ my.apple-silicon ];
}
