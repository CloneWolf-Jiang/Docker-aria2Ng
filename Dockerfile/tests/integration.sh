#!/bin/sh
set -eu

script_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
image=${1:-$(sh "$script_dir/../build.sh" --print-image-name)}
name="aria2ng-integration-$$"
config="$name-config"
downloads="$name-downloads"

if docker container inspect "$name" >/dev/null 2>&1 ||
    docker volume inspect "$config" >/dev/null 2>&1 ||
    docker volume inspect "$downloads" >/dev/null 2>&1; then
    echo "Test resource name already exists: $name" >&2
    exit 1
fi
cleanup() {
    docker rm -f "$name" >/dev/null 2>&1 || true
    docker volume rm "$config" "$downloads" >/dev/null 2>&1 || true
}
trap cleanup EXIT

docker volume create "$config" >/dev/null
docker volume create "$downloads" >/dev/null
start() {
    docker run -d --name "$name" \
        --mount "type=volume,source=$config,target=/config" \
        --mount "type=volume,source=$downloads,target=/downloads" \
        "$@" "$image" >/dev/null
}
ready() {
    port=$1
    scheme=$2
    ready_secret=${3:-}
    for attempt in $(seq 1 60); do
        if [ -z "$ready_secret" ]; then
            ready_secret=$(docker exec "$name" cat /config/Aria2/rpc.secret 2>/dev/null || true)
        fi
        if [ -n "$ready_secret" ]; then
            ready_request=$(docker exec "$name" jq -nc --arg token "token:$ready_secret" \
                '{jsonrpc:"2.0",id:"ready",method:"aria2.getVersion",params:[$token]}' 2>/dev/null || true)
            if [ -n "$ready_request" ] && ready_response=$(docker exec "$name" curl -fkSs --max-time 1 \
                -H 'Content-Type: application/json' --data "$ready_request" \
                "$scheme://127.0.0.1:$port/jsonrpc" 2>/dev/null) &&
                printf '%s' "$ready_response" | docker exec -i "$name" jq -e '.result.version != null' >/dev/null 2>&1 &&
                docker logs "$name" 2>&1 | grep -q 'Aria2 and AriaNg started successfully'; then
                return
            fi
        fi
        if [ "$(docker inspect -f '{{.State.Running}}' "$name")" != true ]; then
            break
        fi
        sleep 1
    done
    docker logs "$name" >&2
    exit 1
}
rpc() {
    docker exec "$name" curl -fsS -H 'Content-Type: application/json' \
        --data "$1" "http://127.0.0.1:$2/jsonrpc"
}

start
ready 6800 http
secret=$(docker exec "$name" cat /config/Aria2/rpc.secret)
test -n "$secret"
docker logs "$name" 2>&1 | grep -Fq "Generated RPC_SECRET: $secret"
docker exec "$name" curl -fsS http://127.0.0.1:6880/ >/dev/null

# Slow a real download so a normal stop must save an unfinished task and its
# .aria2 control file; the source remains available after restarting.
docker exec "$name" dd if=/dev/zero of=/usr/share/ariang/integration.bin bs=1048576 count=4 2>/dev/null
request=$(docker exec "$name" jq -nc --arg token "token:$secret" \
    '{jsonrpc:"2.0",id:"add",method:"aria2.addUri",params:[$token,["http://127.0.0.1:6880/integration.bin"],{"max-download-limit":"512K"}]}')
gid=$(rpc "$request" 6800 | docker exec -i "$name" jq -er '.result')
request=$(docker exec "$name" jq -nc --arg token "token:$secret" --arg gid "$gid" \
    '{jsonrpc:"2.0",id:"status",method:"aria2.tellStatus",params:[$token,$gid]}')
progress=false
for attempt in $(seq 1 30); do
    if docker exec "$name" test -s /downloads/integration.bin.aria2 &&
        rpc "$request" 6800 | docker exec -i "$name" jq -e \
            '.result.completedLength | tonumber >= 1048576' >/dev/null; then
        progress=true
        break
    fi
    sleep 1
done
test "$progress" = true
docker stop -t 20 "$name" >/dev/null
test "$(docker inspect -f '{{.State.ExitCode}}' "$name")" -eq 0
docker start "$name" >/dev/null
ready 6800 http
test "$(docker exec "$name" cat /config/Aria2/rpc.secret)" = "$secret"
test "$(docker logs "$name" 2>&1 | grep -c 'Generated RPC_SECRET:')" -eq 1
rpc "$request" 6800 | docker exec -i "$name" jq -e --arg gid "$gid" \
    '.result.gid == $gid and (.result.status == "active" or .result.status == "waiting") and
    (.result.completedLength | tonumber > 0)' >/dev/null
change=$(docker exec "$name" jq -nc --arg token "token:$secret" --arg gid "$gid" \
    '{jsonrpc:"2.0",id:"change",method:"aria2.changeOption",params:[$token,$gid,{"max-download-limit":"0"}]}')
rpc "$change" 6800 | docker exec -i "$name" jq -e '.result == "OK"' >/dev/null
completed=false
for attempt in $(seq 1 60); do
    status=$(rpc "$request" 6800 | docker exec -i "$name" jq -r '.result.status')
    if [ "$status" = complete ]; then
        completed=true
        break
    fi
    sleep 1
done
test "$completed" = true
docker exec "$name" sh -c \
    'test "$(sha256sum /downloads/integration.bin | cut -d " " -f 1)" = "$(sha256sum /usr/share/ariang/integration.bin | cut -d " " -f 1)"'
docker stop -t 20 "$name" >/dev/null
docker rm "$name" >/dev/null

start
ready 6800 http
test "$(docker exec "$name" cat /config/Aria2/rpc.secret)" = "$secret"
if docker logs "$name" 2>&1 | grep -q 'Generated RPC_SECRET:'; then
    echo "Generated secret was logged again after recreation" >&2
    exit 1
fi
docker stop -t 20 "$name" >/dev/null
docker rm "$name" >/dev/null

custom_secret='secret=#$ " with spaces'
start -e "RPC_SECRET=$custom_secret" -e RPC_PORT=16800 -e LISTEN_PORT=16880 \
    -e BT_PORT=16881 -e BT_DHT_PORT=16882 -e ENABLE_HTTPS=true \
    -e CERT_FILE=/config/missing-cert.pem -e KEY_FILE=/config/missing-key.pem
ready 16800 http "$custom_secret"
docker logs "$name" 2>&1 | grep -Fq 'certificate file not found: /config/missing-cert.pem'
docker logs "$name" 2>&1 | grep -Fq 'private key file not found: /config/missing-key.pem'
docker exec "$name" curl -fsS http://127.0.0.1:16880/ >/dev/null
if docker exec "$name" curl -fsS --max-time 2 http://127.0.0.1:16880/jsonrpc >/dev/null 2>&1; then
    echo "AriaNg web server must not proxy RPC" >&2
    exit 1
fi
request=$(docker exec "$name" jq -nc --arg token "token:$custom_secret" \
    '{jsonrpc:"2.0",id:"options",method:"aria2.getGlobalOption",params:[$token]}')
rpc "$request" 16800 | docker exec -i "$name" jq -e \
    '.result["listen-port"] == "16881" and .result["dht-listen-port"] == "16882"' >/dev/null
docker exec "$name" openssl req -x509 -newkey rsa:2048 -nodes -days 1 \
    -subj /CN=localhost -keyout /config/test-key.pem -out /config/test-cert.pem >/dev/null 2>&1
docker rm -f "$name" >/dev/null

ws_upgrade() {
    docker exec "$name" curl -fkSi --http1.1 --max-time 2 \
        -H 'Connection: Upgrade' -H 'Upgrade: websocket' \
        -H 'Sec-WebSocket-Version: 13' -H 'Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==' \
        "$1" 2>/dev/null || true
}
rpc_options() {
    docker exec "$name" curl -fkSs -H 'Content-Type: application/json' \
        --data "$request" "$1" |
        docker exec -i "$name" jq -e '.result["listen-port"] == "26881"' >/dev/null
}

# ENABLE_HTTPS with a valid certificate secures both the web page and RPC.
start -e "RPC_SECRET=$custom_secret" -e ENABLE_HTTPS=true \
    -e CERT_FILE=/config/test-cert.pem -e KEY_FILE=/config/test-key.pem
ready 6800 https "$custom_secret"
docker exec "$name" curl -fkSs https://127.0.0.1:6880/ >/dev/null
rpc_options https://127.0.0.1:6800/jsonrpc
ws_upgrade https://127.0.0.1:6800/jsonrpc | grep -q '101 Switching Protocols'
if docker exec "$name" curl -fsS --max-time 2 http://127.0.0.1:6800/jsonrpc >/dev/null 2>&1; then
    echo "RPC must not answer plain HTTP when secured" >&2
    exit 1
fi
docker rm -f "$name" >/dev/null

# ENABLE_WSS secures only RPC, leaving the web page on HTTP.
start -e "RPC_SECRET=$custom_secret" -e ENABLE_WSS=true \
    -e CERT_FILE=/config/test-cert.pem -e KEY_FILE=/config/test-key.pem
ready 6800 https "$custom_secret"
docker exec "$name" curl -fsS http://127.0.0.1:6880/ >/dev/null
rpc_options https://127.0.0.1:6800/jsonrpc
ws_upgrade https://127.0.0.1:6800/jsonrpc | grep -q '101 Switching Protocols'
docker rm -f "$name" >/dev/null

# ENABLE_WSS=true with missing files falls back to plain RPC.
start -e "RPC_SECRET=$custom_secret" -e ENABLE_WSS=true \
    -e CERT_FILE=/config/missing-cert.pem -e KEY_FILE=/config/missing-key.pem
ready 6800 http "$custom_secret"
docker logs "$name" 2>&1 | grep -Fq 'certificate file not found: /config/missing-cert.pem'
docker rm -f "$name" >/dev/null

if docker run --name "$name" -e 'RPC_SECRET= secret ' "$image" >/dev/null 2>&1; then
    echo "Expected a whitespace-padded secret to be rejected" >&2
    exit 1
fi
docker logs "$name" 2>&1 | grep -q 'RPC_SECRET must not start or end with whitespace'
echo "Integration checks passed"
