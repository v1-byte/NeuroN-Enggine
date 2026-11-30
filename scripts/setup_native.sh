#!/usr/bin/env bash
# Menyiapkan source native: llama.cpp (dan opsional Vulkan-Headers / OpenCL SDK). Jalankan dari mana saja.
#
# Pemakaian:
#   scripts/setup_native.sh [--tag <tag-llama.cpp>] [--vulkan] [--opencl]
#
# Skrip ini aman dijalankan berulang kali (idempoten) dan menangani tiga keadaan:
#   1. Repo git dengan .gitmodules (kasus normal)     -> git submodule update --init
#   2. Repo git tanpa submodule terdaftar             -> git submodule add
#   3. Bukan repo git (mis. zip tanpa .git)           -> git clone langsung ke folder tujuan
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CPP="$ROOT/engine/src/main/cpp"
LLAMA_DIR="$CPP/llama.cpp"
LLAMA_URL="https://github.com/ggml-org/llama.cpp"
VK_DIR="$CPP/Vulkan-Headers"
VK_URL="https://github.com/KhronosGroup/Vulkan-Headers"
CL_HDR_DIR="$CPP/OpenCL-Headers"
CL_HDR_URL="https://github.com/KhronosGroup/OpenCL-Headers"
CL_ICD_DIR="$CPP/OpenCL-ICD-Loader"
CL_ICD_URL="https://github.com/KhronosGroup/OpenCL-ICD-Loader"
CL_SDK="$CPP/opencl-sdk"

TAG=""
WITH_VULKAN=0
WITH_OPENCL=0
while [ $# -gt 0 ]; do
  case "$1" in
    --vulkan) WITH_VULKAN=1 ;;
    --opencl) WITH_OPENCL=1 ;;
    --tag)
      shift
      [ $# -gt 0 ] || { echo "Opsi --tag butuh nilai, mis. --tag b6000" >&2; exit 2; }
      TAG="$1" ;;
    -h|--help) sed -n '2,12p' "${BASH_SOURCE[0]}"; exit 0 ;;
    *) echo "Opsi tidak dikenal: $1 (lihat --help)" >&2; exit 2 ;;
  esac
  shift
done

command -v git >/dev/null 2>&1 || { echo "git tidak ditemukan. Pasang git dulu." >&2; exit 1; }

in_git_repo() { git -C "$ROOT" rev-parse --is-inside-work-tree >/dev/null 2>&1; }
is_ready() { [ -f "$1" ]; }

# $1=path relatif dari ROOT, $2=url, $3=berkas penanda bahwa isinya lengkap
ensure_source() {
  local rel="$1" url="$2" marker="$3" abs="$ROOT/$1"
  if is_ready "$abs/$marker"; then
    echo "[ok] $rel sudah ada."
    return 0
  fi
  if in_git_repo; then
    if git -C "$ROOT" ls-files --stage -- "$rel" | awk '$1 == "160000" { found = 1 } END { exit found ? 0 : 1 }'; then
      echo "[..] Mengambil submodule $rel"
      git -C "$ROOT" submodule update --init --depth 1 -- "$rel"
    else
      echo "[..] Meng-clone source $rel (gitlink belum tercatat)"
      rm -rf "$abs"
      git clone --depth 1 "$url" "$abs"
    fi
  else
    echo "[..] Bukan repo git; meng-clone $url ke $rel"
    rm -rf "$abs"
    git clone --depth 1 "$url" "$abs"
  fi
  is_ready "$abs/$marker" || { echo "Gagal: $rel/$marker tidak ada setelah pengambilan. Periksa koneksi lalu ulangi." >&2; exit 1; }
}

ensure_source "engine/src/main/cpp/llama.cpp" "$LLAMA_URL" "CMakeLists.txt"

if [ -n "$TAG" ]; then
  echo "[..] Mengunci llama.cpp ke tag $TAG"
  git -C "$LLAMA_DIR" fetch --depth 1 origin tag "$TAG" 2>/dev/null || git -C "$LLAMA_DIR" fetch --tags origin
  git -C "$LLAMA_DIR" checkout --quiet "$TAG"
  if in_git_repo; then git -C "$ROOT" add engine/src/main/cpp/llama.cpp 2>/dev/null || true; fi
else
  echo "[!!] llama.cpp belum dikunci ke tag rilis. API-nya berubah cepat; disarankan: $0 --tag <tag>"
fi

[ -f "$LLAMA_DIR/include/llama.h" ] || { echo "llama.cpp/include/llama.h tidak ditemukan; checkout tidak lengkap." >&2; exit 1; }
echo "[ok] llama.cpp @ $(git -C "$LLAMA_DIR" describe --tags --always 2>/dev/null || echo tidak-diketahui)"

if [ "$WITH_VULKAN" = 1 ]; then
  ensure_source "engine/src/main/cpp/Vulkan-Headers" "$VK_URL" "include/vulkan/vulkan.hpp"
fi

# OpenCL (Adreno): header + libOpenCL.so "stub" hasil build ICD Loader dengan NDK. Hanya dipakai saat link;
# TIDAK dipaket ke APK (di perangkat dipakai libOpenCL.so milik vendor). Hasil: engine/src/main/cpp/opencl-sdk/{include,lib}.
if [ "$WITH_OPENCL" = 1 ]; then
  if [ -f "$CL_SDK/include/CL/cl.h" ] && [ -f "$CL_SDK/lib/libOpenCL.so" ]; then
    echo "[ok] opencl-sdk sudah ada."
  else
    NDK="${ANDROID_NDK_HOME:-${ANDROID_NDK_ROOT:-}}"
    if [ -z "$NDK" ] || [ ! -f "$NDK/build/cmake/android.toolchain.cmake" ]; then
      echo "Set ANDROID_NDK_HOME ke folder NDK (butuh NDK r26+), mis. \$ANDROID_HOME/ndk/27.0.12077973, lalu ulangi." >&2
      exit 1
    fi
    command -v cmake >/dev/null 2>&1 || { echo "cmake tidak ditemukan. Pasang CMake 3.22+." >&2; exit 1; }
    ensure_source "engine/src/main/cpp/OpenCL-Headers" "$CL_HDR_URL" "CL/cl.h"
    ensure_source "engine/src/main/cpp/OpenCL-ICD-Loader" "$CL_ICD_URL" "CMakeLists.txt"
    mkdir -p "$CL_SDK/include" "$CL_SDK/lib"
    cp -r "$CL_HDR_DIR/CL" "$CL_SDK/include/"
    BUILD_DIR="$CL_ICD_DIR/build_android"
    rm -rf "$BUILD_DIR"
    cmake -S "$CL_ICD_DIR" -B "$BUILD_DIR" \
      -DCMAKE_TOOLCHAIN_FILE="$NDK/build/cmake/android.toolchain.cmake" \
      -DANDROID_ABI=arm64-v8a -DANDROID_PLATFORM=android-28 -DANDROID_STL=c++_shared \
      -DCMAKE_BUILD_TYPE=Release -DBUILD_TESTING=OFF \
      -DOPENCL_ICD_LOADER_HEADERS_DIR="$CL_SDK/include"
    cmake --build "$BUILD_DIR" --parallel
    [ -f "$BUILD_DIR/libOpenCL.so" ] || { echo "Gagal: libOpenCL.so tidak terbentuk di $BUILD_DIR." >&2; exit 1; }
    cp "$BUILD_DIR/libOpenCL.so" "$CL_SDK/lib/libOpenCL.so"
    echo "[ok] opencl-sdk dibuat di engine/src/main/cpp/opencl-sdk"
  fi
  command -v python3 >/dev/null 2>&1 || echo "[!!] python3 tidak ditemukan; build ggml-opencl membutuhkannya untuk menanam kernel."
fi

echo "Selesai. Lanjut: ./gradlew :engine:assembleDebug -PwithNative$( [ "$WITH_VULKAN" = 1 ] && echo ' -PwithVulkan')$( [ "$WITH_OPENCL" = 1 ] && echo ' -PwithOpenCL')"
