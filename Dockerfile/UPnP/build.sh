#!/bin/sh
set -eu

IMAGE_NAME=clonewolf/upnp:latest

if [ "${1:-}" = --print-image-name ]; then
    if [ "$#" -ne 1 ]; then
        echo "❌ --print-image-name 不接受其他参数。" >&2
        exit 1
    fi
    printf '%s\n' "$IMAGE_NAME"
    exit 0
fi

if ! command -v docker >/dev/null 2>&1 || ! docker buildx version >/dev/null 2>&1; then
    echo "❌ 构建 UPnP 镜像需要已安装并可用的 Docker Buildx。" >&2
    exit 1
fi

script_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
echo "🚀 正在构建镜像：$IMAGE_NAME" >&2
docker buildx build --pull --no-cache --load -t "$IMAGE_NAME" "$@" "$script_dir"
echo "✅ 镜像构建完成：$IMAGE_NAME" >&2
