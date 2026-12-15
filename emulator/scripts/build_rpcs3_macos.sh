#!/usr/bin/env bash
# Build the GT6-optimised RPCS3 for macOS on Apple Silicon.
#   upstream RPCS3 @ RPCS3_COMMIT + gt6-patches/*.diff (+ MACOS_PICKS, see below)
# Output: emulator/out/GT6 for Mac.app (launcher with RPCS3-GT6.app inside) and GT6-for-Mac.zip
#
# Needs only the Xcode Command Line Tools (xcode-select --install) and git.
# No Homebrew, MacPorts or admin rights: the toolchain (LLVM, Qt, CMake, Ninja,
# MoltenVK) is downloaded from each project's own releases into emulator/tools-macos
# (pinned SHA-256s below), and the Vulkan loader and zstd are built from source there.
# See docs/macOS.md.
#
# Environment: JOBS (parallel jobs), RPCS3_COMMIT, MACOS_PICKS, MAC_VERSION,
#              SKIP_PATCH=1 (rebuild without resetting and re-patching the RPCS3 tree)
set -euo pipefail

[ "$(uname -s)" = Darwin ] && [ "$(uname -m)" = arm64 ] || { echo "Apple Silicon Mac only"; exit 1; }

B="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$B/rpcs3-src"
OBJ="$B/rpcs3-obj-macos"
OUT="$B/out"
T="$B/tools-macos"
RPCS3_COMMIT="${RPCS3_COMMIT:-0ca5eb0ef}"
JOBS="${JOBS:-$(sysctl -n hw.ncpu)}"

LLVM_VER=22.1.8            # RPCS3's macOS CI uses LLVM 22 (LLVM_COMPILER_VER)
QT_VER=6.12.1              # RPCS3's macOS CI Qt
CMAKE_VER=4.5.1
NINJA_VER=1.13.2
MVK_VER=1.4.2              # RPCS3's .ci/deploy-mac.sh
VK_TAG=vulkan-sdk-1.4.357.0
MAC_VERSION="${MAC_VERSION:-0.1.1}"    # GT6 for Mac version; releases are tagged mac-v<this>

# Upstream fixes after RPCS3_COMMIT that matter for GT6 on macOS (they are in the
# official 0.0.44-20684 Mac build): z16 depth format check (shadows), fragment
# program data slot after flow control, patch engine alloc protection, SPU function
# overlap. Drop this list once RPCS3_COMMIT is bumped past them.
MACOS_PICKS="${MACOS_PICKS:-26c0f450b a997a0fc3 67d376314 3707d20f2}"

SDK="$(xcrun --sdk macosx --show-sdk-path)"
mkdir -p "$T/dl" "$OUT"

fetch() { # url sha256 -> prints $T/dl/<name>; downloads it once and checks its SHA-256
  local f="$T/dl/${1##*/}"
  if [ ! -s "$f" ]; then
    curl -fL --retry 3 -o "$f.part" "$1" >&2
    mv "$f.part" "$f"
  fi
  if [ "$(shasum -a 256 "$f" | cut -d' ' -f1)" != "$2" ]; then
    echo "!! checksum mismatch for $f (deleted, run again)" >&2; rm -f "$f"; exit 1
  fi
  echo "$f"
}

# ---------------------------------------------------------------- toolchain
L="$T/LLVM-$LLVM_VER-macOS-ARM64"
[ -x "$L/bin/clang++" ] || tar -xJf "$(fetch https://github.com/llvm/llvm-project/releases/download/llvmorg-$LLVM_VER/LLVM-$LLVM_VER-macOS-ARM64.tar.xz f260f4f7c0d430828a81ae8a3826a1d63fc0963ec2459489308cc23b1f7eab4f)" -C "$T"
CM="$T/cmake-$CMAKE_VER-macos-universal/CMake.app/Contents/bin"
[ -x "$CM/cmake" ] || tar -xzf "$(fetch https://github.com/Kitware/CMake/releases/download/v$CMAKE_VER/cmake-$CMAKE_VER-macos-universal.tar.gz e1fb288543e4eb2a410e385ecebc64323bda51f0205782f2b094ccd5d572ca2d)" -C "$T"
[ -x "$T/bin/ninja" ] || { mkdir -p "$T/bin"; unzip -oq "$(fetch https://github.com/ninja-build/ninja/releases/download/v$NINJA_VER/ninja-mac.zip c99048673aa765960a99cf10c6ddb9f1fad506099ff0a0e137ad8960a88f321b)" -d "$T/bin"; }
[ -d "$T/MoltenVK" ] || tar -xf "$(fetch https://github.com/KhronosGroup/MoltenVK/releases/download/v$MVK_VER/MoltenVK-macos-privateapi.tar 282099b522f2371a5fc1c2f0956daffb7235ee3bb28a2d0c65d8dc00397b6c1a)" -C "$T"
QT="$T/Qt/$QT_VER/macos"
if [ ! -d "$QT/lib/QtCore.framework" ]; then
  python3 -m venv "$T/venv"
  "$T/venv/bin/pip" -q install aqtinstall
  (cd "$T" && "$T/venv/bin/aqt" install-qt mac desktop "$QT_VER" clang_64 -m qtmultimedia qtimageformats -O "$T/Qt")
fi

# Only our toolchain and the SDK: a Homebrew/MacPorts in /usr/local or /opt would
# leak x86_64 or mismatched libraries (zstd, absl, dbus, libusb, protobuf) into the build.
export PATH="$L/bin:$T/bin:$CM:$QT/bin:/usr/bin:/bin:/usr/sbin:/sbin"
export PKG_CONFIG_LIBDIR=/nonexistent PKG_CONFIG_PATH=
IGNORE="/usr/local;/opt/homebrew;/opt/local"
# -ffile-prefix-map: no build-machine paths (home folder, user name) inside the released binaries.
PFX="-ffile-prefix-map=$SRC=rpcs3 -ffile-prefix-map=$T=tools -ffile-prefix-map=$B=emulator"
COMMON=(-G Ninja -DCMAKE_BUILD_TYPE=Release -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_C_FLAGS="$PFX" -DCMAKE_CXX_FLAGS="$PFX"
        -DCMAKE_OSX_DEPLOYMENT_TARGET=15.0 -DCMAKE_OSX_SYSROOT="$SDK"
        -DCMAKE_IGNORE_PREFIX_PATH="$IGNORE" -DCMAKE_SYSTEM_IGNORE_PREFIX_PATH="$IGNORE")

# ---------------------------------------------------------------- RPCS3 source
if [ ! -d "$SRC/.git" ]; then
  git clone https://github.com/RPCS3/rpcs3.git "$SRC"
fi
cd "$SRC"
if [ "${SKIP_PATCH:-0}" != 1 ]; then
  git reset -q --hard && git clean -fdq rpcs3 Utilities   # also drops staged cherry-picks from a previous run
  git checkout -q "$RPCS3_COMMIT"
  # RPCS3's .ci/build-mac.sh set, plus SDL's source (for Xbox and most other controllers).
  # LLVM comes prebuilt; curl and zlib come from macOS.
  # shellcheck disable=SC2046
  git submodule -q update --init --depth=1 --jobs=8 $(awk '/path/ && !/llvm/ && !/feralinteractive/ && !/curl/ && !/zlib/ && !/OpenXR/ { print $3 }' .gitmodules)
  for c in $MACOS_PICKS; do echo ">> cherry-pick $c"; git cherry-pick -n "$c"; done
  for p in "$B"/gt6-patches/*.diff; do echo ">> applying $(basename "$p")"; git apply "$p"; done
  # macOS-only fixes, kept apart so the Linux and Windows builds stay exactly as upstream
  for p in "$B"/macos-patches/*.diff; do echo ">> applying macos-patches/$(basename "$p")"; git apply "$p"; done
fi
SHORT=$(git rev-parse --short=8 HEAD)

# zstd for LLVM's static libraries (LLVMSupport links zstd::libzstd_static)
if [ ! -f "$T/zstd/lib/libzstd.a" ]; then
  cmake -S "$SRC/3rdparty/zstd/zstd/build/cmake" -B "$T/zstd-build" "${COMMON[@]}" -DCMAKE_C_COMPILER=clang \
    -DZSTD_BUILD_PROGRAMS=OFF -DZSTD_BUILD_SHARED=ON -DZSTD_BUILD_STATIC=ON -DCMAKE_INSTALL_PREFIX="$T/zstd"
  cmake --build "$T/zstd-build" --target install
fi

# Vulkan loader: RPCS3 asks for VK_KHR_portability_enumeration, which only the loader
# provides; linked straight to MoltenVK it falls back to the Null renderer.
if [ ! -f "$T/vulkan/lib/libvulkan.1.dylib" ]; then
  [ -d "$T/Vulkan-Headers" ] || git clone -q --depth=1 -b "$VK_TAG" https://github.com/KhronosGroup/Vulkan-Headers.git "$T/Vulkan-Headers"
  [ -d "$T/Vulkan-Loader" ]  || git clone -q --depth=1 -b "$VK_TAG" https://github.com/KhronosGroup/Vulkan-Loader.git "$T/Vulkan-Loader"
  cmake -S "$T/Vulkan-Headers" -B "$T/vkh-build" "${COMMON[@]}" -DCMAKE_INSTALL_PREFIX="$T/vulkan"
  cmake --build "$T/vkh-build" --target install
  cmake -S "$T/Vulkan-Loader" -B "$T/vkl-build" "${COMMON[@]}" -DCMAKE_C_COMPILER=clang -DCMAKE_CXX_COMPILER=clang++ \
    -DCMAKE_INSTALL_PREFIX="$T/vulkan" -DVULKAN_HEADERS_INSTALL_DIR="$T/vulkan" -DCMAKE_PREFIX_PATH="$T/vulkan" -DBUILD_TESTS=OFF \
    -DSYSCONFDIR=/etc   # else the build folder is compiled in as a config search path
  cmake --build "$T/vkl-build" --target install
fi

# SDL3 as a shared library, like the official Mac build: linked statically, its own copy of
# hidapi clashes with RPCS3's (duplicate hid_darwin_* symbols).
if [ ! -f "$T/sdl3/lib/libSDL3.0.dylib" ]; then
  cmake -S "$SRC/3rdparty/libsdl-org/SDL" -B "$T/sdl3-build" "${COMMON[@]}" -DCMAKE_C_COMPILER=clang \
    -DCMAKE_INSTALL_PREFIX="$T/sdl3" -DSDL_SHARED=ON -DSDL_STATIC=OFF -DSDL_TEST_LIBRARY=OFF -DSDL_TESTS=OFF -DSDL_EXAMPLES=OFF
  cmake --build "$T/sdl3-build" --target install
fi

# ---------------------------------------------------------------- RPCS3
# -nostdinc++ + the SDK's libc++ headers: the LLVM release's own headers reference
#   symbols that macOS's /usr/lib/libc++.1.dylib lacks (dyld "Symbol not found" at start).
# -include float.h: the SDK's math.h pulls in a partial float.h first, leaving
#   FLT_MAX/DBL_DIG undefined in protobuf, pugixml, SoundTouch and OpenAL.
CXXF="-nostdinc++ -isystem $SDK/usr/include/c++/v1 -include float.h $PFX"
cmake -S "$SRC" -B "$OBJ" "${COMMON[@]}" \
  -DCMAKE_C_COMPILER=clang -DCMAKE_CXX_COMPILER=clang++ \
  -DCMAKE_C_FLAGS="-include float.h $PFX" -DCMAKE_CXX_FLAGS="$CXXF" -DCMAKE_OBJCXX_FLAGS="-nostdinc++ -isystem $SDK/usr/include/c++/v1 $PFX" \
  -DCMAKE_PREFIX_PATH="$QT" -DLLVM_DIR="$L/lib/cmake/llvm" -DSTATIC_LINK_LLVM=ON \
  -Dzstd_INCLUDE_DIR="$T/zstd/include" -Dzstd_LIBRARY="$T/zstd/lib/libzstd.dylib" -Dzstd_STATIC_LIBRARY="$T/zstd/lib/libzstd.a" \
  -DUSE_SYSTEM_MVK=ON -DVULKAN_SDK="$T/vulkan" -DVulkan_INCLUDE_DIR="$T/MoltenVK/MoltenVK/include" -DVulkan_LIBRARY="$T/vulkan/lib/libvulkan.1.dylib" \
  -DUSE_SDL=ON -DUSE_SYSTEM_SDL=ON -DSDL3_DIR="$T/sdl3/lib/cmake/SDL3" -DUSE_FAUDIO=OFF -DUSE_DISCORD_RPC=OFF -DUSE_OPENXR=OFF -DUSE_AUDIOUNIT=ON \
  -DUSE_SYSTEM_FFMPEG=OFF -DUSE_NATIVE_INSTRUCTIONS=OFF -DUSE_PRECOMPILED_HEADERS=OFF \
  -DBUILD_RPCS3_TESTS=OFF -DRUN_RPCS3_TESTS=OFF
cmake --build "$OBJ" -j "$JOBS"

# ---------------------------------------------------------------- app bundle
APP="$OUT/RPCS3-GT6.app"
rm -rf "$APP"
ditto "$OBJ/bin/rpcs3.app" "$APP"
C="$APP/Contents"
rm -rf "$C/Resources/"{android,harmony,wasm}deployqt* "$C/Resources/macdeployqt"* "$C/Frameworks/libMoltenVK.dylib"
cp "$(realpath "$T/vulkan/lib/libvulkan.1.dylib")" "$C/Frameworks/libvulkan.1.dylib"
cp "$T/MoltenVK/MoltenVK/dynamic/dylib/macOS/libMoltenVK.dylib" "$C/Frameworks/"
cp "$(realpath "$T/sdl3/lib/libSDL3.0.dylib")" "$C/Frameworks/libSDL3.0.dylib"
mkdir -p "$C/Resources/vulkan/icd.d"
sed 's#"./libMoltenVK.dylib"#"../../../Frameworks/libMoltenVK.dylib"#' \
  "$T/MoltenVK/MoltenVK/dynamic/dylib/macOS/MoltenVK_icd.json" > "$C/Resources/vulkan/icd.d/MoltenVK_icd.json"
otool -L "$C/MacOS/rpcs3" | awk '/libvulkan|libMoltenVK/ {print $1}' | while read -r lib; do
  install_name_tool -change "$lib" @executable_path/../Frameworks/libvulkan.1.dylib "$C/MacOS/rpcs3"
done
install_name_tool -id @rpath/libvulkan.1.dylib "$C/Frameworks/libvulkan.1.dylib"
otool -L "$C/MacOS/rpcs3" | awk '/libSDL3/ {print $1}' | while read -r lib; do
  install_name_tool -change "$lib" @executable_path/../Frameworks/libSDL3.0.dylib "$C/MacOS/rpcs3"
done
install_name_tool -id @rpath/libSDL3.0.dylib "$C/Frameworks/libSDL3.0.dylib"
# nothing may point outside the bundle or the OS
if otool -L "$C/MacOS/rpcs3" "$C/Frameworks/"*.dylib | grep -E "^\s+/(usr/local|opt|Users)/"; then
  echo "!! bundle references libraries outside the app"; exit 1
fi
codesign --force --deep -s - "$APP"
echo "gt6-$SHORT" > "$OUT/rpcs3-gt6.version"
echo ">> built $APP (gt6-$SHORT)"

# ---------------------------------------------------------------- GT6 for Mac (the launcher)
# A small native app: choose your disc image, it installs the PS3 system software and updates
# from Sony, sets RPCS3 up, and starts the game. RPCS3-GT6.app goes inside it.
M="$(cd "$B/../macos" && pwd)"
L_APP="$OUT/GT6 for Mac.app"
LC="$L_APP/Contents"
rm -rf "$L_APP"
mkdir -p "$LC/MacOS" "$LC/Resources"
sed "s/@VERSION@/$MAC_VERSION/" "$M/launcher/Info.plist" > "$LC/Info.plist"
/usr/bin/xcrun swiftc -O -parse-as-library -target arm64-apple-macos15.0 -file-prefix-map "$M=macos" \
  "$M/launcher/"{App,Engine,PS3Formats,RPCS3Config,Updater}.swift -o "$LC/MacOS/GT6forMac"
# gt6-pads uses the SDL inside RPCS3-GT6.app, so controller names match RPCS3's exactly
/usr/bin/xcrun clang -O2 -arch arm64 -mmacosx-version-min=15.0 -ffile-prefix-map="$M=macos" -I"$T/sdl3/include" "$M/launcher/gt6-pads.c" \
  -L"$T/sdl3/lib" -lSDL3 -Wl,-rpath,@executable_path/../Resources/RPCS3-GT6.app/Contents/Frameworks \
  -o "$LC/MacOS/gt6-pads"
install_name_tool -change "$(otool -L "$LC/MacOS/gt6-pads" | awk '/libSDL3/ {print $1}')" @rpath/libSDL3.0.dylib "$LC/MacOS/gt6-pads"
ditto "$APP" "$LC/Resources/RPCS3-GT6.app"
cp "$B/../gt6launcher/data/gt6_updates.json" "$M/NOTICES.txt" "$LC/Resources/"
ICON="$T/icon"; rm -rf "$ICON" && mkdir -p "$ICON/AppIcon.iconset"
/usr/bin/xcrun swift "$M/launcher/make_icon.swift" "$ICON/icon.png"
for s in 16 32 128 256 512; do
  sips -z $s $s "$ICON/icon.png" --out "$ICON/AppIcon.iconset/icon_${s}x${s}.png" >/dev/null
  sips -z $((s * 2)) $((s * 2)) "$ICON/icon.png" --out "$ICON/AppIcon.iconset/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$ICON/AppIcon.iconset" -o "$LC/Resources/AppIcon.icns"
codesign --force --deep -s - "$L_APP"

# Release download (+ its SHA-256, which the app's updater checks)
cp "$M/Read me first.txt" "$OUT/"
(cd "$OUT" && rm -f GT6-for-Mac.zip* && ditto -c -k --keepParent "GT6 for Mac.app" GT6-for-Mac.zip \
  && shasum -a 256 GT6-for-Mac.zip > GT6-for-Mac.zip.sha256)
echo ">> built $L_APP ($MAC_VERSION) and $OUT/GT6-for-Mac.zip"
