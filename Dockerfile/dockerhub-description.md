# Docker-aria2Ng

Aria2 下载工具与 AriaNg 网页界面的容器镜像，支持 BitTorrent、Tracker 更新和可配置的 UPnP 端口映射。

源码、配置说明及许可证信息：[GitHub 仓库](https://github.com/CloneWolf-Jiang/Docker-aria2Ng)。

```sh
docker run -d --name aria2ng \
  -p 6880:6880 -p 6800:6800 \
  -p 26881:26881/tcp -p 26881:26881/udp \
  -e RPC_SECRET \
  -e RPC_PORT=6800 \
  -e LISTEN_PORT=6880 \
  -e BT_PORT=26881 \
  -e BT_DHT_PORT=26881 \
  -e PEER_ID_PREFIX \
  -e PEER_AGENT \
  -e ENABLE_RECYCLE=true \
  -e ENABLE_COMPLETED=true \
  -e ENABLE_RESUME=true \
  -e UPNP_LIST \
  -e UPNP_DEBUG=true \
  -e UPNP_INTERVAL=600 \
  -e BT_List_FILE=https://cf.trackerslist.com/best_aria2.txt \
  -e ENABLE_HTTPS=false \
  -e ENABLE_WSS=false \
  -e CERT_FILE \
  -e KEY_FILE \
  -v "$PWD/config:/config" -v "$PWD/downloads:/downloads" \
  {{IMAGE_REPOSITORY}}:latest
```

| 变量 | 用途 |
| --- | --- |
| `RPC_SECRET` | RPC 密钥；未设置时自动生成 |
| `RPC_PORT` | RPC 端口 |
| `LISTEN_PORT` | 网页端口 |
| `BT_PORT` | BT TCP 端口 |
| `BT_DHT_PORT` | BT DHT UDP 端口 |
| `PEER_ID_PREFIX` | 可选的 BT Peer ID 前缀 |
| `PEER_AGENT` | 可选的 BT 客户端标识 |
| `ENABLE_RECYCLE` | 回收停止任务的未完成文件 |
| `ENABLE_COMPLETED` | 归档已完成的文件 |
| `ENABLE_RESUME` | 启动时续传未完成任务 |
| `UPNP_LIST` | 可选的 UPnP 映射列表，每行一条 |
| `UPNP_DEBUG` | 输出 upnpc 原始日志 |
| `UPNP_INTERVAL` | UPnP 重新发布间隔，单位为秒 |
| `BT_List_FILE` | Tracker 列表地址；设为 `false` 禁用更新 |
| `ENABLE_HTTPS` | 启用网页 HTTPS |
| `ENABLE_WSS` | 启用 RPC HTTPS/WSS |
| `CERT_FILE` | 可选的容器内证书链路径 |
| `KEY_FILE` | 可选的容器内证书私钥路径 |

`-e 变量名` 会传入当前 shell 已导出的值；未导出时不会传入。特别是不要设置空的 `UPNP_LIST`：设置后会启用 UPnP。修改端口变量时，需同时修改对应的 `-p` 容器端口。启用 HTTPS 或 WSS 时，还需挂载证书和私钥，并设置容器内的 `CERT_FILE`、`KEY_FILE` 路径。

启动后通过 `docker logs aria2ng` 获取自动生成的 RPC 密钥。请保护 RPC 端口和密钥，避免未授权访问。UPnP 条目格式、网络和 HTTPS 等配置请参阅 GitHub 仓库。
