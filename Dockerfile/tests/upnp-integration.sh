#!/bin/sh
set -eu

standalone_image=${1:-clonewolf/upnp:latest}
aria_image=${2:-clonewolf/aria2ng:latest}
name="upnp-failure-test-$$"

if docker container inspect "$name" >/dev/null 2>&1; then
    echo "Test container already exists: $name" >&2
    exit 1
fi
test_dir=$(mktemp -d)
cleanup() {
    docker rm -f "$name" >/dev/null 2>&1 || true
    rm -rf "$test_dir"
}
trap cleanup EXIT

wait_for_log() {
    expected=$1
    for attempt in $(seq 1 60); do
        if docker logs "$name" 2>&1 | grep -Fq "$expected"; then
            return
        fi
        sleep 1
    done
    docker logs "$name" >&2
    exit 1
}

wait_for_retry() {
    for attempt in $(seq 1 60); do
        count=$(docker logs "$name" 2>&1 | grep -Fc 'UPnP 映射失败：Offline TCP' || true)
        [ "$count" -ge 2 ] && return
        sleep 1
    done
    docker logs "$name" >&2
    exit 1
}

entry='Offline,192.168.1.100,26881,26881,TCP'
docker run -d --name "$name" --network none --restart unless-stopped \
    --tmpfs /config -e "UPNP_LIST=$entry" -e UPNP_DEBUG=false -e UPNP_INTERVAL=1 "$standalone_image" >/dev/null
wait_for_log 'UPnP 映射失败：Offline TCP'
wait_for_retry
test "$(docker inspect -f '{{.State.Running}} {{.RestartCount}}' "$name")" = 'true 0'
if docker logs "$name" 2>&1 | grep -Fq 'No IGD UPnP Device found'; then
    echo "Quiet mode exposed raw upnpc output" >&2
    exit 1
fi
docker rm -f "$name" >/dev/null

mkdir -p "$test_dir/config/upnp"
printf '%s\n' 'UPNP_ENABLED=true' 'Invalid,192.168.1.999,80,8080,TCP' \
    'Offline,192.168.1.100,26881,26881,TCP' > "$test_dir/config/upnp/upnp.conf"
docker run -d --name "$name" --network none --restart unless-stopped \
    --mount "type=bind,source=$test_dir/config,target=/config" \
    -e UPNP_DEBUG=false "$standalone_image" >/dev/null
wait_for_log 'UPnP 映射失败：Offline TCP'
docker logs "$name" 2>&1 | grep -Fq '/config/upnp/upnp.conf:2：IP 地址错误'
docker logs "$name" 2>&1 | grep -Fq '条目：Invalid,192.168.1.999,80,8080,TCP'
test "$(docker inspect -f '{{.State.Running}} {{.RestartCount}}' "$name")" = 'true 0'
docker rm -f "$name" >/dev/null

docker run -d --name "$name" --network none --restart unless-stopped \
    --tmpfs /config --tmpfs /downloads \
    -e "UPNP_LIST=Bad,192.168.1.100,80,8080,HTTP
$entry" -e BT_List_FILE=false -e RPC_SECRET=test -e UPNP_INTERVAL=1 "$aria_image" >/dev/null
wait_for_log 'Aria2 和 AriaNg 已启动并就绪'
wait_for_retry
docker logs "$name" 2>&1 | grep -Fq 'UPNP_LIST:1：协议错误'
docker logs "$name" 2>&1 | grep -Fq 'UPnP 映射失败：Offline TCP'
docker logs "$name" 2>&1 | grep -Fq 'No IGD UPnP Device found'
test "$(docker inspect -f '{{.State.Running}} {{.RestartCount}}' "$name")" = 'true 0'

echo "UPnP container failure checks passed"
