#!/usr/bin/env bash
# restore-patches.sh — remote-pi 升级(npm update 会覆盖 dist)后一键恢复本地补丁
# 原理: 补丁快照存于 snapshots/<版本>/，版本一致则直接覆盖，不一致则提示手工重打
# 用法: ./restore-patches.sh [版本，默认 0.7.0]
set -e
VER=${1:-0.7.0}
SNAP="$HOME/.pi/remote-pi/patches/snapshots/$VER"
DIST="$HOME/.pi/agent/npm/node_modules/remote-pi/dist"
CUR=$(node -p 'require("/home/moli/.pi/agent/npm/node_modules/remote-pi/package.json").version')
if [ "$CUR" != "$VER" ]; then
  echo "版本不匹配: installed=$CUR snapshot=$VER — 请按 patches/README.md 锚点手工重打后再更新快照"
  exit 1
fi
for f in index.js extension_ui_bridge.js; do
  if [ ! -f "$SNAP/$f" ]; then echo "缺快照: $SNAP/$f"; exit 1; fi
  CUR_MD5=$(md5sum < "$DIST/$f" | cut -d' ' -f1)
  SNAP_MD5=$(md5sum < "$SNAP/$f" | cut -d' ' -f1)
  if [ "$CUR_MD5" = "$SNAP_MD5" ]; then
    echo "$f: 已是补丁版，跳过"
  else
    TS=$(date +%Y%m%d)
    cp -p "$DIST/$f" "$DIST/$f.bak-pre-patch-$TS"
    cp "$SNAP/$f" "$DIST/$f"
    echo "$f: 已恢复补丁版（升级后原文件备份为 .bak-pre-patch-$TS）"
  fi
done
echo "完成。常驻 supervisor 需重启加载新代码: systemctl --user restart remote-pi-supervisord"
