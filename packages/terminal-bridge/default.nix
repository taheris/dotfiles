{
  lib,
  rustPlatform,
  stdenv,
  makeWrapper,
  tmux,
  procps,
  alacritty,
}:

rustPlatform.buildRustPackage {
  pname = "terminal-bridge";
  version = "0.1.0";
  src = lib.cleanSource ./.;
  cargoLock.lockFile = ./Cargo.lock;

  nativeBuildInputs = [ makeWrapper ];
  nativeCheckInputs = [ tmux ] ++ lib.optionals stdenv.hostPlatform.isLinux [ procps ];

  preConfigure = ''
    export HOME="$TMPDIR/home"
    export CARGO_HOME="$TMPDIR/cargo-home"
    mkdir -p "$HOME" "$CARGO_HOME"
  '';

  postInstall = ''
    wrapProgram "$out/bin/wm-session" --prefix PATH : "$out/bin"
    wrapProgram "$out/bin/terminal-bridge" \
      --prefix PATH : ${
        lib.makeBinPath (
          [ tmux ]
          ++ lib.optionals stdenv.hostPlatform.isLinux [
            procps
            alacritty
          ]
        )
      }
  '';

  meta = {
    description = "Alacritty/tmux integration and desktop session restore for niri and OmniWM";
    mainProgram = "terminal-bridge";
    platforms = lib.platforms.unix;
  };
}
