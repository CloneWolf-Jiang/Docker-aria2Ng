#!/bin/sh
set -eu

umask 077
config_dir=${2:-/config/upnp}
config_file=$config_dir/upnp.conf

fail() {
    echo "❌ $*" >&2
    exit 1
}

validate_entry() {
    entry=$1
    if ! printf '%s\n' "$entry" | awk -F, '
        NF != 5 ||
        $1 !~ /^[A-Za-z0-9_. -]+$/ ||
        $2 !~ /^[0-9][0-9.]*$/ ||
        $3 !~ /^[0-9]+$/ ||
        $4 !~ /^[0-9]+$/ ||
        $5 !~ /^(TCP|UDP|ALL)$/ { exit 1 }
        {
            count = split($2, octets, ".")
            if (count != 4) exit 1
            for (i = 1; i <= count; i++) {
                if (octets[i] !~ /^[0-9]+$/) exit 1
                if (octets[i] < 0 || octets[i] > 255) exit 1
            }
            if ($3 < 1 || $3 > 65535 || $4 < 1 || $4 > 65535) exit 1
        }
    '; then
        fail "UPnP 条目格式无效：$entry（格式：别名,IPv4,内部端口,外部端口,TCP|UDP|ALL）"
    fi
}

validate_list() {
    printf '%s\n' "$1" | while IFS= read -r entry || [ -n "$entry" ]; do
        [ -z "$entry" ] || validate_entry "$entry"
    done
}

create_config() {
    mkdir -p "$config_dir"
    if [ ! -f "$config_file" ]; then
        cat > "$config_file" <<'EOF'
# UPnP 配置。设置 UPNP_ENABLED=true 启用；每行添加一条映射。
UPNP_ENABLED=false
# 格式：别名,IPv4,内部端口,外部端口,TCP|UDP|ALL
# 示例（默认 BT 端口 26881，示例 IP 为 192.168.1.100）：
# Aria2-BT-Peer,192.168.1.100,26881,26881,TCP
# Aria2-BT-DHT,192.168.1.100,26881,26881,UDP
EOF
        echo "📄 已创建 UPnP 配置：$config_file"
    fi
}

enable_config() {
    tmp_file=$config_file.tmp.$$
    if ! awk '
        BEGIN { count = 0 }
        /^UPNP_ENABLED=/ {
            count++
            if (count == 1) print "UPNP_ENABLED=true"
            next
        }
        { print }
        END {
            if (count > 1) exit 1
            if (count == 0) print "UPNP_ENABLED=true"
        }
    ' "$config_file" > "$tmp_file"; then
        rm -f "$tmp_file"
        fail "UPnP 配置中 UPNP_ENABLED 出现多次：$config_file"
    fi
    mv "$tmp_file" "$config_file"
}

append_env_entries() {
    printf '%s\n' "$UPNP_LIST" | while IFS= read -r entry || [ -n "$entry" ]; do
        [ -z "$entry" ] && continue
        validate_entry "$entry"
        if ! awk -v candidate="$entry" '$0 == candidate { found = 1 } END { exit !found }' \
            "$config_file"; then
            printf '%s\n' "$entry" >> "$config_file"
        fi
    done
}

map_entry() {
    alias=$1
    ip=$2
    internal_port=$3
    external_port=$4
    protocol=$5

    case "$protocol" in
        ALL)
            map_entry "$alias" "$ip" "$internal_port" "$external_port" TCP
            map_entry "$alias" "$ip" "$internal_port" "$external_port" UDP
            return
            ;;
    esac

    echo "🌐 正在创建 UPnP 映射：$alias $protocol $ip:$internal_port -> $external_port"
    upnpc -e "$alias" -a "$ip" "$internal_port" "$external_port" "$protocol"
}

configure_and_map() {
    create_config

    if [ "${UPNP_LIST+x}" = x ]; then
        validate_list "$UPNP_LIST"
        enable_config
        append_env_entries
    fi

    enabled=$(awk -F= '
        /^UPNP_ENABLED=/ {
            count++
            value = substr($0, index($0, "=") + 1)
        }
        END {
            if (count != 1) exit 1
            print value
        }
    ' "$config_file") || fail "UPnP 配置必须且只能包含一个 UPNP_ENABLED：$config_file"
    case "$enabled" in
        true|false) ;;
        *) fail "UPNP_ENABLED 值无效：$enabled（必须为 true 或 false）" ;;
    esac

    if [ "$enabled" = false ]; then
        echo "⏭️ UPnP 已禁用"
        return
    fi

    found_entry=false
    while IFS= read -r entry || [ -n "$entry" ]; do
        case "$entry" in
            ''|'#'*|UPNP_ENABLED=*) continue ;;
        esac
        validate_entry "$entry"
        found_entry=true
        old_ifs=$IFS
        IFS=,
        set -- $entry
        IFS=$old_ifs
        map_entry "$1" "$2" "$3" "$4" "$5"
    done < "$config_file"

    [ "$found_entry" = true ] || echo "ℹ️ UPnP 已启用，但没有配置映射"
}

case "${1:-setup}" in
    setup)
        configure_and_map
        ;;
    run)
        configure_and_map
        while :; do
            sleep 3600
        done
        ;;
    *)
        fail "未知模式：$1"
        ;;
esac
