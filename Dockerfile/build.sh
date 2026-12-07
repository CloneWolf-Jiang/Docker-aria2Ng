#!/bin/sh
set -eu

IMAGE_NAME=clonewolf/aria2ng:latest

if [ "${1:-}" = --print-image-name ]; then
    if [ "$#" -ne 1 ]; then
        echo "❌ --print-image-name 不接受其他参数。" >&2
        exit 1
    fi
    printf '%s\n' "$IMAGE_NAME"
    exit 0
fi

if ! command -v docker >/dev/null 2>&1; then
    echo "❌ Docker 未安装或不在 PATH 中。" >&2
    exit 1
fi

if ! docker buildx version >/dev/null 2>&1; then
    if [ "$(uname -s)" != Linux ] || [ "$(uname -m)" != x86_64 ]; then
        echo "❌ 自动安装的 Buildx 插件仅支持 Linux amd64。" >&2
        exit 1
    fi
    if [ "$(id -u)" -ne 0 ] || [ "${DOCKER_CONFIG:-${HOME:-}/.docker}" != /root/.docker ]; then
        echo "❌ 请使用 Docker 配置目录为 /root/.docker 的 root 用户安装 Buildx。" >&2
        exit 1
    fi
    if ! command -v curl >/dev/null 2>&1; then
        echo "❌ 安装 Buildx 需要 curl。" >&2
        exit 1
    fi
    plugin=/root/.docker/cli-plugins/docker-buildx
    if [ -e "$plugin" ] || [ -L "$plugin" ]; then
        echo "❌ Buildx 不可用，但插件文件已存在：$plugin；请检查该文件。" >&2
        exit 1
    fi
    echo "📦 正在安装 Docker Buildx 插件" >&2
    mkdir -p /root/.docker/cli-plugins
    curl -fL https://github.com/docker/buildx/releases/download/v0.11.2/buildx-v0.11.2.linux-amd64 \
        -o /root/.docker/cli-plugins/docker-buildx
    chmod 755 /root/.docker/cli-plugins/docker-buildx
    docker buildx version
    echo "✅ Docker Buildx 插件已安装" >&2
fi

script_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
echo "🚀 正在构建镜像：$IMAGE_NAME" >&2
docker buildx build --pull --no-cache --load -t "$IMAGE_NAME" "$@" "$script_dir"
echo "✅ 镜像构建完成：$IMAGE_NAME" >&2
