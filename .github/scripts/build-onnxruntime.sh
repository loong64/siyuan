#!/usr/bin/env bash
# Cross-compile ONNX Runtime shared library (libonnxruntime.so) for Linux LoongArch64.
# Reference:
#   - Upstream SiYuan Dockerfile & scripts/docker-onnx-build.sh
#   - LoongArch64 ONNX Runtime patches: https://github.com/loong64/onnxruntime
set -euo pipefail

ABI=""
OUTPUT_DIR=""
ONNX_VERSION="1.24.3"
ONNX_COMMIT="3a728b75062256951b6e19ce718907cf1a1d4cf0"
WORK_DIR=""
PARALLEL="$(nproc)"

usage() {
    echo "Usage: $0 --abi <abi2.0|abi1.0> --output-dir <dir> [--onnx-version <ver>] [--onnx-commit <sha>] [--work-dir <dir>] [--parallel <n>]" >&2
    exit 1
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --abi) ABI="$2"; shift 2 ;;
        --output-dir) OUTPUT_DIR="$2"; shift 2 ;;
        --onnx-version) ONNX_VERSION="$2"; shift 2 ;;
        --onnx-commit) ONNX_COMMIT="$2"; shift 2 ;;
        --work-dir) WORK_DIR="$2"; shift 2 ;;
        --parallel) PARALLEL="$2"; shift 2 ;;
        *) echo "Unknown argument: $1" >&2; usage ;;
    esac
done

if [[ -z "$ABI" || -z "$OUTPUT_DIR" ]]; then
    usage
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TOOLCHAIN_CMAKE="$SCRIPT_DIR/onnx-loong64-toolchain.cmake"

if [[ -z "$WORK_DIR" ]]; then
    WORK_DIR="$(mktemp -d)"
fi
mkdir -p "$WORK_DIR" "$OUTPUT_DIR"

case "$ABI" in
    abi2.0)
        # GCC 14.4.0 + glibc 2.38 (ABI2.0 stable; GCC 14+ required for -mlsx/-mlasx)
        TOOLCHAIN_URL="https://github.com/loong64/cross-tools/releases/download/20261124/x86_64-cross-tools-loongarch64-unknown-linux-gnu-stable.tar.xz"
        ;;
    abi1.0)
        # GCC 14.2.0 + glibc 2.28 (ABI1.0 oldworld)
        TOOLCHAIN_URL="https://github.com/loong64-abi1-0/cross-tools/releases/download/20260708/x86_64-cross-tools-loongarch64-unknown-linux-gnu-oldworld.tar.xz"
        ;;
    *)
        echo "Unsupported ABI: $ABI (expected abi2.0 or abi1.0)" >&2
        exit 1
        ;;
esac

TOOLCHAIN_DIR="$WORK_DIR/toolchain-$ABI"
if [[ ! -d "$TOOLCHAIN_DIR" ]]; then
    echo "Downloading LoongArch64 ($ABI) cross-toolchain..."
    mkdir -p "$TOOLCHAIN_DIR"
    curl -fsSL --retry 3 "$TOOLCHAIN_URL" -o "$WORK_DIR/toolchain.tar.xz"
    tar -xf "$WORK_DIR/toolchain.tar.xz" -C "$TOOLCHAIN_DIR"
    rm -f "$WORK_DIR/toolchain.tar.xz"
fi

LOONG64_CC="$(find "$TOOLCHAIN_DIR" -type f -name 'loongarch64-unknown-linux-gnu-gcc' | head -n 1)"
LOONG64_CXX="$(find "$TOOLCHAIN_DIR" -type f -name 'loongarch64-unknown-linux-gnu-g++' | head -n 1)"
if [[ -z "$LOONG64_CC" || -z "$LOONG64_CXX" ]]; then
    echo "Failed to locate loongarch64 cross-compiler in $TOOLCHAIN_DIR" >&2
    exit 1
fi
LOONG64_SYSROOT="$("$LOONG64_CC" -print-sysroot)"
export LOONG64_CC LOONG64_CXX LOONG64_SYSROOT
echo "Using CC=$LOONG64_CC"
echo "Using CXX=$LOONG64_CXX"
echo "Using SYSROOT=$LOONG64_SYSROOT"
"$LOONG64_CC" --version | head -n 1

SRC_DIR="$WORK_DIR/onnxruntime"
if [[ ! -d "$SRC_DIR/.git" ]]; then
    echo "Fetching microsoft/onnxruntime v${ONNX_VERSION} (${ONNX_COMMIT})..."
    git init "$SRC_DIR"
    git -C "$SRC_DIR" remote add origin https://github.com/microsoft/onnxruntime
    git -C "$SRC_DIR" config http.version HTTP/1.1
    git -C "$SRC_DIR" config remote.origin.promisor true
    git -C "$SRC_DIR" config remote.origin.partialclonefilter blob:none
    git -C "$SRC_DIR" sparse-checkout init --no-cone
    git -C "$SRC_DIR" sparse-checkout set --no-cone '/*' '!/onnxruntime/test/testdata/' '!/winml/test/'
    git -C "$SRC_DIR" fetch --filter=blob:none --depth=1 --no-tags origin "$ONNX_COMMIT"
    git -C "$SRC_DIR" checkout --detach FETCH_HEAD
    git -C "$SRC_DIR" -c http.version=HTTP/1.1 submodule update --init --recursive --depth=1
fi

# Apply LoongArch64 cpuinfo patch (ref: https://github.com/loong64/onnxruntime)
echo "Downloading and configuring LoongArch64 cpuinfo patch..."
CPUINFO_PATCH="$SRC_DIR/cmake/patches/cpuinfo/patch_cpuinfo_h_for_loong64.patch"
curl -fsSL --retry 3 \
    "https://github.com/loong64/pytorch/raw/refs/heads/main/cpuinfo/cpuinfo_loong64.patch" \
    -o "$CPUINFO_PATCH"

python3 - "$SRC_DIR/cmake/external/onnxruntime_external_deps.cmake" <<'PYEOF'
from pathlib import Path
import re
import sys

path = Path(sys.argv[1])
text = path.read_text(encoding="utf-8")

old_regex = 'onnxruntime_target_platform MATCHES "^(i[3-6]86|AMD64|x86(_64)?|armv[5-8].*|aarch64|arm64)$"'
new_regex = 'onnxruntime_target_platform MATCHES "^(i[3-6]86|AMD64|x86(_64)?|armv[5-8].*|aarch64|arm64|loongarch64)$"'
if new_regex not in text:
    assert old_regex in text, "Could not find CPUINFO_SUPPORTED platform regex"
    text = text.replace(old_regex, new_regex, 1)

if 'patch_cpuinfo_h_for_loong64.patch' not in text:
    pattern = re.compile(
        r'^([ \t]*)else\(\)\r?\n([ \t]*)onnxruntime_fetchcontent_declare\(\r?\n([ \t]*)pytorch_cpuinfo\b',
        re.MULTILINE,
    )
    match = pattern.search(text)
    assert match, "Could not find pytorch_cpuinfo FetchContent block"
    i1, i2, i3 = match.group(1), match.group(2), match.group(3)
    insertion = (
        f'{i1}elseif (onnxruntime_target_platform STREQUAL "loongarch64")\n'
        f'{i2}message(STATUS "Applying LoongArch64 patch in cpuinfo")\n'
        f'{i2}onnxruntime_fetchcontent_declare(\n'
        f'{i3}pytorch_cpuinfo\n'
        f'{i3}URL ${{DEP_URL_pytorch_cpuinfo}}\n'
        f'{i3}URL_HASH SHA1=${{DEP_SHA1_pytorch_cpuinfo}}\n'
        f'{i3}EXCLUDE_FROM_ALL\n'
        f'{i3}PATCH_COMMAND\n'
        f'{i3}  ${{Patch_EXECUTABLE}} -p1 < ${{PROJECT_SOURCE_DIR}}/patches/cpuinfo/patch_cpuinfo_h_for_loong64.patch\n'
        f'{i3}FIND_PACKAGE_ARGS NAMES cpuinfo\n'
        f'{i2})\n'
    )
    text = text[:match.start()] + insertion + text[match.start():]

path.write_text(text, encoding="utf-8")
print("Patched cmake/external/onnxruntime_external_deps.cmake for loongarch64 cpuinfo")
PYEOF

# Build host protoc matching ONNX Runtime's pinned protobuf version
HOST_BUILD_DIR="$WORK_DIR/build-host"
echo "Building host protoc..."
python3 "$SRC_DIR/tools/ci_build/build.py" \
    --build_dir "$HOST_BUILD_DIR" \
    --config Release \
    --update \
    --skip_tests \
    --allow_running_as_root \
    --compile_no_warning_as_error \
    --cmake_extra_defines \
        onnxruntime_BUILD_UNIT_TESTS=OFF \
        CMAKE_POLICY_VERSION_MINIMUM=3.5
cmake --build "$HOST_BUILD_DIR/Release" --target protoc --parallel "$PARALLEL"
PROTOC_BIN="$HOST_BUILD_DIR/Release/_deps/protobuf-build/protoc"
test -x "$PROTOC_BIN"
"$PROTOC_BIN" --version

# Cross-compile libonnxruntime.so for LoongArch64
TARGET_BUILD_DIR="$WORK_DIR/build-$ABI"
echo "Cross-compiling libonnxruntime.so for LoongArch64 ($ABI)..."
python3 "$SRC_DIR/tools/ci_build/build.py" \
    --build_dir "$TARGET_BUILD_DIR" \
    --config Release \
    --update \
    --build \
    --parallel "$PARALLEL" \
    --build_shared_lib \
    --skip_tests \
    --allow_running_as_root \
    --compile_no_warning_as_error \
    --cmake_extra_defines \
        onnxruntime_BUILD_UNIT_TESTS=OFF \
        CMAKE_POLICY_VERSION_MINIMUM=3.5 \
        "CMAKE_TOOLCHAIN_FILE=$TOOLCHAIN_CMAKE" \
        "ONNX_CUSTOM_PROTOC_EXECUTABLE=$PROTOC_BIN"

LIB_SRC="$TARGET_BUILD_DIR/Release/libonnxruntime.so.${ONNX_VERSION}"
if [[ ! -f "$LIB_SRC" ]]; then
    LIB_SRC="$(find "$TARGET_BUILD_DIR/Release" -maxdepth 1 -type f -name 'libonnxruntime.so.*' | head -n 1)"
fi
test -f "$LIB_SRC"

cp -v "$LIB_SRC" "$OUTPUT_DIR/libonnxruntime.so"
cp -v "$SRC_DIR/LICENSE" "$OUTPUT_DIR/LICENSE"
cp -v "$SRC_DIR/ThirdPartyNotices.txt" "$OUTPUT_DIR/ThirdPartyNotices.txt"

echo "Built ONNX Runtime artifacts in $OUTPUT_DIR:"
ls -lh "$OUTPUT_DIR"
readelf -h "$OUTPUT_DIR/libonnxruntime.so" | grep -E 'Machine:|Flags:' || true
readelf -d "$OUTPUT_DIR/libonnxruntime.so" | grep '(NEEDED)' || true
