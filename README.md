# Docker-aria2Ng

构建镜像时从 Aria2 和 AriaNg 官方 GitHub 仓库获取最新正式版本。AriaNg 是独立的网页前端，不包含 Aria2。

## 🚀 本地构建准备

确保已安装 Docker，且当前用户有权使用 Docker daemon。以下示例假设仓库克隆在 `/Docker-aria2Ng`；如果位置不同，请相应修改路径。

构建时会查询 GitHub API。匿名请求可能因请求次数限制返回 403；也可能有其他原因。可以创建仅用于读取公开信息的 Fine-grained token，并通过 BuildKit secret 传入，以使用认证请求。

### 🔑 创建 Fine-grained token

1. 登录 GitHub，点击右上角头像 → **Settings** → 左侧底部 **Developer settings** → **Personal access tokens** → **Fine-grained tokens**，点击 **Generate new token**。也可以直接打开 [Fine-grained tokens 页面](https://github.com/settings/personal-access-tokens)。
2. 在 **Token name** 填写名称，例如 `aria2ng-build`；**Expiration** 选择合适的有效期；**Description** 可填写用途。
3. **Resource owner** 选择自己的账号。在 **Repository access** 中选择 **Public Repositories (read-only)**（仅公开仓库），无需选择或授权自己的私有仓库。Fine-grained token 默认可以只读访问 GitHub 的公开仓库。
4. **Permissions** 中无需额外授予权限：如果页面显示 **Metadata: Read-only** 且无法取消，保持默认即可；其他仓库、组织和账号权限均不选择。无需勾选 `Contents` 或任何写入权限。
5. 点击 **Generate token**，复制生成的令牌并妥善保存。页面关闭后不能再次查看令牌；过期或泄露时请重新生成或撤销。

> 🔒 令牌相当于密码：不要发给他人、提交到仓库、写入 Dockerfile 或构建参数。下面使用 BuildKit secret 临时挂载令牌，不将其作为镜像配置保存。

### ⚙️ 配置令牌并构建

以下两种配置方式**任选一种**，之后再选择使用或不使用 `build.sh`。命令在服务器终端执行；`UPSTREAM_GITHUB_TOKEN` 只是下面示例使用的环境变量名，`build.sh` 不会自动读取它，必须通过 `--secret` 显式传入。

#### 方式一：明文配置（不推荐）

将占位内容替换为自己的令牌：

```sh
export UPSTREAM_GITHUB_TOKEN='在这里粘贴你的令牌'
```

⚠️ 令牌会显示在终端，并可能被 shell 历史记录或终端录制保存；请仅在了解风险时使用。

#### 方式二：隐藏输入（推荐）

在 **Bash** 终端运行下面的命令，提示后粘贴令牌并按回车；输入不会显示，也不会作为命令写入 shell 历史：

```bash
read -r -s -p '请输入 GitHub Token: ' UPSTREAM_GITHUB_TOKEN
echo
export UPSTREAM_GITHUB_TOKEN
```

如果输入为空，请重新执行。环境变量只在当前终端及其子进程中有效；关闭终端后再次构建，需要重新配置。不要开启 `set -x`，也不要打印变量值。

#### 🛠️ 使用 build.sh

```sh
sh /Docker-aria2Ng/Dockerfile/build.sh --secret id=github_token,env=UPSTREAM_GITHUB_TOKEN
```

#### 🐳 不使用 build.sh

直接使用 Buildx 构建并加载本地镜像：

```sh
docker buildx build --pull --no-cache --load \
  --secret id=github_token,env=UPSTREAM_GITHUB_TOKEN \
  -t clonewolf/aria2ng:latest /Docker-aria2Ng/Dockerfile
```

两条构建命令均可配合上面的明文或隐藏输入方式使用。构建结束后可执行 `unset UPSTREAM_GITHUB_TOKEN` 清除当前终端中的变量；若使用 `sudo`，环境变量默认可能不会传递，请确保构建命令能读取该变量，或使用下述令牌文件方式。

也可以将令牌存入仅当前用户可读、位于仓库外的文件，并将参数替换为 `--secret id=github_token,src=/令牌文件路径`。不要将令牌文件放进构建上下文。未提供令牌时仍可直接运行 `sh /Docker-aria2Ng/Dockerfile/build.sh`，但会使用匿名请求。

## 📦 启动容器

```sh
docker run -d --name aria2ng \
  -p 6880:6880 -p 6800:6800 \
  -p 26881:26881/tcp -p 26881:26881/udp \
  -v "$PWD/config:/config" -v "$PWD/downloads:/downloads" \
  clonewolf/aria2ng
```

`build.sh` 使用 Docker Buildx 构建并加载本地镜像；缺少 Buildx 时，会为 Linux amd64 安装指定的 v0.11.2 插件到 `/root/.docker/cli-plugins`，这一步需要 root 用户、`curl` 和 `/root/.docker` Docker 配置目录。已安装插件则无需 root。额外的 Buildx 选项可直接传给脚本，例如 `sh /Docker-aria2Ng/Dockerfile/build.sh --progress=plain`。

镜像名称统一在 `build.sh` 的 `IMAGE_NAME` 中设置，可用 `sh /Docker-aria2Ng/Dockerfile/build.sh --print-image-name` 查看。Actions 和集成测试默认读取该名称；修改后运行容器时也应使用新名称。

在 GitHub Actions 中手动运行“构建镜像”，成功后按 Aria2 和 AriaNg 版本创建 Release（例如 `aria2-1.37.0-ariang-1.3.15`），附带 Linux amd64 镜像压缩包。两个版本均相同时会覆盖已有 Release 的镜像附件和说明；Release 说明包含构建源码提交、镜像内的 miniupnpc 软件包版本和本地构建命令。工作流会检查镜像中的 Aria2 版本和 AriaNg 文件与查询到的官方最新版一致，不一致时停止发布。下载后运行 `docker load -i aria2ng-linux-amd64.tar.gz` 导入镜像，再按上述命令启动。

Actions 使用仓库 Secret `UPSTREAM_GITHUB_TOKEN` 读取上游公开版本；发布 Release 仍使用 Actions 自带的 `GITHUB_TOKEN`。

### 发布到 Docker Hub

“构建镜像” Actions 在验证镜像后优先推送到 `clonewolf/aria2ng`；该仓库不存在或账号无写入权限时，自动改用 `DOCKERHUB_USERNAME/aria2ng`，并输出实际仓库。两个目标仓库至少要有一个已创建且账号具有写入权限；公开发布前请在 Docker Hub 确认仓库的可见性。配置 GitHub Actions secrets `DOCKERHUB_USERNAME` 和 `DOCKERHUB_TOKEN`，令牌需要仓库写入权限。

成功后发布 `latest` 和 `aria2-<Aria2版本>-ariang-<AriaNg版本>` 标签，更新该仓库简介，再创建或更新 GitHub Release。两个标签均可能覆盖已有内容。认证、网络或 Docker Hub 服务异常及推送失败不会触发切换；任何一步失败都会报错，之前已完成的推送不会自动撤销。

本地发布需要 Docker、curl 和 jq。先按上述方法构建镜像，再在 Bash 中执行（输入的 Docker Hub 令牌不会显示）：

```bash
export DOCKERHUB_USERNAME='Docker Hub 用户名'
read -r -s -p '请输入 Docker Hub 访问令牌: ' DOCKERHUB_TOKEN
echo
export DOCKERHUB_TOKEN
sh /Docker-aria2Ng/Dockerfile/publish.sh
unset DOCKERHUB_USERNAME DOCKERHUB_TOKEN
```

脚本使用临时 Docker 登录配置，并从镜像读取实际版本生成标签；旧镜像缺少版本信息时需先重新构建。Docker Hub 用户名或令牌首尾有空白时会警告并移除；内部含空白则拒绝发布，请修正保存的凭据。API 认证仍失败时，请检查用户名和令牌是否正确、有效，并确认其能访问 Docker Hub API。可传入本地镜像名作为第一个参数。需要发布到其他 Docker Hub 仓库时，可设置 `DOCKERHUB_REPOSITORY=用户名/仓库名`；该仓库应事先创建并授予账号写权限，指定其他仓库后不会自动切换。仓库简介来自 `Dockerfile/dockerhub-description.md`，每次发布会覆盖 Docker Hub 上已有的简介。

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
| `PEER_ID_PREFIX` | 未设置 | 可选的 BitTorrent Peer ID 前缀；未设置时使用 Aria2 默认值 |
| `PEER_AGENT` | 未设置 | 可选的 BitTorrent peer agent 标识；未设置时使用 Aria2 默认值 |
| `ENABLE_RECYCLE` | `true` | 是否将停止任务的未完成数据及 `.aria2` 文件移至 `/downloads/recycle` |
| `ENABLE_COMPLETED` | `true` | 是否将已完成的下载文件移至 `/downloads/completed` |
| `ENABLE_RESUME` | `true` | 是否续传未完成任务；设为 `false` 时不续传 |
| `UPNP_LIST` | 未设置 | 每行一条 UPnP 映射：别名、IPv4、内部端口、外部端口和协议（TCP、UDP 或 ALL）；设置后自动启用并追加到配置文件 |
| `UPNP_DEBUG` | `true` | 是否输出 upnpc 原始日志；设为 `false` 时仅输出映射过程及结果 |
| `UPNP_INTERVAL` | `600` | UPnP 映射重新发布间隔，单位为秒 |
| `BT_List_FILE` | `https://cf.trackerslist.com/best_aria2.txt` | 每次启动下载的 Tracker 列表地址；设为 `false` 禁用 |
| `ENABLE_HTTPS` | `false` | 设置为 `true` 启用网页 HTTPS |
| `ENABLE_WSS` | `false` | 设置为 `true` 让 RPC 使用 HTTPS/WSS（网页仍按 `ENABLE_HTTPS` 决定） |
| `CERT_FILE` | 无 | 容器内证书链文件的绝对路径 |
| `KEY_FILE` | 无 | 容器内证书私钥文件的绝对路径 |

修改端口时，同时调整 `docker run -p` 的容器端口。使用 HTTPS 或 WSS 时，将证书和私钥挂载到容器内并设置对应路径；任一文件不存在时会记录缺失路径并回退到 HTTP/WS。证书存在但无效时，启动会失败。

设置 `PEER_ID_PREFIX` 或 `PEER_AGENT` 后，容器会在启动时将其写入 Aria2 配置；不设置时保留 Aria2 默认值。更改环境变量后需重建容器才能生效。

`ENABLE_RECYCLE`、`ENABLE_COMPLETED` 和 `ENABLE_RESUME` 只接受 `true` 或 `false`。关闭回收或完成归档后，对应的目录移动功能不会执行；关闭续传后，Aria2 仍会保存任务会话，但重启后不会续传未完成任务。

BitTorrent Local Peer Discovery 固定启用（Aria2 配置为 `bt-enable-lpd=true`）。UPnP 配置保存在 `/config/upnp/upnp.conf`，首次启动会创建示例文件，默认禁用；不设置 `UPNP_LIST` 时，可自行编辑该文件中的 `UPNP_ENABLED` 和映射条目。设置 `UPNP_LIST` 后会强制启用：当条目的名称、IP 和协议与已有配置相同时，会更新该映射的内部和外部端口；否则作为新映射追加，同一条目不会重复写入。协议支持 `TCP`、`UDP` 和 `ALL`；`ALL` 会分别创建 TCP 与 UDP 映射。示例条目如下：

```text
UPNP_ENABLED=true
Aria2-BT-Peer,192.168.1.100,26881,26881,TCP
Aria2-BT-DHT,192.168.1.100,26881,26881,UDP
```

配置环境变量时，每行一个条目，例如在 Compose 中：

```yaml
environment:
  UPNP_LIST: |-
    Aria2-BT-Peer,192.168.1.100,26881,26881,TCP
    Aria2-BT-DHT,192.168.1.100,26881,26881,UDP
```

UPnP 映射在容器启动时创建，之后每隔 `UPNP_INTERVAL` 秒重新发布一次（默认 600 秒，即 10 分钟），包括重试失败的映射。首次发布和应用初始化完成后开始计时，之后每轮发布完成后重新计时；间隔接受 1 至 2147483647 的整数秒，值无效时记录警告并使用默认值。每轮重新读取配置，设置了 `UPNP_LIST` 时仍会按环境变量启用和更新映射。请确保条目中的 IP 和端口可由网关访问。Docker bridge 网络可能无法发现网关的 SSDP 服务，遇到发现失败时需为容器配置合适的网络（例如 `network_mode: host`）。`UPNP_DEBUG` 默认启用，会输出 upnpc 的标准输出和错误；设为 `false` 后仅输出每条映射的开始、成功或失败及退出码。单条映射失败不会导致容器退出，并会继续尝试其他映射；排查问题可开启 `UPNP_DEBUG`。映射成功不代表目标服务或端口一定可连接。

配置条目的格式、别名、IP、端口或协议有误时，日志会显示来源、行号、原始条目和原因，并跳过错误条目、继续处理其他条目。无效的 `UPNP_LIST` 条目不会写入配置文件；有效条目会追加或更新相同名称、IP 和协议的现有映射。`UPNP_DEBUG` 值无效时会记录警告并按 `true` 处理。配置文件的启用状态缺失、无效或重复，或者文件无法读写时，会记录错误并跳过本轮 UPnP 发布，而不会因此使容器退出；修复配置后会在下一轮重试。

也可独立构建并运行 `clonewolf/upnp` 镜像：

```sh
sh /Docker-aria2Ng/Dockerfile/UPnP/build.sh
docker run -d --name upnp --network host \
  -v "$PWD/config:/config" \
  clonewolf/upnp:latest
```

独立镜像读取相同的 `/config/upnp/upnp.conf`、`UPNP_LIST`、`UPNP_DEBUG` 和 `UPNP_INTERVAL` 环境变量；无论是否启用 UPnP，容器都会保持运行。

`/config/Aria2/best_aria2.txt` 是基础及当前 Tracker 列表：首次启动时若该文件不存在，会从镜像复制仓库中的 `Dockerfile/best_aria2.txt`。每次启动时，`BT_List_FILE` 非 `false` 就会下载更新；每次最多等待 5 秒，下载失败或列表无有效地址时重试一次。成功后把提取并规范化的有效地址写回该文件，使之保持最新；失败则保留并使用文件现有内容。支持逗号/空白分隔、逐行 URL、项目符号和 Markdown 链接等常见格式，并剔除不支持的地址（如 WebSocket Tracker）。设置 `BT_List_FILE=false` 会完全跳过网络下载，只校验并使用该文件，方便手动维护，不会覆盖文件内容；文件缺失时会恢复镜像内列表。基础列表取自 [TrackersListCollection](https://github.com/XIU2/TrackersListCollection) 的 `best_aria2.txt`，按 GPL-3.0 发布；许可证随镜像保存在 `/usr/share/licenses/aria2ng/bt-tracker-LICENSE`。

RPC 协议规则：
- `ENABLE_HTTPS=true` 且 `CERT_FILE`、`KEY_FILE` 均有效：网页使用 HTTPS，RPC 使用 HTTPS/WSS，忽略 `ENABLE_WSS=false`。
- 未正确启用 HTTPS，但 `ENABLE_WSS=true` 且证书和私钥均有效：网页使用 HTTP，RPC 使用 HTTPS/WSS。
- 其他情况：RPC 使用 HTTP/WS。

启用 WSS 后，RPC 端口只接受加密连接。

`/config/Aria2` 保存生成的 Aria2 配置、RPC 密钥、任务会话和 DHT 数据；`/config/AriaNg` 保存生成的网页服务器配置。配置文件由环境变量在每次启动时生成，请勿直接修改。`/downloads` 保存下载文件及其 `.aria2` 断点文件。任务会话每 30 秒和正常停止时保存；在 `ENABLE_RESUME=true` 时，使用 Docker 正常停止容器后可在重启时继续未完成的任务。

未启用 WSS 时，RPC 端口是未加密的 HTTP/WebSocket，RPC 密钥不提供传输加密；需要公网访问 RPC 时请启用 WSS，不需要时不要发布 `6800` 端口，并限制网络访问。网页本身不设登录验证。

构建后可运行 `sh tests/integration.sh` 验证启动、持久化和 HTTPS；测试会创建并清理专用容器及数据卷。也可通过参数指定要测试的镜像。

UPnP 配置与映射脚本可通过 `sh tests/upnp.sh` 单独测试。
构建两种镜像后，可运行 `sh tests/upnp-integration.sh` 检查网关不可达时的容器行为；也可依次指定独立镜像和 Aria2 镜像名称。
