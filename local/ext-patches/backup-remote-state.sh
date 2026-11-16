#!/usr/bin/env bash
# backup-remote-state.sh — 备份 remote-pi 配对身份与配置（每文件保留最近14份）
# identity.json 丢失 = 手机全部重新配对，务必备份
set -e
B="$HOME/.pi/remote/backups"
mkdir -p "$B"
TS=$(date +%Y%m%d-%H%M%S)
for f in identity.json peers.json config.json daemons.json; do
  [ -f "$HOME/.pi/remote/$f" ] && cp -p "$HOME/.pi/remote/$f" "$B/$f.$TS"
done
for f in identity.json peers.json config.json daemons.json; do
  ls -1t "$B/$f."* 2>/dev/null | tail -n +15 | xargs -r rm -f
done
echo "backup done: $TS"
