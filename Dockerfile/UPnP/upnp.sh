#!/bin/sh
set -eu

umask 077
config_dir=${2:-/config/upnp}
config_file=$config_dir/upnp.conf
UPNP_DEBUG=${UPNP_DEBUG-true}

fail() {
    echo "❌ $*" >&2
    exit 1
}

case "$UPNP_DEBUG" in
    true|false) ;;
    *)
        echo "⚠️ UPNP_DEBUG 的值无效：$UPNP_DEBUG（必须为 true 或 false）；使用 true" >&2
        UPNP_DEBUG=true
        ;;
esac

validate_entry() {
    entry=$1
    location=$2
    if ! reason=$(printf '%s\n' "$entry" | awk -F, '
        {
            if (NF != 5) { print "格式错误：必须包含 5 个逗号分隔的字段"; exit }
            if ($1 !~ /^[A-Za-z0-9_. -]+$/ || $1 !~ /[^ ]/) {
                print "别名错误：不能为空，仅支持字母、数字、空格、点、下划线和连字符"; exit
            }
            count = split($2, octets, ".")
            if (count != 4) { print "IP 地址错误：必须为有效的 IPv4 地址"; exit }
            for (i = 1; i <= count; i++) {
                if (octets[i] !~ /^[0-9]+$/ || length(octets[i]) > 3 || octets[i] > 255) {
                    print "IP 地址错误：必须为有效的 IPv4 地址"; exit
                }
            }
            if ($3 !~ /^[0-9]+$/ || $3 < 1 || $3 > 65535) {
                print "内部端口错误：必须为 1 到 65535 的整数"; exit
            }
            if ($4 !~ /^[0-9]+$/ || $4 < 1 || $4 > 65535) {
                print "外部端口错误：必须为 1 到 65535 的整数"; exit
            }
            if ($5 !~ /^(TCP|UDP|ALL)$/) {
                print "协议错误：必须为 TCP、UDP 或 ALL"; exit
            }
        }
    '); then
        reason="未知错误：无法校验条目"
    fi
    if [ -n "$reason" ]; then
        echo "⚠️ $location：$reason；条目：$entry" >&2
        return 1
    fi
}

create_config() {
    if ! mkdir -p "$config_dir"; then
        echo "❌ 无法创建 UPnP 配置目录：$config_dir；跳过 UPnP" >&2
        return 1
    fi
    if [ ! -f "$config_file" ]; then
        if ! cat > "$config_file" <<'EOF'
# UPnP 配置。设置 UPNP_ENABLED=true 启用；每行添加一条映射。
UPNP_ENABLED=false
# 格式：别名,IPv4,内部端口,外部端口,TCP|UDP|ALL
# 示例（默认 BT 端口 26881，示例 IP 为 192.168.1.100）：
# Aria2-BT-Peer,192.168.1.100,26881,26881,TCP
# Aria2-BT-DHT,192.168.1.100,26881,26881,UDP
EOF
        then
            echo "❌ 无法创建 UPnP 配置文件：$config_file；跳过 UPnP" >&2
            return 1
        fi
        echo "📄 已创建 UPnP 配置：$config_file"
    fi
    if [ ! -r "$config_file" ]; then
        echo "❌ 无法读取 UPnP 配置文件：$config_file；跳过 UPnP" >&2
        return 1
    fi
}

enable_config() {
    tmp_file=$config_file.tmp.$$
    if ! awk '
        BEGIN { count = 0 }
        /^UPNP_ENABLED=/ {
            count++
            if (count > 1)
                print "⚠️ " FILENAME ":" FNR "：UPNP_ENABLED 重复；内容：" $0 > "/dev/stderr"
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
        echo "❌ 无法启用 UPnP 配置：$config_file；请检查重复开关及文件读写权限" >&2
        return 1
    fi
    if ! mv "$tmp_file" "$config_file"; then
        rm -f "$tmp_file"
        echo "❌ 无法更新 UPnP 配置：$config_file；跳过 UPnP" >&2
        return 1
    fi
}

append_env_entries() {
    env_line=0
    printf '%s\n' "$UPNP_LIST" | while IFS= read -r entry || [ -n "$entry" ]; do
        env_line=$((env_line + 1))
        [ -z "$entry" ] && continue
        if ! validate_entry "$entry" "UPNP_LIST:$env_line"; then
            continue
        fi
        old_ifs=$IFS
        IFS=,
        set -- $entry
        IFS=$old_ifs
        alias=$1
        ip=$2
        internal_port=$3
        external_port=$4
        protocol=$5
        if ! match_info=$(awk -F, -v alias="$alias" -v ip="$ip" -v protocol="$protocol" \
            -v internal_port="$internal_port" -v external_port="$external_port" '
            $1 == alias && $2 == ip && $5 == protocol {
                count++
                if ($3 != internal_port || $4 != external_port) changes++
            }
            END { print count+0, changes+0 }
        ' "$config_file"); then
            echo "❌ 无法读取 UPnP 配置：$config_file；跳过 UPnP" >&2
            return 1
        fi
        set -- $match_info
        matches=$1
        changes=$2
        if [ "$matches" -gt 0 ] && [ "$changes" -gt 0 ]; then
            tmp_file=$config_file.tmp.$$
            if ! awk -F, -v OFS=, -v alias="$alias" -v ip="$ip" -v protocol="$protocol" \
                -v internal_port="$internal_port" -v external_port="$external_port" '
                $1 == alias && $2 == ip && $5 == protocol {
                    $3 = internal_port
                    $4 = external_port
                }
                { print }
            ' "$config_file" > "$tmp_file"; then
                rm -f "$tmp_file"
                echo "❌ 无法更新 UPnP 配置：$config_file；条目：$entry" >&2
                return 1
            fi
            if ! mv "$tmp_file" "$config_file"; then
                rm -f "$tmp_file"
                echo "❌ 无法更新 UPnP 配置：$config_file；条目：$entry" >&2
                return 1
            fi
            echo "🔄 已更新 UPnP 映射：$alias $protocol $ip -> $internal_port:$external_port"
        elif [ "$matches" -eq 0 ]; then
            if ! printf '%s\n' "$entry" >> "$config_file"; then
                echo "❌ 无法追加 UPNP_LIST:$env_line 到 $config_file；条目：$entry" >&2
                return 1
            fi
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
    status=0
    if [ "$UPNP_DEBUG" = true ]; then
        upnpc -e "$alias" -a "$ip" "$internal_port" "$external_port" "$protocol" || status=$?
    else
        upnpc -e "$alias" -a "$ip" "$internal_port" "$external_port" "$protocol" \
            >/dev/null 2>&1 || status=$?
    fi
    if [ "$status" -eq 0 ]; then
        echo "✅ UPnP 映射已创建：$alias $protocol $ip:$internal_port -> $external_port"
    else
        echo "⚠️ UPnP 映射失败：$alias $protocol $ip:$internal_port -> $external_port（upnpc 退出码：$status）；$config_file:$line_num，条目：$entry；继续处理" >&2
    fi
}

configure_and_map() {
    create_config || return 0

    if [ "${UPNP_LIST+x}" = x ]; then
        enable_config || return 0
        append_env_entries || return 0
    fi

    if ! enabled=$(awk -F= '
        /^UPNP_ENABLED=/ {
            count++
            if (count > 1)
                print "⚠️ " FILENAME ":" FNR "：UPNP_ENABLED 重复；内容：" $0 > "/dev/stderr"
            value = substr($0, index($0, "=") + 1)
        }
        END {
            if (count != 1) exit 1
            print value
        }
    ' "$config_file"); then
        echo "❌ 无法读取 UPnP 启用状态：$config_file 必须且只能包含一个 UPNP_ENABLED；跳过 UPnP" >&2
        return 0
    fi
    case "$enabled" in
        true|false) ;;
        *)
            awk '/^UPNP_ENABLED=/ { print "⚠️ " FILENAME ":" FNR "：启用状态错误，必须为 true 或 false；内容：" $0 > "/dev/stderr" }' "$config_file"
            echo "❌ UPnP 启用状态无效；跳过 UPnP" >&2
            return 0
            ;;
    esac

    if [ "$enabled" = false ]; then
        echo "⏭️ UPnP 已禁用"
        return
    fi

    found_entry=false
    line_num=0
    while IFS= read -r entry || [ -n "$entry" ]; do
        line_num=$((line_num + 1))
        case "$entry" in
            ''|'#'*|UPNP_ENABLED=*) continue ;;
        esac
        if ! validate_entry "$entry" "$config_file:$line_num"; then
            continue
        fi
        found_entry=true
        old_ifs=$IFS
        IFS=,
        set -- $entry
        IFS=$old_ifs
        map_entry "$1" "$2" "$3" "$4" "$5"
    done < "$config_file"

    [ "$found_entry" = true ] || echo "ℹ️ UPnP 已启用，但没有配置映射"
}

refresh_loop() {
    UPNP_INTERVAL=${UPNP_INTERVAL-600}
    case "$UPNP_INTERVAL" in
        ''|*[!0-9]*) valid_interval=false ;;
        *)
            if awk -v interval="$UPNP_INTERVAL" 'BEGIN { exit !(interval + 0 >= 1 && interval + 0 <= 2147483647) }'; then
                valid_interval=true
            else
                valid_interval=false
            fi
            ;;
    esac
    if [ "$valid_interval" = false ]; then
        echo "⚠️ UPNP_INTERVAL 的值无效：$UPNP_INTERVAL（必须为 1 到 2147483647 的整数秒）；使用 600 秒" >&2
        UPNP_INTERVAL=600
    fi

    sleep_pid=
    trap 'if [ -n "$sleep_pid" ]; then kill "$sleep_pid" 2>/dev/null || true; wait "$sleep_pid" 2>/dev/null || true; fi; exit 0' TERM INT
    while :; do
        sleep "$UPNP_INTERVAL" &
        sleep_pid=$!
        wait "$sleep_pid"
        sleep_pid=
        configure_and_map
    done
}

case "${1:-setup}" in
    setup)
        configure_and_map
        ;;
    run)
        configure_and_map
        refresh_loop
        ;;
    refresh)
        refresh_loop
        ;;
    *)
        fail "未知模式：$1"
        ;;
esac
