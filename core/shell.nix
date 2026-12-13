{ pkgs ? import <nixpkgs> {} }:

pkgs.mkShell rec {
  nativeBuildInputs = with pkgs; [
    cmake
    gnumake
    ninja
    ccache
    pkg-config
  ] ++ pkgs.lib.optionals pkgs.stdenv.isLinux [
    mold
  ];

  buildInputs = with pkgs; [
    nlohmann_json
    fmt
    sqlitecpp
    sqlite
    stduuid
    tl-expected
    ffmpeg
    alsa-lib
    libpulseaudio
  ];

  shellHook = ''
    export LD_LIBRARY_PATH="${pkgs.lib.makeLibraryPath buildInputs}:$LD_LIBRARY_PATH"
    echo "❄️ Lyra Core development environment (NixOS) is ready!"
    echo "You can directly execute: ./build.sh"
  '';
}

