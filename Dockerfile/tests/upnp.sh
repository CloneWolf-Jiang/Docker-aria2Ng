#!/bin/sh
set -eu

script_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
upnp_script=$script_dir/../UPnP/upnp.sh
test_dir=$(mktemp -d)
upnp_pid=
cleanup() {
    if [ -n "$upnp_pid" ]; then
        kill "$upnp_pid" 2>/dev/null || true
        wait "$upnp_pid" 2>/dev/null || true
    fi
    rm -rf "$test_dir"
}
trap cleanup EXIT

mkdir "$test_dir/bin"
config_dir=$test_dir/config
cat > "$test_dir/bin/upnpc" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" >> "$UPNPC_CALLS"
echo 'raw upnpc stdout'
echo 'raw upnpc stderr' >&2
case "$*" in
    *"Fail-First"*|*"Test-All"*) [ "${UPNPC_FAIL:-false}" != true ] || exit 42 ;;
esac
EOF
chmod 755 "$test_dir/bin/upnpc"
export PATH="$test_dir/bin:$PATH"
export UPNPC_CALLS="$test_dir/upnpc-calls"

# New configs are disabled and show the default peer and DHT examples.
sh "$upnp_script" setup "$config_dir" > "$test_dir/disabled-log"
grep -Fxq 'UPNP_ENABLED=false' "$config_dir/upnp.conf"
grep -Fxq '# Aria2-BT-Peer,192.168.1.100,26881,26881,TCP' "$config_dir/upnp.conf"
grep -Fxq '# Aria2-BT-DHT,192.168.1.100,26881,26881,UDP' "$config_dir/upnp.conf"
test ! -e "$UPNPC_CALLS"

# Environment entries enable mappings, update matching ports, append distinct mappings,
# and expand ALL into both protocols.
UPNP_LIST=$(printf '%s\n%s\n%s' \
    'Aria2-BT-Peer,192.168.1.100,26881,26881,TCP' \
    'Aria2-BT-DHT,192.168.1.100,26881,26881,UDP' \
    'Test-All,192.168.1.100,1234,4321,ALL')
export UPNP_LIST
sh "$upnp_script" setup "$config_dir" > /dev/null 2>&1
test "$(grep -cFx 'Aria2-BT-Peer,192.168.1.100,26881,26881,TCP' "$config_dir/upnp.conf")" -eq 1
test "$(grep -cFx 'Aria2-BT-DHT,192.168.1.100,26881,26881,UDP' "$config_dir/upnp.conf")" -eq 1
test "$(wc -l < "$UPNPC_CALLS" | tr -d ' ')" -eq 4
grep -Fxq -- '-e Test-All -a 192.168.1.100 1234 4321 TCP' "$UPNPC_CALLS"
grep -Fxq -- '-e Test-All -a 192.168.1.100 1234 4321 UDP' "$UPNPC_CALLS"

# Matching name, IP, and protocol update ports; another protocol remains independent.
UPNP_LIST=$(printf '%s\n%s' \
    'Aria2-BT-Peer,192.168.1.100,16881,16881,TCP' \
    'Aria2-BT-Peer,192.168.1.100,26881,26881,UDP')
export UPNP_LIST
: > "$UPNPC_CALLS"
sh "$upnp_script" setup "$config_dir" > "$test_dir/update.log" 2>&1
test "$(grep -cFx 'Aria2-BT-Peer,192.168.1.100,16881,16881,TCP' "$config_dir/upnp.conf")" -eq 1
test "$(grep -cFx 'Aria2-BT-Peer,192.168.1.100,26881,26881,UDP' "$config_dir/upnp.conf")" -eq 1
if grep -Fxq 'Aria2-BT-Peer,192.168.1.100,26881,26881,TCP' "$config_dir/upnp.conf"; then
    echo "Expected the matching TCP mapping ports to be updated" >&2
    exit 1
fi
grep -Fq '已更新 UPnP 映射：Aria2-BT-Peer TCP 192.168.1.100 -> 16881:16881' "$test_dir/update.log"
test "$(wc -l < "$UPNPC_CALLS" | tr -d ' ')" -eq 5
grep -Fxq -- '-e Aria2-BT-Peer -a 192.168.1.100 16881 16881 TCP' "$UPNPC_CALLS"
grep -Fxq -- '-e Aria2-BT-Peer -a 192.168.1.100 26881 26881 UDP' "$UPNPC_CALLS"

# Without UPNP_LIST, the config remains user-managed and is not rewritten.
unset UPNP_LIST
printf '%s\n' \
    'UPNP_ENABLED=true' \
    'Manual,192.168.1.100,80,8080,TCP' > "$config_dir/upnp.conf"
cp "$config_dir/upnp.conf" "$test_dir/upnp.conf.before"
sh "$upnp_script" setup "$config_dir" > /dev/null 2>&1
cmp "$test_dir/upnp.conf.before" "$config_dir/upnp.conf"
grep -Fxq -- '-e Manual -a 192.168.1.100 80 8080 TCP' "$UPNPC_CALLS"

# upnpc failures must not stop subsequent entries, including the other ALL protocol.
printf '%s\n' \
    'UPNP_ENABLED=true' \
    'Fail-First,192.168.1.100,80,8080,TCP' \
    'Test-All,192.168.1.100,1234,4321,ALL' \
    'Later,192.168.1.100,443,8443,TCP' > "$config_dir/upnp.conf"
: > "$UPNPC_CALLS"
UPNPC_FAIL=true sh "$upnp_script" setup "$config_dir" > "$test_dir/debug.log" 2>&1
grep -Fq 'raw upnpc stdout' "$test_dir/debug.log"
grep -Fq 'raw upnpc stderr' "$test_dir/debug.log"
grep -Fq 'UPnP 映射失败：Fail-First TCP' "$test_dir/debug.log"
grep -Fq 'UPnP 映射失败：Test-All UDP' "$test_dir/debug.log"
grep -Fq 'UPnP 映射已创建：Later TCP' "$test_dir/debug.log"
test "$(wc -l < "$UPNPC_CALLS" | tr -d ' ')" -eq 4

: > "$UPNPC_CALLS"
UPNPC_FAIL=true UPNP_DEBUG=false sh "$upnp_script" setup "$config_dir" > "$test_dir/quiet.log" 2>&1
if grep -Fq 'raw upnpc' "$test_dir/quiet.log"; then
    echo "Expected quiet mode to suppress raw upnpc output" >&2
    exit 1
fi
grep -Fq 'UPnP 映射失败：Fail-First TCP' "$test_dir/quiet.log"
grep -Fq 'upnpc 退出码：42' "$test_dir/quiet.log"
grep -Fq 'UPnP 映射已创建：Later TCP' "$test_dir/quiet.log"
test "$(wc -l < "$UPNPC_CALLS" | tr -d ' ')" -eq 4

# Invalid entries are reported with their exact source and do not block later mappings.
printf '%s\n' \
    'UPNP_ENABLED=true' \
    'Bad-IP,192.168.1.999,80,8080,TCP' \
    'Bad-Protocol,192.168.1.100,80,8080,HTTP' \
    'Bad-Format,192.168.1.100,80' \
    'Bad-Port,192.168.1.100,0,8080,TCP' \
    ',192.168.1.100,80,8080,TCP' \
    'Bad-External,192.168.1.100,80,65536,TCP' \
    'Valid,192.168.1.100,80,8080,TCP' > "$config_dir/upnp.conf"
: > "$UPNPC_CALLS"
UPNP_DEBUG=invalid sh "$upnp_script" setup "$config_dir" > "$test_dir/invalid.log" 2>&1
grep -Fq 'UPNP_DEBUG 的值无效：invalid' "$test_dir/invalid.log"
grep -Fq "$config_dir/upnp.conf:2：IP 地址错误" "$test_dir/invalid.log"
grep -Fq '条目：Bad-IP,192.168.1.999,80,8080,TCP' "$test_dir/invalid.log"
grep -Fq "$config_dir/upnp.conf:3：协议错误" "$test_dir/invalid.log"
grep -Fq '条目：Bad-Protocol,192.168.1.100,80,8080,HTTP' "$test_dir/invalid.log"
grep -Fq "$config_dir/upnp.conf:4：格式错误" "$test_dir/invalid.log"
grep -Fq "$config_dir/upnp.conf:5：内部端口错误" "$test_dir/invalid.log"
grep -Fq "$config_dir/upnp.conf:6：别名错误" "$test_dir/invalid.log"
grep -Fq "$config_dir/upnp.conf:7：外部端口错误" "$test_dir/invalid.log"
test "$(wc -l < "$UPNPC_CALLS" | tr -d ' ')" -eq 1
grep -Fxq -- '-e Valid -a 192.168.1.100 80 8080 TCP' "$UPNPC_CALLS"

# Invalid environment entries are skipped; valid entries are appended and mapped.
printf '%s\n' 'UPNP_ENABLED=false' > "$config_dir/upnp.conf"
UPNP_LIST=$(printf '%s\n%s\n%s' \
    'Bad,192.168.1.100,80,8080,ALL,EXTRA' \
    'Bad-IP,192..1.1,80,8080,TCP' \
    'Good,192.168.1.100,80,8080,UDP')
export UPNP_LIST
: > "$UPNPC_CALLS"
sh "$upnp_script" setup "$config_dir" > "$test_dir/env.log" 2>&1
grep -Fq 'UPNP_LIST:1：格式错误' "$test_dir/env.log"
grep -Fq 'UPNP_LIST:2：IP 地址错误' "$test_dir/env.log"
grep -Fq '条目：Bad-IP,192..1.1,80,8080,TCP' "$test_dir/env.log"
grep -Fxq 'UPNP_ENABLED=true' "$config_dir/upnp.conf"
test "$(wc -l < "$UPNPC_CALLS" | tr -d ' ')" -eq 1
grep -Fxq -- '-e Good -a 192.168.1.100 80 8080 UDP' "$UPNPC_CALLS"
unset UPNP_LIST

# An invalid or ambiguous enable flag safely skips all mapping.
printf '%s\n' 'UPNP_ENABLED=maybe' 'Valid,192.168.1.100,80,8080,TCP' > "$config_dir/upnp.conf"
: > "$UPNPC_CALLS"
sh "$upnp_script" setup "$config_dir" > "$test_dir/flag.log" 2>&1
grep -Fq "$config_dir/upnp.conf:1：启用状态错误" "$test_dir/flag.log"
grep -Fq '内容：UPNP_ENABLED=maybe' "$test_dir/flag.log"
test ! -s "$UPNPC_CALLS"
printf '%s\n' 'Valid,192.168.1.100,80,8080,TCP' > "$config_dir/upnp.conf"
sh "$upnp_script" setup "$config_dir" > "$test_dir/missing.log" 2>&1
grep -Fq '必须且只能包含一个 UPNP_ENABLED' "$test_dir/missing.log"
test ! -s "$UPNPC_CALLS"
printf '%s\n' 'UPNP_ENABLED=true' 'UPNP_ENABLED=false' > "$config_dir/upnp.conf"
sh "$upnp_script" setup "$config_dir" > "$test_dir/duplicate.log" 2>&1
grep -Fq "$config_dir/upnp.conf:2：UPNP_ENABLED 重复；内容：UPNP_ENABLED=false" "$test_dir/duplicate.log"
test ! -s "$UPNPC_CALLS"
UPNP_LIST='Valid,192.168.1.100,80,8080,TCP' \
    sh "$upnp_script" setup "$config_dir" > "$test_dir/duplicate-env.log" 2>&1
grep -Fq "$config_dir/upnp.conf:2：UPNP_ENABLED 重复；内容：UPNP_ENABLED=false" "$test_dir/duplicate-env.log"
test ! -s "$UPNPC_CALLS"

touch "$test_dir/not-a-directory"
sh "$upnp_script" setup "$test_dir/not-a-directory/config" > "$test_dir/filesystem.log" 2>&1
grep -Fq '无法创建 UPnP 配置目录' "$test_dir/filesystem.log"

# Run mode maps immediately, retries failures, and reads the current configuration.
printf '%s\n' 'UPNP_ENABLED=true' 'Fail-First,192.168.1.100,80,8080,TCP' > "$config_dir/upnp.conf"
: > "$UPNPC_CALLS"
UPNP_INTERVAL=1 UPNPC_FAIL=true UPNP_DEBUG=false sh "$upnp_script" run "$config_dir" > "$test_dir/run.log" 2>&1 &
upnp_pid=$!
for attempt in $(seq 1 100); do
    [ "$(wc -l < "$UPNPC_CALLS")" -ge 2 ] && grep -Fq 'UPnP 映射失败：Fail-First TCP' "$test_dir/run.log" && break
    sleep 0.05
done
test "$(wc -l < "$UPNPC_CALLS")" -ge 2
grep -Fq 'UPnP 映射失败：Fail-First TCP' "$test_dir/run.log"
printf '%s\n' 'UPNP_ENABLED=true' 'Updated,192.168.1.100,443,8443,TCP' > "$config_dir/upnp.conf"
for attempt in $(seq 1 100); do
    grep -Fq -- '-e Updated -a 192.168.1.100 443 8443 TCP' "$UPNPC_CALLS" && break
    sleep 0.05
done
grep -Fq -- '-e Updated -a 192.168.1.100 443 8443 TCP' "$UPNPC_CALLS"
kill "$upnp_pid"
wait "$upnp_pid"
upnp_pid=

# Refresh mode waits before mapping, using the default or validated interval.
cat > "$test_dir/bin/sleep" <<'EOF'
#!/bin/sh
printf '%s\n' "$1" > "$SLEEP_CALL"
exec /bin/sleep 30
EOF
chmod 755 "$test_dir/bin/sleep"
export SLEEP_CALL="$test_dir/sleep-call"
for interval in default 7 2147483647 '' 0 -1 2147483648; do
    rm -f "$SLEEP_CALL"
    : > "$UPNPC_CALLS"
    if [ "$interval" = default ]; then
        env -u UPNP_INTERVAL sh "$upnp_script" refresh "$config_dir" > "$test_dir/interval.log" 2>&1 &
    else
        UPNP_INTERVAL=$interval sh "$upnp_script" refresh "$config_dir" > "$test_dir/interval.log" 2>&1 &
    fi
    upnp_pid=$!
    for attempt in $(seq 1 100); do
        [ -s "$SLEEP_CALL" ] && break
        /bin/sleep 0.05
    done
    case "$interval" in
        7|2147483647) grep -Fxq "$interval" "$SLEEP_CALL" ;;
        default) grep -Fxq 600 "$SLEEP_CALL" ;;
        *)
            grep -Fxq 600 "$SLEEP_CALL"
            grep -Fq 'UPNP_INTERVAL 的值无效' "$test_dir/interval.log"
            ;;
    esac
    test ! -s "$UPNPC_CALLS"
    kill "$upnp_pid"
    wait "$upnp_pid"
    upnp_pid=
done

echo "UPnP checks passed"
