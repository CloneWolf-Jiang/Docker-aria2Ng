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
[ "${BUILD_FAIL:-false}" != true ]
EOF
chmod 755 "$test_dir/docker"

export DOCKER_ARGS="$test_dir/docker-args"
export PATH="$test_dir:$PATH"
image=$(sh "$script_dir/../build.sh" --print-image-name 2>"$test_dir/image-stderr")
test -n "$image"
test ! -s "$test_dir/image-stderr"
test ! -e "$DOCKER_ARGS"
if sh "$script_dir/../build.sh" --print-image-name --progress=plain >/dev/null 2>&1; then
    echo "Expected --print-image-name to reject additional arguments" >&2
    exit 1
fi
(cd "$test_dir" && sh "$script_dir/../build.sh" --progress=plain 2>"$test_dir/build-stderr")
grep -Fq "🚀 正在构建镜像：$image" "$test_dir/build-stderr"
grep -Fq "✅ 镜像构建完成：$image" "$test_dir/build-stderr"
expected=$(printf 'buildx\nbuild\n--pull\n--no-cache\n--load\n-t\n%s\n--progress=plain\n%s\n' \
    "$image" "$(CDPATH= cd -- "$script_dir/.." && pwd)")
actual=$(cat "$DOCKER_ARGS")
test "$actual" = "$expected"
if BUILD_FAIL=true sh "$script_dir/../build.sh" 2>"$test_dir/failure-stderr"; then
    echo "Expected a failed build to return an error" >&2
    exit 1
fi
if grep -Fq "镜像构建完成" "$test_dir/failure-stderr"; then
    echo "A failed build must not log success" >&2
    exit 1
fi
echo "Build script checks passed"
