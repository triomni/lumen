#!/bin/zsh
# Builds a single, self-contained Lumen.exe for 64-bit Windows on macOS or Linux.
#
# Needs: Node.js, Rust (rustup) and the llvm-mingw toolchain
#        (https://github.com/mstorsjo/llvm-mingw/releases, the "ucrt" build for your system).
#
#   LLVM_MINGW=/path/to/llvm-mingw-<version>-ucrt-macos-universal ./cross/build-exe.sh
#
# Microsoft's WebView2 loader is linked statically, so the exe needs no extra DLL.
# The official installers are built on Windows by .github/workflows/windows.yml instead.
set -euo pipefail
cd "$(dirname "$0")/.."

: "${LLVM_MINGW:?Set LLVM_MINGW to the unpacked llvm-mingw folder}"
TARGET=x86_64-pc-windows-gnullvm
WORK="src-tauri/target/cross"
export PATH="$LLVM_MINGW/bin:$PATH"

rustup target add "$TARGET" >/dev/null
mkdir -p "$WORK"

# 1. MSVC runtime functions that the static WebView2 loader expects
x86_64-w64-mingw32-clang -O2 -c cross/msvc_shim.c -o "$WORK/msvc_shim.o"

# 2. Offer the static loader under the import-library name the bindings ask for
WV2=$(cd src-tauri && cargo metadata --format-version 1 --filter-platform "$TARGET" \
  | node -e 'let s="";process.stdin.on("data",d=>s+=d).on("end",()=>{const p=JSON.parse(s).packages.find(p=>p.name==="webview2-com-sys");console.log(require("path").dirname(p.manifest_path))})')
cp "$WV2/x64/WebView2LoaderStatic.lib" "$WORK/WebView2Loader.dll.lib"

# 3. Build
export CARGO_TARGET_X86_64_PC_WINDOWS_GNULLVM_LINKER=x86_64-w64-mingw32-clang
export CC_x86_64_pc_windows_gnullvm=x86_64-w64-mingw32-clang
export AR_x86_64_pc_windows_gnullvm=x86_64-w64-mingw32-ar
export RC=x86_64-w64-mingw32-windres
export CARGO_TARGET_X86_64_PC_WINDOWS_GNULLVM_RUSTFLAGS="-L native=$PWD/$WORK -C link-arg=$PWD/$WORK/msvc_shim.o"
npx tauri build --target "$TARGET" --no-bundle

mkdir -p dist-windows
cp "src-tauri/target/$TARGET/release/lumen.exe" dist-windows/Lumen.exe
echo "✓ dist-windows/Lumen.exe"
