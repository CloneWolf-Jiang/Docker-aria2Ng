#!/bin/sh
set -eu

script_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
upnp_script=$script_dir/../UPnP/upnp.sh
test_dir=$(mktemp -d)
trap 'rm -rf "$test_dir"' EXIT

mkdir "$test_dir/bin"
config_dir=$test_dir/config
cat > "$test_dir/bin/upnpc" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" >> "$UPNPC_CALLS"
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

# Environment entries enable mappings, append once, and expand ALL into both protocols.
UPNP_LIST=$(printf '%s\n%s\n%s' \
    'Aria2-BT-Peer,192.168.1.100,26881,26881,TCP' \
    'Aria2-BT-DHT,192.168.1.100,26881,26881,UDP' \
    'Test-All,192.168.1.100,1234,4321,ALL')
export UPNP_LIST
sh "$upnp_script" setup "$config_dir" > /dev/null
test "$(grep -cFx 'Aria2-BT-Peer,192.168.1.100,26881,26881,TCP' "$config_dir/upnp.conf")" -eq 1
test "$(grep -cFx 'Aria2-BT-DHT,192.168.1.100,26881,26881,UDP' "$config_dir/upnp.conf")" -eq 1
test "$(wc -l < "$UPNPC_CALLS" | tr -d ' ')" -eq 4
grep -Fxq -- '-e Test-All -a 192.168.1.100 1234 4321 TCP' "$UPNPC_CALLS"
grep -Fxq -- '-e Test-All -a 192.168.1.100 1234 4321 UDP' "$UPNPC_CALLS"

# Without UPNP_LIST, the config remains user-managed and is not rewritten.
unset UPNP_LIST
printf '%s\n' \
    'UPNP_ENABLED=true' \
    'Manual,192.168.1.100,80,8080,TCP' > "$config_dir/upnp.conf"
cp "$config_dir/upnp.conf" "$test_dir/upnp.conf.before"
sh "$upnp_script" setup "$config_dir" > /dev/null
cmp "$test_dir/upnp.conf.before" "$config_dir/upnp.conf"
grep -Fxq -- '-e Manual -a 192.168.1.100 80 8080 TCP' "$UPNPC_CALLS"

if UPNP_LIST='Bad,192.168.1.100,80,8080,ALL,EXTRA' \
    sh "$upnp_script" setup "$config_dir" > /dev/null 2>&1; then
    echo "Expected malformed UPnP entries to fail" >&2
    exit 1
fi

echo "UPnP checks passed"
