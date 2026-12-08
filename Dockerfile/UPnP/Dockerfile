FROM alpine:3.22

RUN apk add --no-cache miniupnpc
COPY upnp.sh /usr/local/bin/upnp.sh
RUN chmod 755 /usr/local/bin/upnp.sh

VOLUME ["/config"]
ENTRYPOINT ["/usr/local/bin/upnp.sh", "run"]
