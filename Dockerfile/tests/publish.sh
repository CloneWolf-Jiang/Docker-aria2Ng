#!/bin/sh
set -eu

script_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
test_dir=$(mktemp -d)
trap 'rm -rf "$test_dir"' EXIT
mkdir "$test_dir/bin"
export PATH="$test_dir/bin:$PATH"
export TEST_DIR="$test_dir"
export DOCKERHUB_USERNAME=test-user DOCKERHUB_TOKEN=test-token

cat > "$test_dir/bin/docker" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" >> "$TEST_DIR/docker.log"
case "$1" in
    run)
        case "$*" in
            *aria2c*) printf 'aria2 version %s\n' "${ARIA2_VERSION:-1.37.0}" ;;
            *ariang-version*) printf '%s\n' "${ARIANG_VERSION:-1.3.15}" ;;
            *) exit 1 ;;
        esac
        ;;
    login)
        read -r token || [ -n "$token" ]
        [ "$token" = "$DOCKERHUB_TOKEN" ]
        printf '%s\n' "$DOCKER_CONFIG" > "$TEST_DIR/config-path"
        ;;
    push) [ "${FAIL_PUSH:-}" != "$2" ] ;;
esac
EOF
cat > "$test_dir/bin/curl" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" >> "$TEST_DIR/curl.log"
case "$*" in
    *v2/auth/token*)
        jq -e '.identifier == "test-user" and .secret == "test-token"' "$TEST_DIR"/tmp.*/auth.json >/dev/null
        [ "${FAIL_AUTH:-false}" != true ] || exit 1
        while [ "$#" -gt 0 ]; do
            if [ "$1" = -o ]; then
                shift
                printf '{"access_token":"test-access-token"}' > "$1"
                break
            fi
            shift
        done
        printf '%s' "${AUTH_STATUS:-200}"
        ;;
    *v2/namespaces/*)
        case "$*" in
            *v2/namespaces/clonewolf/repositories/aria2ng)
                status=${PRIMARY_STATUS:-200}
                write=${PRIMARY_WRITE:-true}
                ;;
            *v2/namespaces/test-user/repositories/aria2ng)
                status=${FALLBACK_STATUS:-200}
                write=${FALLBACK_WRITE:-true}
                ;;
            *)
                status=${CUSTOM_STATUS:-200}
                write=${CUSTOM_WRITE:-true}
                ;;
        esac
        [ "${FAIL_QUERY:-false}" != true ] || exit 1
        while [ "$#" -gt 0 ]; do
            if [ "$1" = -o ]; then
                shift
                printf '{"permissions":{"write":%s}}\n' "$write" > "$1"
                break
            fi
            shift
        done
        printf '%s' "$status"
        ;;
    *v2/repositories/*)
        jq -e '.description | contains("https://github.com/CloneWolf-Jiang/Docker-aria2Ng")' "$TEST_DIR"/tmp.*/description.json >/dev/null
        jq -e '.full_description | contains("https://github.com/CloneWolf-Jiang/Docker-aria2Ng")' "$TEST_DIR"/tmp.*/description.json >/dev/null
        url=${*##*https://hub.docker.com/v2/repositories/}
        jq -e --arg image "$url:latest" '.full_description | contains($image)' "$TEST_DIR"/tmp.*/description.json >/dev/null
        grep -Fxq 'Authorization: Bearer test-access-token' "$TEST_DIR"/tmp.*/auth-header
        [ "${FAIL_DESCRIPTION:-false}" != true ]
        ;;
    *) exit 1 ;;
esac
EOF
chmod 755 "$test_dir/bin/docker" "$test_dir/bin/curl"
export TMPDIR="$test_dir"
publish=$script_dir/../publish.sh

sh "$publish" local/image:test aria2-1.37.0-ariang-1.3.15 "$test_dir/result" > "$test_dir/output" 2>&1
grep -Fxq 'clonewolf/aria2ng' "$test_dir/result"
grep -Fxq 'tag local/image:test clonewolf/aria2ng:aria2-1.37.0-ariang-1.3.15' "$test_dir/docker.log"
grep -Fxq 'push clonewolf/aria2ng:aria2-1.37.0-ariang-1.3.15' "$test_dir/docker.log"
grep -Fxq 'push clonewolf/aria2ng:latest' "$test_dir/docker.log"
grep -Fq 'https://hub.docker.com/v2/repositories/clonewolf/aria2ng' "$test_dir/curl.log"
test ! -e "$(cat "$test_dir/config-path")"
if grep -Fq 'test-token' "$test_dir/docker.log" "$test_dir/curl.log" "$test_dir/output"; then
    echo "Token leaked into command arguments or output" >&2
    exit 1
fi

: > "$test_dir/docker.log"
DOCKERHUB_USERNAME=' test-user ' DOCKERHUB_TOKEN=' test-token ' \
    sh "$publish" local/image:test > "$test_dir/whitespace" 2>&1
grep -Fq 'DOCKERHUB_USERNAME 首尾包含空白字符' "$test_dir/whitespace"
grep -Fq 'DOCKERHUB_TOKEN 首尾包含空白字符' "$test_dir/whitespace"
grep -Fxq 'push test-user/aria2ng:latest' "$test_dir/docker.log" && exit 1
grep -Fxq 'push clonewolf/aria2ng:latest' "$test_dir/docker.log"

test_token=$(printf '\n test-token \rX')
test_token=${test_token%X}
DOCKERHUB_TOKEN=$test_token sh "$publish" local/image:test > "$test_dir/whitespace" 2>&1
grep -Fq 'DOCKERHUB_TOKEN 首尾包含空白字符' "$test_dir/whitespace"
unset test_token

: > "$test_dir/docker.log"
if DOCKERHUB_TOKEN='invalid token' sh "$publish" local/image:test > "$test_dir/error" 2>&1; then exit 1; fi
grep -Fq 'DOCKERHUB_TOKEN 不能为空或包含内部空白字符' "$test_dir/error"
if grep -Eq '^(login|push) ' "$test_dir/docker.log"; then exit 1; fi

: > "$test_dir/docker.log"
: > "$test_dir/curl.log"
DOCKERHUB_REPOSITORY=another/test sh "$publish" local/image:test > "$test_dir/custom-output" 2>&1
grep -Fxq 'push another/test:latest' "$test_dir/docker.log"
grep -Fq 'https://hub.docker.com/v2/repositories/another/test' "$test_dir/curl.log"

for primary in 403 404 no-write; do
    : > "$test_dir/docker.log"
    : > "$test_dir/curl.log"
    if [ "$primary" = no-write ]; then
        PRIMARY_WRITE=false sh "$publish" local/image:test '' "$test_dir/result" > "$test_dir/fallback" 2>&1
    else
        PRIMARY_STATUS=$primary sh "$publish" local/image:test '' "$test_dir/result" > "$test_dir/fallback" 2>&1
    fi
    grep -Fxq 'test-user/aria2ng' "$test_dir/result"
    grep -Fq '尝试备用仓库 test-user/aria2ng' "$test_dir/fallback"
    grep -Fxq 'push test-user/aria2ng:aria2-1.37.0-ariang-1.3.15' "$test_dir/docker.log"
    grep -Fxq 'push test-user/aria2ng:latest' "$test_dir/docker.log"
    grep -Fq 'https://hub.docker.com/v2/repositories/test-user/aria2ng' "$test_dir/curl.log"
    if grep -Fq 'push clonewolf/aria2ng:' "$test_dir/docker.log"; then
        echo "Fallback must not publish the primary repository" >&2
        exit 1
    fi
done

for primary in 401 429 500 malformed network; do
    : > "$test_dir/docker.log"
    : > "$test_dir/curl.log"
    case "$primary" in
        malformed) if PRIMARY_WRITE=null sh "$publish" local/image:test > "$test_dir/error" 2>&1; then exit 1; fi ;;
        network) if FAIL_QUERY=true sh "$publish" local/image:test > "$test_dir/error" 2>&1; then exit 1; fi ;;
        *) if PRIMARY_STATUS=$primary sh "$publish" local/image:test > "$test_dir/error" 2>&1; then exit 1; fi ;;
    esac
    if grep -Eq '^push ' "$test_dir/docker.log" ||
       grep -Fq 'v2/namespaces/test-user/repositories/aria2ng' "$test_dir/curl.log"; then
        echo "$primary must not push or trigger fallback" >&2
        exit 1
    fi
done

: > "$test_dir/docker.log"
if PRIMARY_STATUS=404 FALLBACK_STATUS=404 sh "$publish" local/image:test > "$test_dir/error" 2>&1; then exit 1; fi
grep -Fq '备用仓库 test-user/aria2ng 不存在或无写入权限' "$test_dir/error"
if grep -Eq '^push ' "$test_dir/docker.log"; then exit 1; fi

: > "$test_dir/docker.log"
: > "$test_dir/curl.log"
if DOCKERHUB_REPOSITORY=another/test CUSTOM_STATUS=403 sh "$publish" local/image:test > "$test_dir/error" 2>&1; then exit 1; fi
grep -Fq '仓库 another/test 不存在或无写入权限' "$test_dir/error"
if grep -Eq '^push ' "$test_dir/docker.log" ||
   grep -Fq 'v2/namespaces/test-user/repositories/aria2ng' "$test_dir/curl.log"; then exit 1; fi

for mode in mismatch invalid-version invalid-repository missing-token; do
    : > "$test_dir/docker.log"
    case "$mode" in
        mismatch) if sh "$publish" local/image:test wrong > "$test_dir/error" 2>&1; then exit 1; fi ;;
        invalid-version) if ARIANG_VERSION=invalid sh "$publish" local/image:test > "$test_dir/error" 2>&1; then exit 1; fi ;;
        invalid-repository) if DOCKERHUB_REPOSITORY=bad/repo/extra sh "$publish" local/image:test > "$test_dir/error" 2>&1; then exit 1; fi ;;
        missing-token) if DOCKERHUB_TOKEN= sh "$publish" local/image:test > "$test_dir/error" 2>&1; then exit 1; fi ;;
    esac
    if grep -Eq '^(login|push) ' "$test_dir/docker.log"; then
        echo "$mode must fail before login and push" >&2
        exit 1
    fi
done

: > "$test_dir/docker.log"
: > "$test_dir/curl.log"
if FAIL_PUSH=clonewolf/aria2ng:aria2-1.37.0-ariang-1.3.15 \
    sh "$publish" local/image:test > "$test_dir/error" 2>&1; then exit 1; fi
if grep -Fxq 'push clonewolf/aria2ng:latest' "$test_dir/docker.log" ||
   grep -Fq 'v2/repositories/' "$test_dir/curl.log" ||
   grep -Fq 'v2/namespaces/test-user/repositories/aria2ng' "$test_dir/curl.log"; then
    echo "Failed version push must stop publication" >&2
    exit 1
fi
test ! -e "$(cat "$test_dir/config-path")"

: > "$test_dir/docker.log"
: > "$test_dir/curl.log"
if FAIL_PUSH=clonewolf/aria2ng:latest sh "$publish" local/image:test > "$test_dir/error" 2>&1; then exit 1; fi
grep -Fq '发布 clonewolf/aria2ng:latest 失败；版本标签可能已发布' "$test_dir/error"
if grep -Fq 'v2/namespaces/test-user/repositories/aria2ng' "$test_dir/curl.log" ||
   grep -Fq 'v2/repositories/' "$test_dir/curl.log"; then exit 1; fi

: > "$test_dir/docker.log"
if FAIL_AUTH=true sh "$publish" local/image:test > "$test_dir/error" 2>&1; then exit 1; fi
grep -Fq '无法连接 Docker Hub API，未推送镜像' "$test_dir/error"
if grep -Fq 'push ' "$test_dir/docker.log"; then
    echo "API authentication failure must stop publication" >&2
    exit 1
fi

: > "$test_dir/docker.log"
if AUTH_STATUS=401 sh "$publish" local/image:test > "$test_dir/error" 2>&1; then exit 1; fi
grep -Fq 'Docker Hub API 认证失败（HTTP 401）' "$test_dir/error"
if grep -Fq 'push ' "$test_dir/docker.log"; then exit 1; fi

if FAIL_DESCRIPTION=true sh "$publish" local/image:test > "$test_dir/error" 2>&1; then exit 1; fi
grep -Fq '镜像已推送，但 Docker Hub 简介更新失败' "$test_dir/error"
test ! -e "$(cat "$test_dir/config-path")"

echo "Docker Hub publish checks passed"
