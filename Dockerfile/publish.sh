#!/bin/sh
set -eu

script_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
image=${1:-$(sh "$script_dir/build.sh" --print-image-name)}
expected_tag=${2:-}
result_file=${3:-}
repository=${DOCKERHUB_REPOSITORY:-clonewolf/aria2ng}

if [ "$#" -gt 3 ]; then
    echo "❌ 用法：sh publish.sh [本地镜像名 [预期版本标签 [结果文件]]]" >&2
    exit 1
fi
if [ -z "${DOCKERHUB_USERNAME:-}" ] || [ -z "${DOCKERHUB_TOKEN:-}" ]; then
    echo "❌ 必须设置 DOCKERHUB_USERNAME 和 DOCKERHUB_TOKEN。" >&2
    exit 1
fi
for name in DOCKERHUB_USERNAME DOCKERHUB_TOKEN; do
    case "$name" in
        DOCKERHUB_USERNAME) value=$DOCKERHUB_USERNAME ;;
        DOCKERHUB_TOKEN) value=$DOCKERHUB_TOKEN ;;
    esac
    normalized=${value#"${value%%[![:space:]]*}"}
    normalized=${normalized%"${normalized##*[![:space:]]}"}
    if [ "$value" != "$normalized" ]; then
        echo "⚠️ $name 首尾包含空白字符；已移除，请更新保存的凭据。" >&2
    fi
    case "$normalized" in
        ''|*[[:space:]]*)
            echo "❌ $name 不能为空或包含内部空白字符，请检查凭据。" >&2
            exit 1
            ;;
    esac
    case "$name" in
        DOCKERHUB_USERNAME) DOCKERHUB_USERNAME=$normalized; export DOCKERHUB_USERNAME ;;
        DOCKERHUB_TOKEN) DOCKERHUB_TOKEN=$normalized; export DOCKERHUB_TOKEN ;;
    esac
done
if ! printf '%s\n' "$repository" | grep -Eq '^[a-z0-9]+([._-][a-z0-9]+)*/[a-z0-9]+([._-][a-z0-9]+)*$'; then
    echo "❌ Docker Hub 仓库名无效：$repository（需要 namespace/repository）" >&2
    exit 1
fi
for command in docker curl jq; do
    if ! command -v "$command" >/dev/null 2>&1; then
        echo "❌ 缺少命令：$command" >&2
        exit 1
    fi
done

aria2_line=$(docker run --rm --entrypoint aria2c "$image" --version | sed -n '1p')
aria2_version=${aria2_line#aria2 version }
ariang_version=$(docker run --rm --entrypoint cat "$image" /usr/share/aria2ng/ariang-version)
if [ "$aria2_line" != "aria2 version $aria2_version" ] ||
   ! printf '%s\n' "$aria2_version" | grep -Eq '^[0-9]+(\.[0-9]+)+$' ||
   ! printf '%s\n' "$ariang_version" | grep -Eq '^[0-9]+(\.[0-9]+)+$'; then
    echo "❌ 无法读取镜像中的 Aria2 或 AriaNg 版本；请重新构建镜像。" >&2
    exit 1
fi
version_tag="aria2-$aria2_version-ariang-$ariang_version"
if [ -n "$expected_tag" ] && [ "$version_tag" != "$expected_tag" ]; then
    echo "❌ 镜像版本标签 $version_tag 与预期 $expected_tag 不一致，停止发布。" >&2
    exit 1
fi

umask 077
temp_dir=$(mktemp -d)
trap 'rm -rf "$temp_dir"' EXIT
trap 'exit 1' HUP INT TERM
export DOCKER_CONFIG="$temp_dir/docker"
mkdir "$DOCKER_CONFIG"

printf '%s' "$DOCKERHUB_TOKEN" | docker login --username "$DOCKERHUB_USERNAME" --password-stdin
jq -n '{identifier: env.DOCKERHUB_USERNAME, secret: env.DOCKERHUB_TOKEN}' > "$temp_dir/auth.json"
if ! auth_status=$(curl -sS -o "$temp_dir/token.json" -w '%{http_code}' \
    -H 'Content-Type: application/json' --data-binary "@$temp_dir/auth.json" \
    https://hub.docker.com/v2/auth/token); then
    echo "❌ 无法连接 Docker Hub API，未推送镜像。" >&2
    exit 1
fi
if [ "$auth_status" != 200 ]; then
    echo "❌ Docker Hub API 认证失败（HTTP $auth_status），未推送镜像；请检查用户名和令牌是否正确、有效，且允许访问 Docker Hub API。" >&2
    exit 1
fi
if ! jq -er '.access_token | select(type == "string" and length > 0) | "Authorization: Bearer " + .' \
    "$temp_dir/token.json" > "$temp_dir/auth-header"; then
    echo "❌ Docker Hub API 未返回有效令牌，未推送镜像。" >&2
    exit 1
fi

check_repository() {
    checked_repository=$1
    namespace=${checked_repository%%/*}
    name=${checked_repository#*/}
    if ! http_status=$(curl -sS -o "$temp_dir/repository.json" -w '%{http_code}' \
        -H "@$temp_dir/auth-header" \
        "https://hub.docker.com/v2/namespaces/$namespace/repositories/$name"); then
        echo "❌ 无法检查 Docker Hub 仓库 $checked_repository；未推送镜像。" >&2
        return 2
    fi
    case "$http_status" in
        200)
            if ! can_write=$(jq -er '.permissions.write | if type == "boolean" then tostring else error("missing write permission") end' \
                "$temp_dir/repository.json"); then
                echo "❌ Docker Hub 未返回有效的 $checked_repository 写入权限；未推送镜像。" >&2
                return 2
            fi
            [ "$can_write" = true ] && return 0
            return 1
            ;;
        403|404) return 1 ;;
        *)
            echo "❌ 检查 Docker Hub 仓库 $checked_repository 失败（HTTP $http_status）；未推送镜像。" >&2
            return 2
            ;;
    esac
}

if check_repository "$repository"; then
    :
else
    check_status=$?
    if [ "$check_status" -ne 1 ]; then
        exit 1
    fi
    if [ "$repository" != clonewolf/aria2ng ]; then
        echo "❌ 仓库 $repository 不存在或无写入权限；未推送镜像。" >&2
        exit 1
    fi
    fallback_repository=$DOCKERHUB_USERNAME/aria2ng
    if ! printf '%s\n' "$fallback_repository" | grep -Eq '^[a-z0-9]+([._-][a-z0-9]+)*/[a-z0-9]+([._-][a-z0-9]+)*$'; then
        echo "❌ 备用仓库名无效：$fallback_repository；未推送镜像。" >&2
        exit 1
    fi
    echo "⚠️ $repository 不存在或无写入权限，尝试备用仓库 $fallback_repository。" >&2
    if check_repository "$fallback_repository"; then
        repository=$fallback_repository
    else
        check_status=$?
        if [ "$check_status" -eq 1 ]; then
            echo "❌ 备用仓库 $fallback_repository 不存在或无写入权限；未推送镜像。" >&2
        fi
        exit 1
    fi
fi

jq -n --arg repository "$repository" --rawfile full_description "$script_dir/dockerhub-description.md" \
    '{description: "Aria2 and AriaNg with UPnP. Source: https://github.com/CloneWolf-Jiang/Docker-aria2Ng", full_description: ($full_description | gsub("\\{\\{IMAGE_REPOSITORY\\}\\}"; $repository))}' \
    > "$temp_dir/description.json"

echo "🚀 正在发布 $repository:$version_tag"
docker tag "$image" "$repository:$version_tag"
if ! docker push "$repository:$version_tag"; then
    echo "❌ 发布 $repository:$version_tag 失败。" >&2
    exit 1
fi
docker tag "$image" "$repository:latest"
if ! docker push "$repository:latest"; then
    echo "❌ 发布 $repository:latest 失败；版本标签可能已发布。" >&2
    exit 1
fi

if ! curl -fsS -X PATCH -H "@$temp_dir/auth-header" -H 'Content-Type: application/json' \
    --data-binary "@$temp_dir/description.json" \
    "https://hub.docker.com/v2/repositories/$repository" > /dev/null; then
    echo "❌ 镜像已推送，但 Docker Hub 简介更新失败；请检查仓库权限后重试。" >&2
    exit 1
fi
if [ -n "$result_file" ]; then
    printf '%s\n' "$repository" > "$result_file"
fi
echo "✅ 已发布 $repository:$version_tag 和 $repository:latest，并更新简介"
