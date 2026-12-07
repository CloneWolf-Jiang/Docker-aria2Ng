# Docker-aria2Ng

构建镜像时从 Aria2 和 AriaNg 官方 GitHub 仓库获取最新正式版本。AriaNg 是独立的网页前端，不包含 Aria2。

```sh
sh build.sh
docker run -d --name aria2ng \
  -p 6880:6880 -p 6800:6800 \
  -p 26881:26881/tcp -p 26881:26881/udp \
  -v "$PWD/config:/config" -v "$PWD/downloads:/downloads" \
  clonewolf/aria2ng
```

`build.sh` 使用 Docker Buildx 构建并加载本地镜像；缺少 Buildx 时，会为 Linux amd64 安装指定的 v0.11.2 插件到 `/root/.docker/cli-plugins`，这一步需要 root 用户、`curl` 和 `/root/.docker` Docker 配置目录。已安装插件则无需 root。额外的 Buildx 选项可直接传给脚本，例如 `sh build.sh --progress=plain`。

镜像名称统一在 `build.sh` 的 `IMAGE_NAME` 中设置，可用 `sh build.sh --print-image-name` 查看。Actions 和集成测试默认读取该名称；修改后运行容器时也应使用新名称。

本地构建默认匿名查询 GitHub，可能受 API 请求次数限制。需要认证时，可将 GitHub 令牌保存到仅当前用户可读的文件，并运行 `sh build.sh --secret id=github_token,src=/令牌文件路径`。令牌通过 BuildKit 临时挂载，不会写入镜像。

在 GitHub Actions 中手动运行“构建镜像”，成功后按 Aria2 和 AriaNg 版本创建 Release（例如 `aria2-1.37.0-ariang-1.3.15`），附带 Linux amd64 镜像压缩包。两个版本均相同时会覆盖已有 Release 的镜像附件和说明；构建源码提交记录在 Release 说明中。工作流会检查镜像中的 Aria2 版本和 AriaNg 文件与查询到的官方最新版一致，不一致时停止发布。下载后运行 `docker load -i aria2ng-linux-amd64.tar.gz` 导入镜像，再按上述命令启动。

Actions 使用仓库 Secret `UPSTREAM_GITHUB_TOKEN` 读取上游公开版本；发布 Release 仍使用 Actions 自带的 `GITHUB_TOKEN`。

使用 `docker logs aria2ng` 查看中文启动日志及首次成功启动时的“已生成 RPC_SECRET”密钥。密钥保存在 `/config/Aria2/rpc.secret`，重建容器时复用；请妥善保护配置目录和容器日志。也可在创建容器时通过 `-e RPC_SECRET=...` 指定密钥，指定值优先于已保存的自动生成密钥。由于 Aria2 会裁剪配置值，密钥不能以空白字符开头或结尾，也不能包含换行符。不要将密钥写入镜像。

`docker logs -f aria2ng` 可持续查看 Tracker 更新、文件回收和完成归档等节点日志。镜像构建日志则显示在运行 `Dockerfile/build.sh` 的终端。

浏览器打开 `http://服务器地址:6880/`，在 AriaNg 的 RPC 设置中填写密钥，并将 RPC 地址配置为同一服务器的 RPC 端口（默认 `6800`）及 `/jsonrpc` 路径。RPC 由 Aria2 直接提供，网页服务不再代理。RPC 默认使用 HTTP/WS 协议；启用 WSS（见下）后需改用 HTTPS/WSS 协议。HTTPS 页面只能使用 HTTPS 或 WSS 的 RPC。

| 环境变量 | 默认值 | 说明 |
| --- | --- | --- |
| `RPC_SECRET` | 自动生成 | RPC 密钥 |
| `RPC_PORT` | `6800` | Aria2 RPC 端口 |
| `LISTEN_PORT` | `6880` | AriaNg 网页端口 |
| `BT_PORT` | `26881` | BitTorrent TCP 监听端口 |
| `BT_DHT_PORT` | `26881` | BitTorrent DHT UDP 端口 |
| `BT_List_FILE` | `https://cf.trackerslist.com/best_aria2.txt` | 每次启动下载的 Tracker 列表地址；设为 `false` 禁用 |
| `ENABLE_HTTPS` | `false` | 设置为 `true` 启用网页 HTTPS |
| `ENABLE_WSS` | `false` | 设置为 `true` 让 RPC 使用 HTTPS/WSS（网页仍按 `ENABLE_HTTPS` 决定） |
| `CERT_FILE` | 无 | 容器内证书链文件的绝对路径 |
| `KEY_FILE` | 无 | 容器内证书私钥文件的绝对路径 |

修改端口时，同时调整 `docker run -p` 的容器端口。使用 HTTPS 或 WSS 时，将证书和私钥挂载到容器内并设置对应路径；任一文件不存在时会记录缺失路径并回退到 HTTP/WS。证书存在但无效时，启动会失败。

`/config/Aria2/best_aria2.txt` 是基础及当前 Tracker 列表：首次启动时若该文件不存在，会从镜像复制仓库中的 `Dockerfile/best_aria2.txt`。每次启动时，`BT_List_FILE` 非 `false` 就会下载更新；每次最多等待 5 秒，下载失败或列表无有效地址时重试一次。成功后把提取并规范化的有效地址写回该文件，使之保持最新；失败则保留并使用文件现有内容。支持逗号/空白分隔、逐行 URL、项目符号和 Markdown 链接等常见格式，并剔除不支持的地址（如 WebSocket Tracker）。设置 `BT_List_FILE=false` 会完全跳过网络下载，只校验并使用该文件，方便手动维护，不会覆盖文件内容；文件缺失时会恢复镜像内列表。基础列表取自 [TrackersListCollection](https://github.com/XIU2/TrackersListCollection) 的 `best_aria2.txt`，按 GPL-3.0 发布；许可证随镜像保存在 `/usr/share/licenses/aria2ng/bt-tracker-LICENSE`。

RPC 协议规则：
- `ENABLE_HTTPS=true` 且 `CERT_FILE`、`KEY_FILE` 均有效：网页使用 HTTPS，RPC 使用 HTTPS/WSS，忽略 `ENABLE_WSS=false`。
- 未正确启用 HTTPS，但 `ENABLE_WSS=true` 且证书和私钥均有效：网页使用 HTTP，RPC 使用 HTTPS/WSS。
- 其他情况：RPC 使用 HTTP/WS。

启用 WSS 后，RPC 端口只接受加密连接。

`/config/Aria2` 保存生成的 Aria2 配置、RPC 密钥、任务会话和 DHT 数据；`/config/AriaNg` 保存生成的网页服务器配置。配置文件由环境变量在每次启动时生成，请勿直接修改。`/downloads` 保存下载文件及其 `.aria2` 断点文件。任务会话每 30 秒和正常停止时保存；使用 Docker 正常停止容器后可在重启时继续未完成的任务。

未启用 WSS 时，RPC 端口是未加密的 HTTP/WebSocket，RPC 密钥不提供传输加密；需要公网访问 RPC 时请启用 WSS，不需要时不要发布 `6800` 端口，并限制网络访问。网页本身不设登录验证。

构建后可运行 `sh tests/integration.sh` 验证启动、持久化和 HTTPS；测试会创建并清理专用容器及数据卷。也可通过参数指定要测试的镜像。
