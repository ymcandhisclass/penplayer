#!/bin/sh
# 卸载 PenPlayer：结束进程，可选删除数据（--purge）与整个应用目录。
# 用法：
#   sh uninstall.sh          只结束进程并提示（保留应用与配置）
#   sh uninstall.sh --purge  结束进程 + 删除 /userdisk/PenPlayer（配置、日志、应用本体）
set -e

APP_DIR=$(cd "$(dirname "$0")" && pwd)

echo "== 结束 PenPlayer 进程 =="
for p in /proc/[0-9]*; do
  comm=$(cat "$p/comm" 2>/dev/null || true)
  if [ "$comm" = "penplayer" ]; then
    pid=$(basename "$p")
    kill -TERM "$pid" 2>/dev/null || true
    echo "  TERM $pid"
  fi
done
sleep 1
for p in /proc/[0-9]*; do
  comm=$(cat "$p/comm" 2>/dev/null || true)
  if [ "$comm" = "penplayer" ]; then
    pid=$(basename "$p")
    kill -9 "$pid" 2>/dev/null || true
    echo "  KILL $pid"
  fi
done

if [ "${1:-}" = "--purge" ]; then
  echo "== 删除数据目录 =="
  case "$APP_DIR" in
    /userdisk/*)
      # /userdisk/PenPlayer 同时是应用目录与数据目录，整体删除
      cd /
      rm -rf "$APP_DIR"
      echo "已删除: $APP_DIR"
      ;;
    *)
      echo "应用不在 /userdisk 下，为安全起见不自动删除: $APP_DIR" >&2
      echo "请手动删除该目录" >&2
      ;;
  esac
else
  echo "已结束进程；应用与配置保留。加 --purge 可删除整个 $APP_DIR"
fi
