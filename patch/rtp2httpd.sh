#!/bin/bash
set -euo pipefail

BASE_DIR="${OPENWRT_PATH:-$PWD}"
#FEEDS_DIR="$BASE_DIR/feeds"

# 1. 切换 Makefile.versioned -> Makefile
for pkg in rtp2httpd luci-app-rtp2httpd; do
  src_mk="$BASE_DIR/package/$pkg/Makefile.versioned"
  dst_mk="$BASE_DIR/package/$pkg/Makefile"
  if [ -f "$src_mk" ]; then
    mv -vf "$src_mk" "$dst_mk"
  fi
done

# 2. 移动到 $OPENWRT_PATH/feeds
#mkdir -p "$FEEDS_DIR"
#for pkg in rtp2httpd luci-app-rtp2httpd; do
#  src_dir="$BASE_DIR/package/$pkg"
#  if [ -d "$src_dir" ]; then
#    rm -rf "$FEEDS_DIR/$pkg"
#    mv -f "$src_dir" "$FEEDS_DIR/"
#    echo "✅ 已移动: $pkg -> $FEEDS_DIR/$pkg"
#  fi
#done
