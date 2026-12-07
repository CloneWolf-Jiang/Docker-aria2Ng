#!/bin/sh
set -eu

script_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
test_dir=$(mktemp -d)
trap 'rm -rf "$test_dir"' EXIT

cat > "$test_dir/curl" <<'EOF'
#!/bin/sh
set -eu
count=0
[ ! -f "$CALLS" ] || count=$(cat "$CALLS")
count=$((count + 1))
printf '%s\n' "$count" > "$CALLS"
output=
timeout=
while [ "$#" -gt 0 ]; do
    case "$1" in
        -o) output=$2; shift ;;
        --max-time) timeout=$2; shift ;;
    esac
    shift
done
test "$timeout" = 5
test -n "$output"
printf '%s\n' "$output" >> "$OUTPUTS"
: > "$output"
case "$MODE" in
    fail) exit 1 ;;
    retry) [ "$count" -gt 1 ] || exit 1 ;;
    invalid-then-valid) [ "$count" -gt 1 ] || { printf 'invalid\n' > "$output"; exit 0; } ;;
esac
printf '%s\n' "$CONTENT" > "$output"
EOF
chmod 755 "$test_dir/curl"
export PATH="$test_dir:$PATH" CALLS="$test_dir/calls" OUTPUTS="$test_dir/outputs"
base="$test_dir/best_aria2.txt"
script="$script_dir/../tracker-list.sh"
cp "$script_dir/../best_aria2.txt" "$base"
printf 'stale partial download\n' > "$base.tmp"
export MODE=retry CONTENT='## Trackers
- udp://tracker.example:1234/announce
- [HTTPS tracker](https://other.example/announce)

udp://tracker.example:1234/announce'
result=$(sh "$script" https://example.test/list "$base" 2>"$test_dir/tracker-stderr")
test "$(cat "$CALLS")" = 2
test "$result" = 'https://other.example/announce,udp://tracker.example:1234/announce'
grep -Fq '🔄 正在下载 Tracker 列表（第 1 次尝试）' "$test_dir/tracker-stderr"
grep -Fq '⚠️ Tracker 列表下载失败（第 1 次尝试）' "$test_dir/tracker-stderr"
grep -Fq '✅ Tracker 列表更新成功' "$test_dir/tracker-stderr"
test "$(cat "$base")" = "$result"
test ! -e "$base.tmp"
test "$(sort -u "$OUTPUTS" | wc -l)" -eq 1
test "$(head -n 1 "$OUTPUTS")" = "$base.tmp"

rm "$CALLS"
rm "$OUTPUTS"
MODE=invalid-then-valid
export MODE
result=$(sh "$script" https://example.test/list "$base")
test "$(cat "$CALLS")" = 2
test "$result" = 'https://other.example/announce,udp://tracker.example:1234/announce'
test "$(cat "$base")" = "$result"

rm "$CALLS"
rm "$OUTPUTS"
MODE=success
CONTENT='wss://unsupported.example/announce
http://valid.example/announce
udp://invalid.example:99999/announce'
export MODE CONTENT
result=$(sh "$script" https://example.test/list "$base")
test "$result" = 'http://valid.example/announce'
test "$(cat "$CALLS")" = 1
test "$(cat "$base")" = "$result"

rm "$CALLS"
rm "$OUTPUTS"
MODE=fail
export MODE
printf '%s\n' '# Manually maintained list' '- [Manual tracker](udp://manual.example:999/announce)' > "$base"
original=$(cat "$base")
result=$(sh "$script" https://example.test/list "$base")
test "$(cat "$CALLS")" = 2
test "$result" = 'udp://manual.example:999/announce'
test "$(cat "$base")" = "$original"
test ! -e "$base.tmp"
if sh "$script" https://example.test/list "$test_dir/missing" >/dev/null 2>&1; then
    echo "Expected missing base list to fail" >&2
    exit 1
fi

rm "$CALLS"
rm "$OUTPUTS"
printf '%s\n' '# Manual tracker list' '- udp://first.example:123/announce' \
    'https://second.example/announce, udp://first.example:123/announce' > "$base"
original=$(cat "$base")
printf 'stale interrupted download\n' > "$base.tmp"
result=$(sh "$script" false "$base")
test "$result" = 'https://second.example/announce,udp://first.example:123/announce'
test ! -e "$CALLS"
test ! -e "$base.tmp"
test "$(cat "$base")" = "$original"
if sh "$script" false "$test_dir/missing" >/dev/null 2>&1; then
    echo "Expected missing manual tracker list to fail" >&2
    exit 1
fi
echo "Tracker list checks passed"
