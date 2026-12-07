#!/bin/sh
set -eu

case "$0" in
    */download-hook-complete) destination=/downloads/completed ;;
    */download-hook-recycle)
        [ ! -e /run/aria2ng-shutting-down ] || exit 0
        destination=/downloads/recycle
        ;;
    *) echo "Unknown download hook path: $0" >&2; exit 2 ;;
esac

shift 2
for source do
    case "$source" in
        /downloads/*) relative=${source#/downloads/} ;;
        *) echo "Skipping path outside /downloads: $source" >&2; continue ;;
    esac
    case "$relative" in
        completed|completed/*|recycle|recycle/*) continue ;;
    esac
    target="$destination/$relative"
    mkdir -p "$(dirname "$target")"
    if [ -e "$target" ]; then
        echo "Not moving $source; destination already exists: $target" >&2
        continue
    fi
    mv "$source" "$target"
    if [ -e "$source.aria2" ]; then
        if [ -e "$target.aria2" ]; then
            echo "Not moving $source.aria2; destination already exists: $target.aria2" >&2
        else
            mv "$source.aria2" "$target.aria2"
        fi
    fi
done
