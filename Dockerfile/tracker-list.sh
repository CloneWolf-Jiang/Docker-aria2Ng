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
      if ($valid | length) == 0 then error("no supported tracker URLs") else
        (if ($valid | length) < ($items | length) then
          "Ignoring invalid or unsupported tracker URLs\n" | stderr | empty
        else empty end),
        ($valid | unique | join(","))
      end
    '
}

if [ "$url" = false ]; then
    rm -f "${base}.tmp"
    if ! trackers=$(normalize "$base"); then
        echo "Base tracker list is missing or has no usable URLs: $base" >&2
        exit 1
    fi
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
    if curl -fsSL --proto '=http,https' --proto-redir '=http,https' \
        --max-time 5 --max-filesize 1048576 -o "$file" -- "$url"; then
        if trackers=$(normalize "$file"); then
            printf '%s\n' "$trackers" > "$file"
            if ! mv -f "$file" "$base"; then
                echo "Could not update base tracker list: $base" >&2
                exit 1
            fi
            printf '%s\n' "$trackers"
            exit 0
        fi
        echo "Tracker list has no usable HTTP, HTTPS or UDP URLs (attempt $attempt)" >&2
    else
        echo "Tracker list download failed (attempt $attempt)" >&2
    fi
done

echo "Using bundled base tracker list" >&2
if ! trackers=$(normalize "$base"); then
    echo "Base tracker list is missing or has no usable URLs: $base" >&2
    exit 1
fi
printf '%s\n' "$trackers"
