#!/bin/sh
set -eu

script_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
image=${1:-$(sh "$script_dir/../build.sh" --print-image-name)}
name="aria2ng-integration-$$"
source_name="$name-source"
config="$name-config"
downloads="$name-downloads"

if docker container inspect "$name" >/dev/null 2>&1 ||
    docker container inspect "$source_name" >/dev/null 2>&1 ||
    docker volume inspect "$config" >/dev/null 2>&1 ||
    docker volume inspect "$downloads" >/dev/null 2>&1; then
    echo "Test resource name already exists: $name" >&2
    exit 1
fi
cleanup() {
    docker rm -fv "$source_name" >/dev/null 2>&1 || true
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
        -e BT_List_FILE=false \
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
                docker logs "$name" 2>&1 | grep -q 'Aria2 和 AriaNg 已启动并就绪'; then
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

start -e PEER_ID_PREFIX=-test123 -e PEER_AGENT=TestAgent/1.0
ready 6800 http
docker exec "$name" test -s /config/Aria2/best_aria2.txt
docker exec "$name" test -s /config/upnp/upnp.conf
docker exec "$name" upnpc -h >/dev/null
docker exec "$name" grep -Fxq 'bt-enable-lpd=true' /config/Aria2/aria2.conf
expected_trackers=$(docker exec "$name" /usr/local/bin/tracker-list.sh false \
    /config/Aria2/best_aria2.txt)
docker exec "$name" grep -Fxq "bt-tracker=$expected_trackers" /config/Aria2/aria2.conf
docker exec "$name" test -d /downloads/recycle
docker exec "$name" test -d /downloads/completed
docker exec "$name" grep -Fxq 'continue=true' /config/Aria2/aria2.conf
docker exec "$name" grep -Fxq 'peer-id-prefix=-test123' /config/Aria2/aria2.conf
docker exec "$name" grep -Fxq 'peer-agent=TestAgent/1.0' /config/Aria2/aria2.conf
docker exec "$name" grep -Fxq 'on-download-stop=/usr/local/bin/download-hook-recycle' \
    /config/Aria2/aria2.conf
docker exec "$name" grep -Fxq 'on-download-complete=/usr/local/bin/download-hook-complete' \
    /config/Aria2/aria2.conf
secret=$(docker exec "$name" cat /config/Aria2/rpc.secret)
test -n "$secret"
docker logs "$name" 2>&1 | grep -Fq "已生成 RPC_SECRET：$secret"
docker logs "$name" 2>&1 | grep -Fq '正在准备配置和下载目录'
docker logs "$name" 2>&1 | grep -Fq '已禁用自动更新，使用本地 Tracker 列表'
docker logs "$name" 2>&1 | grep -Fq '正在生成配置：网页 http/6880，RPC http/6800'
docker logs "$name" 2>&1 | grep -Fq '正在等待 RPC 和网页服务就绪'
docker exec "$name" curl -fsS http://127.0.0.1:6880/ >/dev/null

docker exec "$name" sh -c 'printf old > /downloads/recycle/hook-conflict; printf new > /downloads/hook-conflict'
hook_warning=$(docker exec "$name" /usr/local/bin/download-hook-recycle test 1 /downloads/hook-conflict 2>&1)
printf '%s\n' "$hook_warning" | grep -Fq '⚠️ 目标已存在，未移动 /downloads/hook-conflict：/downloads/recycle/hook-conflict'
docker exec "$name" sh -c 'test "$(cat /downloads/recycle/hook-conflict)" = old && test "$(cat /downloads/hook-conflict)" = new'

# With updates disabled, a manually maintained list remains untouched.
docker exec "$name" sh -c 'printf "%s\n" \
    "# manually maintained" \
    "[manual tracker](udp://manual.example:999/announce)" \
    > /config/Aria2/best_aria2.txt'
manual_trackers='udp://manual.example:999/announce'
docker restart "$name" >/dev/null
ready 6800 http
docker exec "$name" grep -Fxq "bt-tracker=$manual_trackers" /config/Aria2/aria2.conf
docker exec "$name" grep -Fxq '[manual tracker](udp://manual.example:999/announce)' \
    /config/Aria2/best_aria2.txt

# A second container downloads a multiline list from the first one's web server.
docker exec "$name" sh -c 'printf "%s\n\n%s\n" \
    "udp://tracker.example:1234/announce" "https://other.example/announce" \
    > /usr/share/ariang/tracker-test.txt'
source_ip=$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' "$name")
test -n "$source_ip"
docker run -d --name "$source_name" --mount type=tmpfs,target=/config \
    --mount type=tmpfs,target=/downloads \
    -e "BT_List_FILE=http://$source_ip:6880/tracker-test.txt" "$image" >/dev/null
source_ready=false
for attempt in $(seq 1 30); do
    if docker logs "$source_name" 2>&1 | grep -q 'Aria2 和 AriaNg 已启动并就绪'; then
        source_ready=true
        break
    fi
    if [ "$(docker inspect -f '{{.State.Running}}' "$source_name")" != true ]; then
        break
    fi
    sleep 1
done
if [ "$source_ready" != true ]; then
    docker logs "$source_name" >&2
    exit 1
fi
docker exec "$source_name" grep -Fxq \
    'bt-tracker=https://other.example/announce,udp://tracker.example:1234/announce' \
    /config/Aria2/aria2.conf
docker exec "$source_name" grep -Fxq \
    'https://other.example/announce,udp://tracker.example:1234/announce' \
    /config/Aria2/best_aria2.txt
docker logs "$source_name" 2>&1 | grep -Fq '🔄 正在下载 Tracker 列表（第 1 次尝试）'
docker logs "$source_name" 2>&1 | grep -Fq '✅ Tracker 列表更新成功'
if docker logs "$source_name" 2>&1 | grep -q '更新失败，使用本地基础 Tracker 列表'; then
    echo "Expected the downloaded tracker list to be used" >&2
    exit 1
fi
docker rm -f "$source_name" >/dev/null

# Removing an active task recycles its partial data and aria2 control file.
docker exec "$name" dd if=/dev/zero of=/usr/share/ariang/recycle-test.bin bs=1048576 count=16 2>/dev/null
recycle_request=$(docker exec "$name" jq -nc --arg token "token:$secret" \
    '{jsonrpc:"2.0",id:"recycle-add",method:"aria2.addUri",params:[$token,["http://127.0.0.1:6880/recycle-test.bin"],{"max-download-limit":"32K"}]}')
recycle_gid=$(rpc "$recycle_request" 6800 | docker exec -i "$name" jq -er '.result')
recycle_request=$(docker exec "$name" jq -nc --arg token "token:$secret" --arg gid "$recycle_gid" \
    '{jsonrpc:"2.0",id:"recycle-remove",method:"aria2.forceRemove",params:[$token,$gid]}')
for attempt in $(seq 1 30); do
    if docker exec "$name" test -f /downloads/recycle-test.bin.aria2; then
        break
    fi
    sleep 1
done
docker exec "$name" test -f /downloads/recycle-test.bin.aria2
rpc "$recycle_request" 6800 | docker exec -i "$name" jq -e --arg gid "$recycle_gid" \
    '.result == $gid' >/dev/null
for attempt in $(seq 1 30); do
    if docker exec "$name" test -s /downloads/recycle/recycle-test.bin; then
        break
    fi
    sleep 1
done
docker exec "$name" test -s /downloads/recycle/recycle-test.bin
docker exec "$name" test -f /downloads/recycle/recycle-test.bin.aria2
for attempt in $(seq 1 30); do
    if docker logs "$name" 2>&1 | grep -Fq '📦 下载文件已移至：/downloads/recycle/recycle-test.bin' &&
        docker logs "$name" 2>&1 | grep -Fq '📄 续传控制文件已移至：/downloads/recycle/recycle-test.bin.aria2'; then
        break
    fi
    sleep 1
done
docker logs "$name" 2>&1 | grep -Fq '📦 下载文件已移至：/downloads/recycle/recycle-test.bin'
docker logs "$name" 2>&1 | grep -Fq '📄 续传控制文件已移至：/downloads/recycle/recycle-test.bin.aria2'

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
test "$(docker logs "$name" 2>&1 | grep -c '已生成 RPC_SECRET：')" -eq 1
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
    'test "$(sha256sum /downloads/completed/integration.bin | cut -d " " -f 1)" = "$(sha256sum /usr/share/ariang/integration.bin | cut -d " " -f 1)"'
for attempt in $(seq 1 30); do
    if docker logs "$name" 2>&1 | grep -Fq '📦 下载文件已移至：/downloads/completed/integration.bin'; then
        break
    fi
    sleep 1
done
docker logs "$name" 2>&1 | grep -Fq '📦 下载文件已移至：/downloads/completed/integration.bin'
docker stop -t 20 "$name" >/dev/null
docker rm "$name" >/dev/null

start
ready 6800 http
test "$(docker exec "$name" cat /config/Aria2/rpc.secret)" = "$secret"
if docker logs "$name" 2>&1 | grep -q '已生成 RPC_SECRET：'; then
    echo "Generated secret was logged again after recreation" >&2
    exit 1
fi
docker exec "$name" touch /downloads/recycle/preserve-me /downloads/completed/preserve-me
docker stop -t 20 "$name" >/dev/null
docker rm "$name" >/dev/null

start -e ENABLE_RECYCLE=false -e ENABLE_COMPLETED=false -e ENABLE_RESUME=false
ready 6800 http
docker exec "$name" test -f /downloads/recycle/preserve-me
docker exec "$name" test -f /downloads/completed/preserve-me
docker exec "$name" grep -Fxq 'continue=false' /config/Aria2/aria2.conf
if docker exec "$name" grep -Eq '^on-download-(stop|complete)=' /config/Aria2/aria2.conf; then
    echo "Disabled download features must not be configured" >&2
    exit 1
fi
docker exec "$name" rm -rf /downloads/recycle /downloads/completed
docker stop -t 20 "$name" >/dev/null
docker rm "$name" >/dev/null

start
ready 6800 http
docker exec "$name" test -d /downloads/recycle
docker exec "$name" test -d /downloads/completed
if docker exec "$name" grep -Eq '^peer-(id-prefix|agent)=' /config/Aria2/aria2.conf; then
    echo "Peer settings must remain unset when their environment variables are omitted" >&2
    exit 1
fi
docker exec "$name" rm /config/Aria2/best_aria2.txt
docker stop -t 20 "$name" >/dev/null
docker rm "$name" >/dev/null

start -e BT_List_FILE=http://127.0.0.1:1/trackers
ready 6800 http
docker exec "$name" test -s /config/Aria2/best_aria2.txt
docker logs "$name" 2>&1 | grep -Fq '⚠️ Tracker 列表下载失败（第 1 次尝试）'
docker logs "$name" 2>&1 | grep -Fq '⚠️ Tracker 列表下载失败（第 2 次尝试）'
docker logs "$name" 2>&1 | grep -q '更新失败，使用本地基础 Tracker 列表'
docker exec "$name" grep -Eq '^bt-tracker=(http|https|udp)://' /config/Aria2/aria2.conf
docker exec "$name" cmp /config/Aria2/best_aria2.txt \
    /usr/share/aria2ng/best_aria2.txt
docker stop -t 20 "$name" >/dev/null
docker rm "$name" >/dev/null

custom_secret='secret=#$ " with spaces'
start -e "RPC_SECRET=$custom_secret" -e RPC_PORT=16800 -e LISTEN_PORT=16880 \
    -e BT_PORT=16881 -e BT_DHT_PORT=16882 -e ENABLE_HTTPS=true \
    -e CERT_FILE=/config/missing-cert.pem -e KEY_FILE=/config/missing-key.pem
ready 16800 http "$custom_secret"
docker logs "$name" 2>&1 | grep -Fq '未找到 TLS 证书文件：/config/missing-cert.pem'
docker logs "$name" 2>&1 | grep -Fq '未找到 TLS 私钥文件：/config/missing-key.pem'
if docker logs "$name" 2>&1 | grep -Fq "$custom_secret"; then
    echo "Explicit RPC secret must not appear in startup logs" >&2
    exit 1
fi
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
docker logs "$name" 2>&1 | grep -Fq '正在生成配置：网页 https/6880，RPC https/6800'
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
docker logs "$name" 2>&1 | grep -Fq '未找到 TLS 证书文件：/config/missing-cert.pem'
docker rm -f "$name" >/dev/null

if docker run --name "$name" -e 'RPC_SECRET= secret ' "$image" >/dev/null 2>&1; then
    echo "Expected a whitespace-padded secret to be rejected" >&2
    exit 1
fi
docker logs "$name" 2>&1 | grep -q 'RPC_SECRET 不能以空白字符开头或结尾'
docker rm "$name" >/dev/null
if docker run --name "$name" -e 'PEER_AGENT=invalid
on-download-complete=/tmp/injected' "$image" >/dev/null 2>&1; then
    echo "Expected a newline in PEER_AGENT to be rejected" >&2
    exit 1
fi
docker logs "$name" 2>&1 | grep -q 'PEER_AGENT 不能包含换行符'
docker rm "$name" >/dev/null
if docker run --name "$name" -e RPC_PORT=invalid "$image" >/dev/null 2>&1; then
    echo "Expected an invalid RPC port to be rejected" >&2
    exit 1
fi
docker logs "$name" 2>&1 | grep -Fq '无效的端口 RPC_PORT：invalid'
echo "Integration checks passed"
