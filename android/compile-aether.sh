#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
CORE_DIR="${REPO_ROOT}/aether/aether"
OUT_DIR="${SCRIPT_DIR}/app/src/main/jniLibs"
API_LEVEL=29
read -r -a ABIS <<< "${AETHER_ABIS:-armeabi-v7a arm64-v8a x86_64}"

if [[ -z "${ANDROID_NDK_HOME:-}" ]]; then
  echo "ANDROID_NDK_HOME must point to an installed Android NDK" >&2
  exit 1
fi
if [[ ! -f "${CORE_DIR}/Cargo.toml" ]]; then
  echo "Aether source missing. Run: git submodule update --init --recursive aether" >&2
  exit 1
fi
command -v cargo >/dev/null || { echo "Install Rust/Cargo first" >&2; exit 1; }

case "$(uname -s)" in
  Darwin) HOSTS=(darwin-arm64 darwin-x86_64) ;;
  *) HOSTS=(linux-x86_64 linux-arm64) ;;
esac
TOOLCHAIN=""
for host in "${HOSTS[@]}"; do
  candidate="${ANDROID_NDK_HOME}/toolchains/llvm/prebuilt/${host}/bin"
  if [[ -d "$candidate" ]]; then TOOLCHAIN="$candidate"; break; fi
done
[[ -n "$TOOLCHAIN" ]] || { echo "NDK LLVM toolchain not found" >&2; exit 1; }

triple_for() {
  case "$1" in
    armeabi-v7a) echo armv7-linux-androideabi ;;
    arm64-v8a) echo aarch64-linux-android ;;
    x86_64) echo x86_64-linux-android ;;
    *) echo "Unsupported ABI $1" >&2; exit 1 ;;
  esac
}
clang_for() {
  case "$1" in
    armeabi-v7a) echo "armv7a-linux-androideabi${API_LEVEL}" ;;
    *) echo "$(triple_for "$1")${API_LEVEL}" ;;
  esac
}

mkdir -p "$OUT_DIR"
for abi in "${ABIS[@]}"; do
  triple="$(triple_for "$abi")"
  clang_target="$(clang_for "$abi")"
  env_triple="$(echo "$triple" | tr 'a-z-' 'A-Z_')"
  under_triple="$(echo "$triple" | tr '-' '_')"
  linker="${TOOLCHAIN}/${clang_target}-clang"
  [[ -x "$linker" ]] || { echo "Missing NDK linker: $linker" >&2; exit 1; }

  rustup target add "$triple"
  echo "[Aether] building Android ABI $abi ($triple)"
  env \
    ANDROID_NDK_HOME="$ANDROID_NDK_HOME" \
    ANDROID_NDK_ROOT="$ANDROID_NDK_HOME" \
    "CARGO_TARGET_${env_triple}_LINKER=$linker" \
    "CARGO_TARGET_${env_triple}_RUSTFLAGS=-C link-arg=-Wl,-z,max-page-size=16384 -C link-arg=-Wl,-z,common-page-size=16384" \
    "CC_${under_triple}=${TOOLCHAIN}/clang" \
    "CXX_${under_triple}=${TOOLCHAIN}/clang++" \
    "CFLAGS_${under_triple}=--target=$clang_target" \
    "CXXFLAGS_${under_triple}=--target=$clang_target" \
    "AR_${under_triple}=${TOOLCHAIN}/llvm-ar" \
    "BINDGEN_EXTRA_CLANG_ARGS_${under_triple}=--target=$clang_target --sysroot=${TOOLCHAIN}/../sysroot" \
    "BORING_BSSL_RUST_CPPLIB_${under_triple}=static:-bundle=c++" \
    cargo build --release --locked --features tor --manifest-path "${CORE_DIR}/Cargo.toml" --target "$triple" --bin aether

  binary="${CORE_DIR}/target/${triple}/release/aether"
  [[ -f "$binary" ]] || { echo "Aether binary was not produced for $abi" >&2; exit 1; }
  needed="$("${TOOLCHAIN}/llvm-readelf" --dynamic-table "$binary" | sed -n 's/.*(NEEDED).*\[\(.*\)\]/\1/p')"
  if grep -qx 'libc++_shared.so' <<< "$needed"; then
    echo "Aether $abi depends on libc++_shared.so; refusing to stage a non-self-contained binary" >&2
    exit 1
  fi
  mkdir -p "${OUT_DIR}/${abi}"
  install -m 755 "$binary" "${OUT_DIR}/${abi}/libaether.so"
done

echo "Aether Android binaries staged under $OUT_DIR"
