FROM alpine:3.22 AS build

RUN apk add --no-cache build-base ca-certificates curl jq xz unzip \
    openssl-dev libxml2-dev c-ares-dev sqlite-dev libssh2-dev zlib-dev

WORKDIR /build
RUN --mount=type=secret,id=github_token set -eu; \
    if [ -f /run/secrets/github_token ]; then \
        umask 077; \
        header_file="$(mktemp)"; \
        trap 'rm -f "$header_file"' EXIT; \
        printf 'Authorization: Bearer %s\n' "$(cat /run/secrets/github_token)" > "$header_file"; \
        curl -fsSL -H "@$header_file" https://api.github.com/repos/aria2/aria2/releases/latest -o aria2-release.json; \
        rm -f "$header_file"; \
        trap - EXIT; \
    else \
        curl -fsSL https://api.github.com/repos/aria2/aria2/releases/latest -o aria2-release.json; \
    fi; \
    url="$(jq -er '.assets[] | select(.name | test("^aria2-.*\\.tar\\.xz$")) | .browser_download_url' aria2-release.json)"; \
    curl -fsSL "$url" -o aria2.tar.xz; \
    mkdir aria2 && tar -xJf aria2.tar.xz -C aria2 --strip-components=1; \
    cd aria2; \
    ./configure --prefix=/usr/local --without-gnutls --with-openssl; \
    make -j2; \
    make install

RUN --mount=type=secret,id=github_token set -eu; \
    if [ -f /run/secrets/github_token ]; then \
        umask 077; \
        header_file="$(mktemp)"; \
        trap 'rm -f "$header_file"' EXIT; \
        printf 'Authorization: Bearer %s\n' "$(cat /run/secrets/github_token)" > "$header_file"; \
        curl -fsSL -H "@$header_file" https://api.github.com/repos/mayswind/AriaNg/releases/latest -o ariang-release.json; \
        rm -f "$header_file"; \
        trap - EXIT; \
    else \
        curl -fsSL https://api.github.com/repos/mayswind/AriaNg/releases/latest -o ariang-release.json; \
    fi; \
    ariang_version="$(jq -er '.tag_name | select(test("^[0-9]+(\\.[0-9]+)+$"))' ariang-release.json)"; \
    printf '%s\n' "$ariang_version" > /build/ariang-version; \
    url="$(jq -er --arg name "AriaNg-$ariang_version.zip" '.assets[] | select(.name == $name) | .browser_download_url' ariang-release.json)"; \
    curl -fsSL "$url" -o ariang.zip; \
    mkdir /ariang && unzip -q ariang.zip -d /ariang; \
    test -f /ariang/index.html

FROM alpine:3.22

RUN apk add --no-cache ca-certificates c-ares curl jq libgcc libssh2 libstdc++ \
    libxml2 miniupnpc nginx openssl sqlite-libs zlib
COPY --from=build /usr/local/bin/aria2c /usr/local/bin/aria2c
COPY --from=build /ariang /usr/share/ariang
COPY --from=build /build/ariang-version /usr/share/aria2ng/ariang-version
COPY entrypoint.sh /usr/local/bin/entrypoint.sh
COPY download-hook.sh /usr/local/bin/download-hook.sh
COPY tracker-list.sh /usr/local/bin/tracker-list.sh
COPY UPnP/upnp.sh /usr/local/bin/upnp.sh
COPY best_aria2.txt /usr/share/aria2ng/best_aria2.txt
COPY best_aria2.txt /config/Aria2/best_aria2.txt
COPY bt-tracker-LICENSE /usr/share/licenses/aria2ng/bt-tracker-LICENSE
RUN chmod 755 /usr/local/bin/entrypoint.sh /usr/local/bin/download-hook.sh /usr/local/bin/tracker-list.sh && \
    chmod 755 /usr/local/bin/upnp.sh && \
    ln -s download-hook.sh /usr/local/bin/download-hook-complete && \
    ln -s download-hook.sh /usr/local/bin/download-hook-recycle

VOLUME ["/config", "/downloads"]
EXPOSE 6880/tcp 6800/tcp 26881/tcp 26881/udp
ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]
