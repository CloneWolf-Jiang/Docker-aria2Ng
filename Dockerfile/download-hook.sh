#!/bin/sh
set -eu

case "$0" in
    */download-hook-complete) destination=/downloads/completed ;;
    */download-hook-recycle)
        [ ! -e /run/aria2ng-shutting-down ] || exit 0
        destination=/downloads/recycle
        ;;
    *) echo "❌ 未知的下载钩子路径：$0" >&2; exit 2 ;;
esac

shift 2
for source do
    case "$source" in
        /downloads/*) relative=${source#/downloads/} ;;
        *) echo "⚠️ 已跳过 /downloads 目录以外的路径：$source" >&2; continue ;;
    esac
    case "$relative" in
        completed|completed/*|recycle|recycle/*) continue ;;
    esac
    target="$destination/$relative"
    mkdir -p "$(dirname "$target")"
    if [ -e "$target" ]; then
        echo "⚠️ 目标已存在，未移动 $source：$target" >&2
        continue
    fi
    mv "$source" "$target"
    echo "📦 下载文件已移至：$target" >&2
    if [ -e "$source.aria2" ]; then
        if [ -e "$target.aria2" ]; then
            echo "⚠️ 目标已存在，未移动 $source.aria2：$target.aria2" >&2
        else
            mv "$source.aria2" "$target.aria2"
            echo "📄 续传控制文件已移至：$target.aria2" >&2
        fi
    fi
done
