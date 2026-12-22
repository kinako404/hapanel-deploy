# HAPanel 一键部署

HAPanel 控制面板（SQLite 版）的安装脚本与预编译发布包。节点端 bifrost 由面板提供，无需单独下载；节点安装脚本按节点的 CPU 架构自动选择 amd64 或 arm64 版（v1.2.20 起）。

要求：面板服务器 Debian / Ubuntu，x86_64，systemd，root。节点服务器 Debian / Ubuntu，x86_64 或 arm64（aarch64）。

## 安装

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/kinako404/hapanel-deploy/main/install.sh)
```

系统没有 curl 时先运行 `apt-get update && apt-get install -y curl`。

按提示填写（直接回车使用默认值）。完成后会输出面板地址、用户名和密码。
安装时会默认下载 IP 库（约 87 MB），并建好四个预设网段集合（移动、联通、电信、海外），见下文「IP 库」「预设网段集合」。

下一步：用浏览器打开面板 → 节点 → 添加节点 → 复制该节点的安装命令，到节点服务器上以 root 运行。
节点安装命令里的面板地址取自浏览器地址栏，请用节点能访问到的公网 IP 或域名打开面板后再复制。

### 参数

| 参数 | 环境变量 | 默认 | 说明 |
|---|---|---|---|
| `-d, --dir` | `HAPANEL_DIR` | `/opt/hapanel` | 安装目录 |
| `-p, --port` | `HAPANEL_PORT` | `6151` | 面板端口 |
| `-u, --user` | `HAPANEL_USER` | `admin` | 登录用户名 |
| `-P, --password` | `HAPANEL_PASSWORD` | 随机 16 位 | 登录密码 |
| `-t, --token` | `HAPANEL_TOKEN` | 随机 32 位 | 节点通信令牌 `comm_token` |
| `-v, --version` | `HAPANEL_VERSION` | 最新 | 指定版本，如 `v1.1.7` |
| `--ipdb` | `HAPANEL_IPDB` | 安装时 `default` | IP 库 xdb 的路径或 URL（可为 .gz），`default` = 本项目提供的 IP 库，见下文 |
| `--no-ipdb` | `HAPANEL_IPDB=none` | | 安装时不下载 IP 库 |
| `--no-presets` | `HAPANEL_PRESETS=0` | | 安装时不建预设网段集合 |
| `--package` | `HAPANEL_PACKAGE` | 无 | 使用本地发布包（离线安装） |
| `-y, --yes` | `HAPANEL_YES=1` | | 不询问，直接使用参数 / 默认值 |

非交互安装示例：

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/kinako404/hapanel-deploy/main/install.sh) \
  -y --port 6151 --user admin --password 'YourStrongPass'
```

已安装时脚本会拒绝重复安装，请使用 `update`。

## 更新

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/kinako404/hapanel-deploy/main/install.sh) update
# 指定版本: ... update --version v1.1.7
```

只替换程序（server、web、bifrost），保留 `config.yaml`、`data.sql`、`.jwt_secret`、`data/`。
更新前会停止服务并把旧程序和数据库备份到 `<安装目录>/backup/<时间>/`（保留最近 5 份）；新版本启动失败会自动回滚。
面板更新后，节点上的 bifrost 可在面板中推送更新。

## 卸载

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/kinako404/hapanel-deploy/main/install.sh) uninstall
# 连同配置和数据库一起删除: ... uninstall --purge
```

不加 `--purge` 时保留配置和数据，之后运行 `update` 即可原样恢复。

## 文件与服务

```
/opt/hapanel/
├── config.yaml        配置（含密码和令牌，权限 600）
├── data.sql           SQLite 数据库
├── .jwt_secret        登录令牌签名密钥（自动生成）
├── data/              IP 库
├── server/hapanel-server
├── web/build/         前端，以及节点安装脚本 /install.sh
├── bin/bifrost        节点程序（amd64），由 /download/bifrost 提供
├── bin/bifrost-arm64  节点程序（arm64），由 /download/bifrost?arch=arm64 提供
└── backup/            更新时的备份
```

- 服务：`systemctl status|restart hapanel-server`，日志：`journalctl -u hapanel-server -f`
- 修改 `config.yaml`（端口、用户名、密码等）后需 `systemctl restart hapanel-server`

## 防火墙

放行面板端口（默认 TCP 6151），节点需要能访问它。例如：

```bash
ufw allow 6151/tcp
```

云服务器还需在安全组中放行。

## 反向代理

可以在面板前加 Nginx / Caddy 做 HTTPS。注意：

- 需要转发 WebSocket（`/api/ws/`）。
- `config.yaml` 的 `trusted_proxies` 默认只信任本机（`127.0.0.1`、`::1`），同机反代无需修改。反代或 CDN 在其他机器时，把它们的 IP 加进去并重启，否则面板拿到的客户端 IP 都是代理的 IP（登录失败限速会按代理 IP 计算）。
- 节点安装命令使用浏览器中的面板地址，通过域名访问面板时节点也会通过该域名连接。

Nginx 示例：

```nginx
location / {
    proxy_pass http://127.0.0.1:6151;
    proxy_http_version 1.1;
    proxy_set_header Upgrade $http_upgrade;
    proxy_set_header Connection "upgrade";
    proxy_set_header Host $host;
    proxy_set_header X-Real-IP $remote_addr;
    proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
    proxy_read_timeout 3600s;
}
```

## 备份

需要备份的是 `config.yaml`、`data.sql` 和 `.jwt_secret`：

```bash
systemctl stop hapanel-server
tar -czf hapanel-backup-$(date +%F).tar.gz -C /opt/hapanel config.yaml data.sql .jwt_secret
systemctl start hapanel-server
```

恢复：先安装面板，停止服务，把这些文件放回安装目录，再启动。

## IP 库

「网段集合」可以按 国家 + 运营商 从 ip2region 的 IPv4 xdb 中提取网段。

本项目在 Release [`ipdb`](https://github.com/kinako404/hapanel-deploy/releases/tag/ipdb) 中提供一份 ip2region **标准版** IPv4 IP 库（`base_standard_v4.xdb.gz`，解压后约 272 MB，附 `.sha256`）。**全新安装时默认下载并安装**，校验 sha256 后解压到 `<安装目录>/data/base_standard_v4.xdb`；下载失败只给出警告，面板照常安装（网段集合只能使用手填网段）。不需要时加 `--no-ipdb`。

`update` 默认不动 IP 库。已安装的面板补装或换成本项目的 IP 库：

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/kinako404/hapanel-deploy/main/install.sh) update --ipdb default
```

使用自己的 IP 库：

面板只支持 ip2region **标准版**格式的 xdb（每条记录 6 个字段：`国家|省份|城市|区县|运营商|ISO`）。
github.com/lionsoul2014/ip2region 中免费的 `ip2region_v4.xdb` 是 5 个字段（`国家|省份|城市|运营商|ISO`），**不兼容**，用它生成会报错（`--ipdb` 检测到非 6 字段时会给出警告）。

```bash
# 安装时
... install.sh --ipdb /path/to/base_standard_v4.xdb      # 也可以是 https:// URL 或 .gz
# 已安装后
... install.sh update --ipdb /path/to/base_standard_v4.xdb
# 或直接复制到 /opt/hapanel/data/base_standard_v4.xdb（面板会自动重新加载）
```

## 预设网段集合

全新安装时脚本会登录面板，建好四个网段集合，可以直接在分流规则里选用：

| 名称 | 内容 |
|---|---|
| 移动 | 中国大陆移动（按 IP 库提取，不含港澳台） |
| 联通 | 中国大陆联通（含 IP 库里的各种英文/别名写法） |
| 电信 | 中国大陆电信（含 IP 库里的各种英文/别名写法） |
| 海外 | 全部公网 IPv4 减去中国大陆，港澳台算海外 |

- 移动、联通、电信按 IP 库提取，更换 IP 库后面板会自动重新生成；没有 IP 库时它们是空集合。
- 「海外」是手填网段：`0.0.0.0/0` 减去约 1 万条中国大陆网段（从本项目的 IP 库导出），更换 IP 库后不会自动更新。
- 中国大陆的其他运营商（教育网、广电等）不在这四个集合里。
- 不需要时加 `--no-presets`。已安装的面板补建（已有同名集合的跳过）：

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/kinako404/hapanel-deploy/main/install.sh) presets
```

预设的定义在仓库的 `presets/` 目录，是面板「新建网段集合」接口的请求内容。

## 发布包

Release 中的 `hapanel-panel-linux-amd64.tar.gz` 包含 `VERSION`、`server/hapanel-server`、`web/build/`、`bin/bifrost`、`bin/bifrost-arm64`（v1.2.20 起），附带 `.sha256`，安装脚本下载后会校验。
