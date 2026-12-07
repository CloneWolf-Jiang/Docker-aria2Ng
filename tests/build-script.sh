#!/bin/sh
set -eu

script_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
test_dir=$(mktemp -d)
trap 'rm -rf "$test_dir"' EXIT

cat > "$test_dir/docker" <<'EOF'
#!/bin/sh
if [ "$1" = buildx ] && [ "$2" = version ]; then
    exit 0
fi
printf '%s\n' "$@" > "$DOCKER_ARGS"
EOF
chmod 755 "$test_dir/docker"

export DOCKER_ARGS="$test_dir/docker-args"
export PATH="$test_dir:$PATH"
image=$(sh "$script_dir/../build.sh" --print-image-name)
test -n "$image"
test ! -e "$DOCKER_ARGS"
if sh "$script_dir/../build.sh" --print-image-name --progress=plain >/dev/null 2>&1; then
    echo "Expected --print-image-name to reject additional arguments" >&2
    exit 1
fi
(cd "$test_dir" && sh "$script_dir/../build.sh" --progress=plain)
expected=$(printf 'buildx\nbuild\n--pull\n--no-cache\n--load\n-t\n%s\n--progress=plain\n%s\n' \
    "$image" "$(CDPATH= cd -- "$script_dir/.." && pwd)")
actual=$(cat "$DOCKER_ARGS")
test "$actual" = "$expected"
echo "Build script checks passed"
