#!/bin/sh
set -eu

url=$1
base=$2

normalize() {
    grep -Eo '(https?|udp)://[^[:space:],<>"()]*' "$1" |
    sed 's/[`*_]\+$//; s/[.;:!?]\+$//; s/]\+$//' |
    jq -Rrse '
      split("[,\\s]+"; "") | map(select(length > 0)) |
      . as $items |
      map(select(test("^(https?|udp)://([a-zA-Z0-9._~-]+|\\[[0-9a-fA-F:.]+\\])(:[0-9]{1,5})?(/[a-zA-Z0-9._~%/:?&=+@!$;*\\[\\]-]*)?(\\?[a-zA-Z0-9._~%/:?&=+@!$;*\\[\\]-]*)?$"))) |
      map(select(([capture("^(https?|udp)://([^/:]+|\\[[0-9a-fA-F:.]+\\]):(?<port>[0-9]+)(/|\\?|$)").port | tonumber] | .[0] // 1) as $port | $port >= 1 and $port <= 65535)) |
      . as $valid |
      if ($valid | length) == 0 then error("没有可用的 Tracker 地址") else
        (if ($valid | length) < ($items | length) then
          "⚠️ 已忽略无效或不支持的 Tracker 地址\n" | stderr | empty
        else empty end),
        ($valid | unique | join(","))
      end
    '
}

if [ "$url" = false ]; then
    rm -f "${base}.tmp"
    if ! trackers=$(normalize "$base"); then
        echo "❌ 基础 Tracker 列表不存在或没有可用地址：$base" >&2
        exit 1
    fi
    echo "📋 已禁用自动更新，使用本地 Tracker 列表" >&2
    printf '%s\n' "$trackers"
    exit 0
fi

file="${base}.tmp"
cleanup() {
    rm -f "$file"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
for attempt in 1 2; do
    echo "🔄 正在下载 Tracker 列表（第 $attempt 次尝试）" >&2
    if curl -fsSL --proto '=http,https' --proto-redir '=http,https' \
        --max-time 5 --max-filesize 1048576 -o "$file" -- "$url"; then
        if trackers=$(normalize "$file"); then
            printf '%s\n' "$trackers" > "$file"
            if ! mv -f "$file" "$base"; then
                echo "❌ 无法更新基础 Tracker 列表：$base" >&2
                exit 1
            fi
            echo "✅ Tracker 列表更新成功" >&2
            printf '%s\n' "$trackers"
            exit 0
        fi
        echo "⚠️ Tracker 列表没有可用的 HTTP、HTTPS 或 UDP 地址（第 $attempt 次尝试）" >&2
    else
        echo "⚠️ Tracker 列表下载失败（第 $attempt 次尝试）" >&2
    fi
done

echo "⚠️ 更新失败，使用本地基础 Tracker 列表" >&2
if ! trackers=$(normalize "$base"); then
    echo "❌ 基础 Tracker 列表不存在或没有可用地址：$base" >&2
    exit 1
fi
printf '%s\n' "$trackers"
