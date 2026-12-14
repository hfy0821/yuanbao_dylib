#!/usr/bin/env bash
#
# 构建 YuanBaoHelper.dylib（巨魔注入用）
#
# 环境要求：macOS + Xcode（提供 xcrun / iPhoneOS SDK）
# 没有 Mac 时，直接用仓库里的 GitHub Actions 工作流构建：
#   .github/workflows/build-ios.yml
#
set -euo pipefail
cd "$(dirname "$0")"

OUTDIR="build"
MIN_IOS="15.0"
NAME="YuanBaoHelper"

mkdir -p "$OUTDIR"
rm -f "$OUTDIR"/*.dylib "$OUTDIR"/clang-*.log

if ! command -v xcrun >/dev/null 2>&1; then
  echo "错误：找不到 xcrun，需要 macOS + Xcode 环境。" >&2
  echo "Windows 上请改用 GitHub Actions 构建（.github/workflows/build-ios.yml）。" >&2
  exit 1
fi

SDK="$(xcrun --sdk iphoneos --show-sdk-path)"
echo "iPhoneOS SDK: $SDK"

SOURCES=(src/*.m)
if [ ! -e "${SOURCES[0]}" ]; then
  echo "错误：src/*.m 不存在" >&2
  exit 1
fi

BUILT=()

build_arch() {
  local arch="$1"
  local out="$2"
  echo "== 编译 $arch =="
  if xcrun -sdk iphoneos clang \
      -arch "$arch" \
      -miphoneos-version-min="$MIN_IOS" \
      -isysroot "$SDK" \
      -fobjc-arc \
      -O2 \
      -Wall \
      -Wno-unused-parameter \
      -Wno-deprecated-declarations \
      -dynamiclib \
      -framework Foundation \
      -framework UIKit \
      -framework WebKit \
      -Wl,-undefined,dynamic_lookup \
      -install_name "@executable_path/Frameworks/${NAME}.dylib" \
      -o "$out" \
      "${SOURCES[@]}" 2>"$OUTDIR/clang-${arch}.log"; then
    echo "   OK → $out"
    BUILT+=("$out")
    return 0
  fi
  echo "   失败，详见 $OUTDIR/clang-${arch}.log"
  return 1
}

build_arch arm64  "$OUTDIR/${NAME}-arm64.dylib"  || true
build_arch arm64e "$OUTDIR/${NAME}-arm64e.dylib" || true

if [ ${#BUILT[@]} -eq 0 ]; then
  echo "构建失败：" >&2
  cat "$OUTDIR"/clang-*.log >&2
  exit 1
fi

if [ ${#BUILT[@]} -eq 1 ]; then
  cp "${BUILT[0]}" "$OUTDIR/${NAME}.dylib"
else
  lipo -create "${BUILT[@]}" -output "$OUTDIR/${NAME}.dylib"
fi

# TrollStore / TrollFools 注入时通常不需要签名；有 ldid 就顺手签一下
if command -v ldid >/dev/null 2>&1; then
  ldid -S "$OUTDIR/${NAME}.dylib" 2>/dev/null || true
  echo "已用 ldid 完成伪签名"
fi

echo
echo "产物：$(pwd)/$OUTDIR/${NAME}.dylib"
lipo -info "$OUTDIR/${NAME}.dylib" 2>/dev/null || true
