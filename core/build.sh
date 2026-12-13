#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
#
# SPDX-License-Identifier: AGPL-3.0-or-later

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR"

detect_jobs() {
    if [ -n "${CMAKE_BUILD_PARALLEL_LEVEL:-}" ]; then
        echo "${CMAKE_BUILD_PARALLEL_LEVEL}"
    elif command -v nproc >/dev/null 2>&1; then
        nproc
    elif command -v sysctl >/dev/null 2>&1 && sysctl -n hw.ncpu >/dev/null 2>&1; then
        sysctl -n hw.ncpu
    elif command -v getconf >/dev/null 2>&1; then
        getconf _NPROCESSORS_ONLN
    else
        echo 4
    fi
}

usage() {
    cat <<'EOF'
Usage: ./build.sh [options] [extra CMake configure args...]

Options:
  -j, --jobs N    Number of parallel build jobs (default: auto-detected CPU cores)
  --clean         Remove build/ before configuring
  --no-tests      Configure with -DBUILD_TESTING=OFF
  --no-ccache     Disable ccache compiler launcher
  --no-pch        Configure with -DENABLE_PCH=OFF
  -h, --help      Show this help message
EOF
}

JOBS="$(detect_jobs)"
CLEAN=0
USE_CCACHE=1
CUSTOM_GENERATOR=""
EXTRA_CMAKE_ARGS=()

while [ "$#" -gt 0 ]; do
    case "$1" in
        -j|--jobs)
            if [ "$#" -lt 2 ]; then
                echo "Error: $1 requires a positive integer argument." >&2
                exit 1
            fi
            JOBS="$2"
            shift 2
            ;;
        -j[0-9]*)
            JOBS="${1#-j}"
            shift
            ;;
        -G)
            if [ "$#" -lt 2 ]; then
                echo "Error: -G requires a generator name." >&2
                exit 1
            fi
            CUSTOM_GENERATOR="$2"
            shift 2
            ;;
        -G*)
            CUSTOM_GENERATOR="${1#-G}"
            shift
            ;;
        --clean)
            CLEAN=1
            shift
            ;;
        --no-tests)
            EXTRA_CMAKE_ARGS+=("-DBUILD_TESTING=OFF")
            shift
            ;;
        --no-ccache)
            USE_CCACHE=0
            shift
            ;;
        --no-pch)
            EXTRA_CMAKE_ARGS+=("-DENABLE_PCH=OFF")
            shift
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            EXTRA_CMAKE_ARGS+=("$1")
            shift
            ;;
    esac
done

if ! [[ "$JOBS" =~ ^[1-9][0-9]*$ ]]; then
    echo "Error: invalid job count '$JOBS' (expected positive integer)." >&2
    exit 1
fi

CMAKE_ARGS=()

# Select fastest available CMake generator (Ninja preferred over Unix Makefiles)
if [ -n "$CUSTOM_GENERATOR" ]; then
    GENERATOR="$CUSTOM_GENERATOR"
elif command -v ninja >/dev/null 2>&1; then
    GENERATOR="Ninja"
else
    GENERATOR="Unix Makefiles"
fi
CMAKE_ARGS+=("-G" "$GENERATOR")

if [ "$CLEAN" -eq 1 ]; then
    echo "Cleaning build directory..."
    rm -rf build
elif [ -f build/CMakeCache.txt ]; then
    PREV_GENERATOR="$(sed -n 's/^CMAKE_GENERATOR:INTERNAL=//p' build/CMakeCache.txt | head -n 1)"
    if [ -n "$PREV_GENERATOR" ] && [ "$PREV_GENERATOR" != "$GENERATOR" ]; then
        echo "Detected CMake generator change ($PREV_GENERATOR -> $GENERATOR); recreating build/..."
        rm -rf build
    fi
fi

# Enable ccache if available (with PCH + cross-worktree cache sharing)
if [ "$USE_CCACHE" -eq 1 ] && command -v ccache >/dev/null 2>&1; then
    CMAKE_ARGS+=("-DCMAKE_CXX_COMPILER_LAUNCHER=ccache")
    export CCACHE_SLOPPINESS="${CCACHE_SLOPPINESS:-pch_defines,time_macros,include_file_ctime,include_file_mtime}"
    export CCACHE_BASEDIR="${CCACHE_BASEDIR:-$PWD}"
    export CCACHE_NOHASHDIR="${CCACHE_NOHASHDIR:-1}"
    echo "Using ccache compiler launcher..."
elif [ "$USE_CCACHE" -eq 0 ]; then
    CMAKE_ARGS+=("-DCMAKE_CXX_COMPILER_LAUNCHER=")
fi

# If ~/vcpkg exists, use it
if [ -f "$HOME/vcpkg/scripts/buildsystems/vcpkg.cmake" ]; then
    CMAKE_ARGS+=("-DCMAKE_TOOLCHAIN_FILE=$HOME/vcpkg/scripts/buildsystems/vcpkg.cmake")
    echo "Using vcpkg toolchain..."
else
    echo "vcpkg not found, assuming dependencies are provided by system (Nix/apt/brew)..."
fi

echo "Configuring with $GENERATOR (parallel jobs: $JOBS)..."
cmake -B build -S . "${CMAKE_ARGS[@]}" "${EXTRA_CMAKE_ARGS[@]}"
cmake --build build --parallel "$JOBS"

if [ -f compile_commands.json ] || [ -f build/compile_commands.json ]; then
    ln -sf build/compile_commands.json compile_commands.json
fi
