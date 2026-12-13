{ pkgs ? import <nixpkgs> {} }:

pkgs.mkShell rec {
  nativeBuildInputs = with pkgs; [
    cmake
    ninja
    pkg-config
    clang
  ];

  buildInputs = with pkgs; [
    # Flutter SDK and Web support
    flutter
    chromium

    # Linux Desktop Flutter dependencies
    gtk3
    zenity
    glib
    pcre2
    libx11
    libxrandr
    libxcursor
    libxinerama
    libxi
    libepoxy
    libglvnd

    # Lyra Core dependencies
    nlohmann_json
    fmt
    sqlitecpp
    sqlite
    stduuid
    tl-expected
    ffmpeg
  ];

  # Environment variables for Flutter tools
  CHROME_EXECUTABLE = "${pkgs.chromium}/bin/chromium";

  shellHook = ''
    if [ -d /run/opengl-driver/share/egl/egl_external_platform.d ]; then
      export __EGL_EXTERNAL_PLATFORM_CONFIG_DIRS="/run/opengl-driver/share/egl/egl_external_platform.d''${__EGL_EXTERNAL_PLATFORM_CONFIG_DIRS:+:$__EGL_EXTERNAL_PLATFORM_CONFIG_DIRS}"
    fi
    if [ -d /run/opengl-driver/share/glvnd/egl_vendor.d ]; then
      export __EGL_VENDOR_LIBRARY_DIRS="/run/opengl-driver/share/glvnd/egl_vendor.d''${__EGL_VENDOR_LIBRARY_DIRS:+:$__EGL_VENDOR_LIBRARY_DIRS}"
    fi
    export GDK_BACKEND="''${GDK_BACKEND:-x11}"
    export LD_LIBRARY_PATH="/run/opengl-driver/lib:/run/opengl-driver-32/lib:${pkgs.lib.makeLibraryPath buildInputs}:$LD_LIBRARY_PATH"
    export CHROME_EXECUTABLE="${pkgs.chromium}/bin/chromium"
    echo "Lyra UI Flutter development environment (NixOS) is ready!"
  '';
}
