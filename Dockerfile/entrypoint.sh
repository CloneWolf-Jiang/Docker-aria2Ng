#!/bin/sh
set -eu

RPC_PORT=${RPC_PORT:-6800}
LISTEN_PORT=${LISTEN_PORT:-6880}
BT_PORT=${BT_PORT:-26881}
BT_DHT_PORT=${BT_DHT_PORT:-26881}
PEER_ID_PREFIX=${PEER_ID_PREFIX:-}
PEER_AGENT=${PEER_AGENT:-}
BT_List_FILE=${BT_List_FILE:-https://cf.trackerslist.com/best_aria2.txt}
ENABLE_HTTPS=${ENABLE_HTTPS:-false}
ENABLE_WSS=${ENABLE_WSS:-false}
ENABLE_RECYCLE=${ENABLE_RECYCLE:-true}
ENABLE_COMPLETED=${ENABLE_COMPLETED:-true}
ENABLE_RESUME=${ENABLE_RESUME:-true}
CERT_FILE=${CERT_FILE:-}
KEY_FILE=${KEY_FILE:-}
case "$CERT_FILE" in /*|'') ;; *) CERT_FILE="$PWD/$CERT_FILE" ;; esac
case "$KEY_FILE" in /*|'') ;; *) KEY_FILE="$PWD/$KEY_FILE" ;; esac

echo "🚀 正在初始化 Aria2 和 AriaNg"
for name in RPC_PORT LISTEN_PORT BT_PORT BT_DHT_PORT; do
    case "$name" in
        RPC_PORT) value=$RPC_PORT ;;
        LISTEN_PORT) value=$LISTEN_PORT ;;
        BT_PORT) value=$BT_PORT ;;
        BT_DHT_PORT) value=$BT_DHT_PORT ;;
    esac
    case "$value" in
        ''|*[!0-9]*) echo "❌ 无效的端口 $name：$value" >&2; exit 1 ;;
    esac
    if [ "$value" -lt 1 ] || [ "$value" -gt 65535 ]; then
        echo "❌ 无效的端口 $name：$value" >&2
        exit 1
    fi
done
case "$ENABLE_HTTPS" in
    true|false) ;;
    *) echo "❌ ENABLE_HTTPS 的值无效：$ENABLE_HTTPS（必须为 true 或 false）" >&2; exit 1 ;;
esac
case "$ENABLE_WSS" in
    true|false) ;;
    *) echo "❌ ENABLE_WSS 的值无效：$ENABLE_WSS（必须为 true 或 false）" >&2; exit 1 ;;
esac
for name in ENABLE_RECYCLE ENABLE_COMPLETED ENABLE_RESUME; do
    case "$name" in
        ENABLE_RECYCLE) value=$ENABLE_RECYCLE ;;
        ENABLE_COMPLETED) value=$ENABLE_COMPLETED ;;
        ENABLE_RESUME) value=$ENABLE_RESUME ;;
    esac
    case "$value" in
        true|false) ;;
        *) echo "❌ $name 的值无效：$value（必须为 true 或 false）" >&2; exit 1 ;;
    esac
done
cr=$(printf '\r')
for name in PEER_ID_PREFIX PEER_AGENT; do
    case "$name" in
        PEER_ID_PREFIX) value=$PEER_ID_PREFIX ;;
        PEER_AGENT) value=$PEER_AGENT ;;
    esac
    case "$value" in
        *'
'*|*"$cr"*) echo "❌ $name 不能包含换行符" >&2; exit 1 ;;
    esac
done

umask 077
echo "📁 正在准备配置和下载目录"
mkdir -p /config/Aria2 /config/AriaNg /downloads
if [ ! -f /config/Aria2/best_aria2.txt ]; then
    cp /usr/share/aria2ng/best_aria2.txt /config/Aria2/best_aria2.txt
    echo "📋 已创建基础 Tracker 列表"
fi
echo "🔄 正在准备 Tracker 列表"
bt_trackers=$(/usr/local/bin/tracker-list.sh "$BT_List_FILE" /config/Aria2/best_aria2.txt)
/usr/local/bin/upnp.sh setup
[ "$ENABLE_RECYCLE" != true ] || mkdir -p /downloads/recycle
[ "$ENABLE_COMPLETED" != true ] || mkdir -p /downloads/completed
secret_file=/config/Aria2/rpc.secret
secret_marker=/config/Aria2/rpc.secret.logged
generated_secret=false
if [ -z "${RPC_SECRET:-}" ]; then
    if [ ! -s "$secret_file" ]; then
        openssl rand -hex 32 > "$secret_file"
        rm -f "$secret_marker"
    fi
    chmod 600 "$secret_file"
    RPC_SECRET=$(cat "$secret_file")
    generated_secret=true
fi
case "$RPC_SECRET" in
    *'
'*|*"$cr"*) echo "❌ RPC_SECRET 不能包含换行符" >&2; exit 1 ;;
esac
trimmed_secret=$(printf '%s' "$RPC_SECRET" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')
if [ "$RPC_SECRET" != "$trimmed_secret" ]; then
    echo "❌ RPC_SECRET 不能以空白字符开头或结尾（Aria2 会裁剪配置值）" >&2
    exit 1
fi

cert_valid=false
if [ "$ENABLE_HTTPS" = true ] || [ "$ENABLE_WSS" = true ]; then
    missing=false
    if [ -z "$CERT_FILE" ] || [ ! -f "$CERT_FILE" ]; then
        echo "⚠️ 未找到 TLS 证书文件：${CERT_FILE:-<未设置>}；回退到 HTTP/WS" >&2
        missing=true
    fi
    if [ -z "$KEY_FILE" ] || [ ! -f "$KEY_FILE" ]; then
        echo "⚠️ 未找到 TLS 私钥文件：${KEY_FILE:-<未设置>}；回退到 HTTP/WS" >&2
        missing=true
    fi
    if [ "$missing" = false ]; then
        case "$CERT_FILE$KEY_FILE" in
            *'
'*|*"$cr"*) echo "❌ 证书路径不能包含换行符" >&2; exit 1 ;;
        esac
        cert_valid=true
    fi
fi

# 网页启用 HTTPS 时同时加密 RPC；ENABLE_WSS 仅加密 RPC。
web_tls=false
rpc_tls=false
[ "$cert_valid" = true ] && [ "$ENABLE_HTTPS" = true ] && web_tls=true
if [ "$web_tls" = true ] || { [ "$cert_valid" = true ] && [ "$ENABLE_WSS" = true ]; }; then
    rpc_tls=true
fi

tls_config=
if [ "$web_tls" = true ]; then
    cert_escaped=$(printf '%s' "$CERT_FILE" | sed 's/\\/\\\\/g; s/"/\\"/g; s/\$/\\$/g')
    key_escaped=$(printf '%s' "$KEY_FILE" | sed 's/\\/\\\\/g; s/"/\\"/g; s/\$/\\$/g')
    tls_config="ssl_certificate \"$cert_escaped\"; ssl_certificate_key \"$key_escaped\";"
fi

listen_options=
web_scheme=http
rpc_scheme=http
aria_tls=
if [ "$web_tls" = true ]; then
    listen_options=ssl
    web_scheme=https
fi
if [ "$rpc_tls" = true ]; then
    rpc_scheme=https
    aria_tls="rpc-secure=true
rpc-certificate=$CERT_FILE
rpc-private-key=$KEY_FILE"
fi
peer_id_config=
peer_agent_config=
[ -z "$PEER_ID_PREFIX" ] || peer_id_config="peer-id-prefix=$PEER_ID_PREFIX"
[ -z "$PEER_AGENT" ] || peer_agent_config="peer-agent=$PEER_AGENT"
echo "⚙️ 正在生成配置：网页 $web_scheme/$LISTEN_PORT，RPC $rpc_scheme/$RPC_PORT"
touch /config/Aria2/session
rm -f /run/aria2ng-shutting-down
download_hooks=
if [ "$ENABLE_COMPLETED" = true ]; then
download_hooks="$download_hooks
on-download-complete=/usr/local/bin/download-hook-complete"
fi
if [ "$ENABLE_RECYCLE" = true ]; then
download_hooks="$download_hooks
on-download-stop=/usr/local/bin/download-hook-recycle"
fi
cat > /config/Aria2/aria2.conf <<EOF
dir=/downloads
enable-rpc=true
rpc-listen-all=true
rpc-listen-port=$RPC_PORT
rpc-secret=$RPC_SECRET
continue=$ENABLE_RESUME
input-file=/config/Aria2/session
save-session=/config/Aria2/session
save-session-interval=30
listen-port=$BT_PORT
dht-listen-port=$BT_DHT_PORT
bt-enable-lpd=true
dht-file-path=/config/Aria2/dht.dat
dht-file-path6=/config/Aria2/dht6.dat
bt-tracker=$bt_trackers
$peer_id_config
$peer_agent_config
$aria_tls
$download_hooks
EOF
chmod 600 /config/Aria2/aria2.conf

cat > /config/AriaNg/nginx.conf <<EOF
pid /run/nginx.pid;
error_log /dev/stderr warn;
events { worker_connections 1024; }
http {
    include /etc/nginx/mime.types;
    access_log /dev/stdout;
    server {
        listen $LISTEN_PORT $listen_options;
        $tls_config
        root /usr/share/ariang;
        index index.html;
    }
}
EOF

nginx -t -c /config/AriaNg/nginx.conf
aria_pid=
nginx_pid=
upnp_pid=
cleanup() {
    trap - TERM INT
    if [ -n "$nginx_pid" ] || [ -n "$aria_pid" ]; then
        echo "🛑 正在停止 Aria2 和 AriaNg"
    fi
    touch /run/aria2ng-shutting-down
    [ -z "$nginx_pid" ] || kill -TERM "$nginx_pid" 2>/dev/null || true
    [ -z "$aria_pid" ] || kill -TERM "$aria_pid" 2>/dev/null || true
    [ -z "$upnp_pid" ] || kill -TERM "$upnp_pid" 2>/dev/null || true
    [ -z "$nginx_pid" ] || wait "$nginx_pid" 2>/dev/null || true
    [ -z "$aria_pid" ] || wait "$aria_pid" 2>/dev/null || true
    [ -z "$upnp_pid" ] || wait "$upnp_pid" 2>/dev/null || true
}
trap 'exit 0' TERM INT
trap cleanup EXIT

/usr/local/bin/upnp.sh refresh &
upnp_pid=$!
echo "▶️ 正在启动 Aria2 和 AriaNg"
aria2c --conf-path=/config/Aria2/aria2.conf &
aria_pid=$!
nginx -c /config/AriaNg/nginx.conf -g 'daemon off;' &
nginx_pid=$!

request=$(jq -nc --arg secret "token:$RPC_SECRET" \
    '{jsonrpc:"2.0",id:"startup",method:"aria2.getVersion",params:[$secret]}')
echo "⏳ 正在等待 RPC 和网页服务就绪"
ready=false
for attempt in $(seq 1 30); do
    if ! kill -0 "$aria_pid" 2>/dev/null || ! kill -0 "$nginx_pid" 2>/dev/null; then
        echo "❌ Aria2 或 AriaNg 网页服务在启动期间退出" >&2
        exit 1
    fi
    if response=$(curl -fsSk --max-time 1 -H 'Content-Type: application/json' \
        --data "$request" "$rpc_scheme://127.0.0.1:$RPC_PORT/jsonrpc" 2>/dev/null) &&
        printf '%s' "$response" | jq -e '.id == "startup" and .result.version != null' >/dev/null &&
        curl -fsSk --max-time 1 -o /dev/null "$web_scheme://127.0.0.1:$LISTEN_PORT/" 2>/dev/null; then
        ready=true
        break
    fi
    sleep 1
done
if [ "$ready" != true ]; then
    echo "❌ RPC 或网页服务未能在规定时间内就绪" >&2
    exit 1
fi
if [ "$generated_secret" = true ] && [ ! -f "$secret_marker" ]; then
    echo "🔑 已生成 RPC_SECRET：$RPC_SECRET"
    touch "$secret_marker"
fi
echo "✅ Aria2 和 AriaNg 已启动并就绪"
while kill -0 "$aria_pid" 2>/dev/null && kill -0 "$nginx_pid" 2>/dev/null; do
    sleep 1
done
echo "❌ Aria2 或 AriaNg 网页服务意外退出" >&2
exit 1
