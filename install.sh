#!/bin/bash
# HAPanel 面板一键安装 / 更新 / 卸载（Debian / Ubuntu x86_64）
# https://github.com/kinako404/hapanel-deploy
set -euo pipefail

REPO=${HAPANEL_REPO:-kinako404/hapanel-deploy}
PKG_NAME=hapanel-panel-linux-amd64.tar.gz
SERVICE=hapanel-server
UNIT_FILE=/etc/systemd/system/$SERVICE.service
DEFAULT_DIR=/opt/hapanel
IPDB_REL=data/base_standard_v4.xdb
IPDB_DEFAULT_URL=https://github.com/$REPO/releases/download/ipdb/base_standard_v4.xdb.gz
RAW_BASE=https://raw.githubusercontent.com/$REPO/main
PRESET_FILES=(01-mobile.json 02-unicom.json 03-telecom.json 04-overseas.json)
SELF_CMD="bash <(curl -fsSL $RAW_BASE/install.sh)"
SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" 2>/dev/null && pwd || true)

ACTION=install
DIR=${HAPANEL_DIR:-}
PORT=${HAPANEL_PORT:-}
ADMIN_USER=${HAPANEL_USER:-}
ADMIN_PASS=${HAPANEL_PASSWORD:-}
COMM_TOKEN=${HAPANEL_TOKEN:-}
WANT_VERSION=${HAPANEL_VERSION:-}
IPDB=${HAPANEL_IPDB:-}
PACKAGE=${HAPANEL_PACKAGE:-}
ASSUME_YES=${HAPANEL_YES:-0}
PRESETS=${HAPANEL_PRESETS:-1}
PURGE=0

if [[ -t 1 ]]; then
  C_RED=$'\e[31m' C_GREEN=$'\e[32m' C_YELLOW=$'\e[33m' C_RESET=$'\e[0m'
else
  C_RED='' C_GREEN='' C_YELLOW='' C_RESET=''
fi
info() { echo "${C_GREEN}==>${C_RESET} $*"; }
warn() { echo "${C_YELLOW}警告:${C_RESET} $*" >&2; }
die() { echo "${C_RED}错误:${C_RESET} $*" >&2; exit 1; }

usage() {
  cat <<EOF
用法:
  bash install.sh [install] [选项]     安装面板
  bash install.sh update [选项]        更新到最新（或指定）版本，保留配置与数据
  bash install.sh uninstall [--purge]  卸载（默认保留数据，--purge 全部删除）
  bash install.sh presets              给已安装的面板补建预设网段集合（移动、联通、电信、海外）

选项:
  -d, --dir DIR          安装目录（默认 $DEFAULT_DIR）
  -p, --port PORT        面板端口（默认 6151）
  -u, --user NAME        登录用户名（默认 admin）
  -P, --password PASS    登录密码（默认随机生成）
  -t, --token TOKEN      节点通信令牌 comm_token（默认随机生成）
  -v, --version VER      版本，如 v1.1.7（默认最新）
      --ipdb PATH|URL    IP 库 xdb（ip2region 标准版 6 字段格式，可为 .gz）；
                         default = 本项目提供的 IP 库（安装时默认使用）
      --no-ipdb          安装时不下载 IP 库
      --no-presets       安装时不建预设网段集合
      --package PATH     使用本地发布包（离线安装）
  -y, --yes              不询问，全部使用参数或默认值
      --purge            卸载时同时删除配置和数据
  -h, --help             显示帮助

环境变量: HAPANEL_DIR HAPANEL_PORT HAPANEL_USER HAPANEL_PASSWORD HAPANEL_TOKEN
          HAPANEL_VERSION HAPANEL_IPDB（none = 不下载）HAPANEL_PACKAGE
          HAPANEL_PRESETS=0 HAPANEL_YES=1
EOF
}

need_arg() { [[ $# -ge 2 && -n "$2" ]] || die "$1 需要一个参数"; }

while [[ $# -gt 0 ]]; do
  case $1 in
    install|update|uninstall|presets) ACTION=$1; shift ;;
    -d|--dir)      need_arg "$@"; DIR=$2; shift 2 ;;
    -p|--port)     need_arg "$@"; PORT=$2; shift 2 ;;
    -u|--user)     need_arg "$@"; ADMIN_USER=$2; shift 2 ;;
    -P|--password) need_arg "$@"; ADMIN_PASS=$2; shift 2 ;;
    -t|--token)    need_arg "$@"; COMM_TOKEN=$2; shift 2 ;;
    -v|--version)  need_arg "$@"; WANT_VERSION=$2; shift 2 ;;
    --ipdb)        need_arg "$@"; IPDB=$2; shift 2 ;;
    --no-ipdb)     IPDB=none; shift ;;
    --no-presets)  PRESETS=0; shift ;;
    --package)     need_arg "$@"; PACKAGE=$2; shift 2 ;;
    -y|--yes)      ASSUME_YES=1; shift ;;
    --purge)       PURGE=1; shift ;;
    -h|--help)     usage; exit 0 ;;
    *) usage >&2; die "未知参数: $1" ;;
  esac
done

INTERACTIVE=0
if [[ "$ASSUME_YES" != 1 ]] && { : </dev/tty; } 2>/dev/null; then
  INTERACTIVE=1
fi

ask() { # ask 变量名 提示 默认值
  local reply
  if [[ $INTERACTIVE == 1 ]]; then
    read -r -p "$2 [${3:-留空随机生成}]: " reply </dev/tty || true
    printf -v "$1" '%s' "${reply:-$3}"
  else
    printf -v "$1" '%s' "$3"
  fi
}

confirm() {
  local reply
  [[ $INTERACTIVE == 1 ]] || return 0
  read -r -p "$1 [y/N]: " reply </dev/tty || true
  [[ $reply == [yY] || $reply == [yY][eE][sS] ]]
}

rand_str() {
  local s=''
  while [[ ${#s} -lt $1 ]]; do
    s+=$(od -An -N64 -tu1 /dev/urandom | awk -v a=ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789 '
      { for (i = 1; i <= NF; i++) { n = length(a); if ($i < 256 - 256 % n) printf "%s", substr(a, $i % n + 1, 1) } }')
  done
  echo "${s:0:$1}"
}

check_system() {
  [[ $EUID -eq 0 ]] || die "请使用 root 运行"
  [[ "$(uname -m)" == x86_64 ]] || die "只支持 x86_64，当前为 $(uname -m)"
  local id='' like=''
  if [[ -r /etc/os-release ]]; then
    id=$(sed -n 's/^ID=//p' /etc/os-release | tr -d '"')
    like=$(sed -n 's/^ID_LIKE=//p' /etc/os-release | tr -d '"')
  fi
  [[ $id == debian || $id == ubuntu || $like == *debian* ]] || die "只支持 Debian / Ubuntu"
  [[ -d /run/systemd/system ]] || die "需要 systemd"
}

install_deps() {
  local missing=() c
  for c in curl tar gzip sha256sum; do
    command -v "$c" >/dev/null 2>&1 || missing+=("$c")
  done
  [[ ${#missing[@]} -eq 0 ]] && return 0
  info "安装依赖: curl tar gzip ca-certificates"
  export DEBIAN_FRONTEND=noninteractive
  apt-get update -qq
  apt-get install -y -qq curl tar gzip ca-certificates coreutils >/dev/null
}

port_in_use() {
  command -v ss >/dev/null 2>&1 || return 1
  [[ -n "$(ss -Hltn "sport = :$1" 2>/dev/null)" ]]
}

valid_port() { [[ $1 =~ ^[0-9]+$ ]] && (( $1 >= 1 && $1 <= 65535 )); }

# 从已安装的 systemd 单元推断安装目录
detect_dir() {
  [[ -n "$DIR" ]] && return 0
  local wd=''
  if [[ -f $UNIT_FILE ]]; then
    wd=$(sed -n 's/^WorkingDirectory=//p' "$UNIT_FILE" | head -n1)
  fi
  if [[ -n "$wd" ]]; then
    DIR=$(dirname "$wd")
  else
    DIR=$DEFAULT_DIR
  fi
}

normalize_dir() {
  [[ $DIR == /* ]] || die "安装目录必须是绝对路径: $DIR"
  DIR=${DIR%/}
  [[ -n "$DIR" && "$DIR" != / ]] || die "安装目录不能是 /"
}

TMP=''
IPDB_WORK=''
cleanup() {
  [[ -n "$TMP" ]] && rm -rf "$TMP"
  [[ -n "$IPDB_WORK" ]] && rm -rf "$IPDB_WORK"
  return 0
}
trap cleanup EXIT

# 下载并校验发布包，解压到 $TMP/pkg
fetch_package() {
  TMP=$(mktemp -d)
  local tgz=$TMP/$PKG_NAME base
  if [[ -n "$PACKAGE" ]]; then
    [[ -f "$PACKAGE" ]] || die "发布包不存在: $PACKAGE"
    cp "$PACKAGE" "$tgz"
    if [[ -f "$PACKAGE.sha256" ]]; then
      cp "$PACKAGE.sha256" "$tgz.sha256"
    fi
  else
    if [[ -n "$WANT_VERSION" ]]; then
      [[ $WANT_VERSION == v* ]] || WANT_VERSION=v$WANT_VERSION
      base=https://github.com/$REPO/releases/download/$WANT_VERSION
    else
      base=https://github.com/$REPO/releases/latest/download
    fi
    info "下载 $base/$PKG_NAME"
    curl -fL --retry 3 --connect-timeout 15 -sS -o "$tgz" "$base/$PKG_NAME" || die "下载失败"
    curl -fL --retry 3 --connect-timeout 15 -sS -o "$tgz.sha256" "$base/$PKG_NAME.sha256" || die "下载校验文件失败"
  fi
  if [[ -f "$tgz.sha256" ]]; then
    (cd "$TMP" && sha256sum -c --status "$PKG_NAME.sha256") || die "sha256 校验失败，发布包可能损坏"
    info "sha256 校验通过"
  else
    warn "没有 $PACKAGE.sha256，跳过校验"
  fi
  mkdir -p "$TMP/pkg"
  tar -xzf "$tgz" -C "$TMP/pkg" --no-same-owner
  local f
  for f in VERSION server/hapanel-server web/build/index.html web/build/install.sh bin/bifrost; do
    [[ -e "$TMP/pkg/$f" ]] || die "发布包缺少 $f"
  done
  PKG_VERSION=$(head -n1 "$TMP/pkg/VERSION")
}

# 把 $TMP/pkg 中的程序文件放入 $DIR（不触碰配置和数据）
place_files() {
  mkdir -p "$DIR/server" "$DIR/web" "$DIR/bin" "$DIR/data"
  install -m 755 "$TMP/pkg/server/hapanel-server" "$DIR/server/hapanel-server.new"
  mv -f "$DIR/server/hapanel-server.new" "$DIR/server/hapanel-server"
  install -m 755 "$TMP/pkg/bin/bifrost" "$DIR/bin/bifrost.new"
  mv -f "$DIR/bin/bifrost.new" "$DIR/bin/bifrost"
  # arm64 节点用的 bifrost（v1.2.20 起的发布包才有）；包里没有时删掉旧的，免得与 amd64 版版本不一致
  if [[ -f "$TMP/pkg/bin/bifrost-arm64" ]]; then
    install -m 755 "$TMP/pkg/bin/bifrost-arm64" "$DIR/bin/bifrost-arm64.new"
    mv -f "$DIR/bin/bifrost-arm64.new" "$DIR/bin/bifrost-arm64"
  else
    rm -f "$DIR/bin/bifrost-arm64"
  fi
  rm -rf "$DIR/web/build.new"
  cp -a "$TMP/pkg/web/build" "$DIR/web/build.new"
  rm -rf "$DIR/web/build"
  mv "$DIR/web/build.new" "$DIR/web/build"
  install -m 644 "$TMP/pkg/VERSION" "$DIR/VERSION"
}

ipdb_fail() { # 默认 IP 库失败只警告（面板没有 IP 库也能用），用户指定的 IP 库失败则退出
  if [[ $IPDB == default ]]; then
    warn "$1；跳过 IP 库，之后可运行: $SELF_CMD update --ipdb default"
    return 0
  fi
  die "$1"
}

# 安装 IP 库：IPDB 为空或 none 时跳过；default 为本项目 Release 中的 IP 库（带 sha256 校验）；.gz 自动解压
install_ipdb() {
  [[ -n "$IPDB" && $IPDB != none ]] || return 0
  local dst=$DIR/$IPDB_REL src=$IPDB name
  [[ $IPDB == default ]] && src=$IPDB_DEFAULT_URL
  mkdir -p "$(dirname "$dst")"
  # 放在安装目录里解压：/tmp 可能是容量很小的内存盘
  IPDB_WORK=$(mktemp -d "$(dirname "$dst")/.ipdb.XXXXXX")
  name=$(basename "${src%%\?*}")
  [[ -n $name ]] || name=ipdb.xdb
  if [[ $src =~ ^https?:// ]]; then
    info "下载 IP 库 $src"
    curl -fL --retry 3 --connect-timeout 15 -sS -o "$IPDB_WORK/$name" "$src" || { ipdb_fail "IP 库下载失败"; return 0; }
    if [[ $IPDB == default ]]; then
      curl -fL --retry 3 --connect-timeout 15 -sS -o "$IPDB_WORK/$name.sha256" "$src.sha256" || { ipdb_fail "IP 库校验文件下载失败"; return 0; }
      (cd "$IPDB_WORK" && sha256sum -c --status "$name.sha256") || { ipdb_fail "IP 库 sha256 校验失败"; return 0; }
    fi
  else
    [[ -f "$src" ]] || die "IP 库不存在: $src"
    cp "$src" "$IPDB_WORK/$name"
  fi
  if [[ $name == *.gz ]]; then
    gzip -dc "$IPDB_WORK/$name" > "$IPDB_WORK/ipdb.xdb" || { ipdb_fail "IP 库解压失败"; return 0; }
  else
    mv "$IPDB_WORK/$name" "$IPDB_WORK/ipdb.xdb"
  fi
  local fields
  fields=$(xdb_fields "$IPDB_WORK/ipdb.xdb")
  if [[ $fields == 0 ]]; then
    ipdb_fail "$IPDB 不是有效的 ip2region xdb 文件"
    return 0
  fi
  mv -f "$IPDB_WORK/ipdb.xdb" "$dst"
  rm -rf "$IPDB_WORK"
  IPDB_WORK=''
  info "IP 库已放到 $dst"
  if [[ $fields != 6 ]]; then
    warn "该 IP 库每条记录 $fields 个字段，面板需要 ip2region 标准版的 6 字段格式，按运营商提取网段会失败（见 README「IP 库」）"
  fi
}

# 输出 xdb 第一条记录的字段数，无法解析时输出 0
xdb_fields() {
  local start len ptr region
  start=$(od -An -tu4 -j8 -N4 "$1" 2>/dev/null | tr -d ' ')
  [[ $start =~ ^[0-9]+$ ]] || { echo 0; return; }
  len=$(od -An -tu2 -j$((start + 8)) -N2 "$1" 2>/dev/null | tr -d ' ')
  ptr=$(od -An -tu4 -j$((start + 10)) -N4 "$1" 2>/dev/null | tr -d ' ')
  [[ $len =~ ^[0-9]+$ && $ptr =~ ^[0-9]+$ && $len -gt 0 ]] || { echo 0; return; }
  region=$(dd if="$1" bs=4096 iflag=skip_bytes,count_bytes skip="$ptr" count="$len" status=none 2>/dev/null)
  [[ -n $region ]] || { echo 0; return; }
  local bars=${region//[^|]/}
  echo $(( ${#bars} + 1 ))
}

yaml_quote() { local s=${1//\'/\'\'}; printf "'%s'" "$s"; }

write_config() {
  umask 077
  cat > "$DIR/config.yaml" <<EOF
listen_port: $PORT
username: $(yaml_quote "$ADMIN_USER")
password: $(yaml_quote "$ADMIN_PASS")
comm_token: $(yaml_quote "$COMM_TOKEN")
sqlite_file: ../data.sql
agent_path: ""
bifrost_path: $(yaml_quote "$DIR/bin/bifrost")
ipdb_path: ../$IPDB_REL
trusted_proxies:
  - "127.0.0.1"
  - "::1"
EOF
  chmod 600 "$DIR/config.yaml"
  umask 022
}

write_unit() {
  cat > "$UNIT_FILE" <<EOF
[Unit]
Description=HAPanel Server
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
WorkingDirectory=$DIR/server
ExecStart=$DIR/server/hapanel-server
Environment=GIN_MODE=release
Restart=always
RestartSec=3
LimitNOFILE=1048576

[Install]
WantedBy=multi-user.target
EOF
  systemctl daemon-reload
}

config_port() { sed -n 's/^listen_port:[[:space:]]*\([0-9]*\).*/\1/p' "$DIR/config.yaml" | head -n1; }

# yaml_get KEY：读取 config.yaml 顶层的标量值（单引号、双引号或不加引号）
yaml_get() {
  local line v
  line=$(grep -m1 "^$1:" "$DIR/config.yaml") || return 1
  v=${line#*:}
  v=${v#"${v%%[![:space:]]*}"}
  case $v in
    \'*) v=${v#\'}; v=${v%\'*}; v=${v//\'\'/\'} ;;
    \"*) v=${v#\"}; v=${v%\"*} ;;
    *) v=${v%%[[:space:]]#*}; v=${v%"${v##*[![:space:]]}"} ;;
  esac
  printf '%s' "$v"
}

json_str() {
  local s=${1//\\/\\\\}
  s=${s//\"/\\\"}
  s=${s//$'\t'/\\t}
  printf '"%s"' "$s"
}

# 取预设文件：脚本旁有 presets/ 时用本地的，否则从仓库下载
preset_file() {
  local f=$1 out=$2
  if [[ -n $SCRIPT_DIR && -f $SCRIPT_DIR/presets/$f ]]; then
    cp "$SCRIPT_DIR/presets/$f" "$out"
  else
    curl -fL --retry 3 --connect-timeout 15 -sS -o "$out" "$RAW_BASE/presets/$f"
  fi
}

# 登录面板并建预设网段集合（移动、联通、电信、海外）；已有同名集合的跳过。失败只警告，不影响安装结果。
create_presets() {
  local port user pass api token resp code body f work name created=0 skipped=0 failed=0
  port=$(config_port)
  user=$(yaml_get username) || true
  pass=$(yaml_get password) || true
  [[ -n $port && -n $user && -n $pass ]] || { warn "读不到 $DIR/config.yaml 中的端口、用户名或密码，跳过预设网段集合"; return 0; }
  api=http://127.0.0.1:$port/api
  if ! wait_http "$port"; then
    warn "面板没有响应，跳过预设网段集合"
    return 0
  fi
  resp=$(curl -sS --max-time 15 -H 'Content-Type: application/json' \
    --data-binary "{\"username\":$(json_str "$user"),\"password\":$(json_str "$pass")}" "$api/login" 2>/dev/null || true)
  token=$(printf '%s' "$resp" | sed -n 's/.*"token":"\([^"]*\)".*/\1/p')
  [[ -n $token ]] || { warn "登录面板失败，跳过预设网段集合: ${resp:-无响应}"; return 0; }
  work=$(mktemp -d)
  info "建立预设网段集合（按 IP 库提取网段，需要几秒到几十秒）"
  for f in "${PRESET_FILES[@]}"; do
    if ! preset_file "$f" "$work/$f"; then
      warn "下载预设 $f 失败"; failed=$((failed + 1)); continue
    fi
    name=$(sed -n 's/^  "name": "\([^"]*\)".*/\1/p' "$work/$f" | head -n1)
    code=$(curl -sS --max-time 300 -o "$work/resp" -w '%{http_code}' -H 'Content-Type: application/json' \
      -H "Authorization: Bearer $token" --data-binary "@$work/$f" "$api/netsets" 2>/dev/null || true)
    body=$(cat "$work/resp" 2>/dev/null || true)
    case $code in
      200)
        created=$((created + 1))
        if [[ $body == *'"warning":"'* ]]; then
          warn "网段集合「$name」: $(printf '%s' "$body" | sed -n 's/.*"warning":"\([^"]*\)".*/\1/p')"
        else
          echo "  网段集合「$name」: $(printf '%s' "$body" | sed -n 's/.*"range_count":\([0-9]*\).*/\1/p') 段"
        fi
        ;;
      409) skipped=$((skipped + 1)); echo "  网段集合「$name」已存在，跳过" ;;
      *) failed=$((failed + 1)); warn "网段集合「$name」建立失败（HTTP ${code:-无}）: $body" ;;
    esac
  done
  rm -rf "$work"
  info "预设网段集合：新建 $created，已存在 $skipped，失败 $failed"
}

do_presets() {
  check_system
  detect_dir
  normalize_dir
  [[ -f $DIR/config.yaml ]] || die "$DIR 下没有找到已安装的面板（缺少 config.yaml）"
  systemctl is-active --quiet "$SERVICE" || die "面板服务没有运行: systemctl start $SERVICE"
  if [[ ! -f $DIR/$IPDB_REL ]]; then
    warn "没有找到 $DIR/$IPDB_REL：移动、联通、电信会是空集合。先运行: $SELF_CMD update --ipdb default"
  fi
  create_presets
}

wait_http() {
  for _ in $(seq 1 30); do
    if curl -fs -o /dev/null --max-time 3 "http://127.0.0.1:$1/"; then
      return 0
    fi
    sleep 1
  done
  return 1
}

public_ip() {
  local ip
  ip=$(curl -fsS4 --max-time 5 https://api.ipify.org 2>/dev/null || true)
  if [[ ! $ip =~ ^[0-9.]+$ ]]; then
    ip=$(hostname -I 2>/dev/null | awk '{print $1}')
  fi
  echo "${ip:-<服务器IP>}"
}

do_install() {
  check_system
  [[ -n "$DIR" ]] || ask DIR "安装目录" "$DEFAULT_DIR"
  normalize_dir
  if [[ -f $UNIT_FILE || -f $DIR/config.yaml || -f $DIR/server/hapanel-server ]]; then
    die "检测到已有安装（$UNIT_FILE 或 $DIR/config.yaml）。
  更新（或卸载后保留数据重装）请运行: $SELF_CMD update
  全新安装请先运行: $SELF_CMD uninstall --purge"
  fi

  while :; do
    [[ -n "$PORT" ]] || ask PORT "面板端口" 6151
    if ! valid_port "$PORT"; then
      [[ $INTERACTIVE == 1 ]] || die "端口无效: $PORT"
      warn "端口无效: $PORT"; PORT=''; continue
    fi
    if port_in_use "$PORT"; then
      [[ $INTERACTIVE == 1 ]] || die "端口 $PORT 已被占用，请用 --port 指定其他端口"
      warn "端口 $PORT 已被占用"; PORT=''; continue
    fi
    break
  done
  [[ -n "$ADMIN_USER" ]] || ask ADMIN_USER "登录用户名" admin
  [[ $ADMIN_USER =~ ^[A-Za-z0-9_.@-]+$ ]] || die "用户名只能包含字母、数字和 _ . @ -"
  [[ -n "$ADMIN_PASS" ]] || ask ADMIN_PASS "登录密码" ""
  [[ -n "$ADMIN_PASS" ]] || ADMIN_PASS=$(rand_str 16)
  [[ $ADMIN_PASS != *$'\n'* ]] || die "密码不能包含换行"
  (( ${#ADMIN_PASS} >= 8 )) || warn "密码少于 8 位，建议使用更长的密码"
  [[ -n "$COMM_TOKEN" ]] || COMM_TOKEN=$(rand_str 32)
  [[ $COMM_TOKEN =~ ^[A-Za-z0-9_-]{16,}$ ]] || die "comm_token 至少 16 位，只能包含字母、数字、_ 或 -"
  [[ -n "$IPDB" ]] || IPDB=default

  install_deps
  fetch_package
  info "安装 $PKG_VERSION 到 $DIR"
  place_files
  install_ipdb
  write_config
  write_unit
  systemctl enable --now "$SERVICE" >/dev/null 2>&1 || die "启动服务失败，请查看: journalctl -u $SERVICE"
  info "等待面板启动"
  if ! wait_http "$PORT"; then
    journalctl -u "$SERVICE" -n 30 --no-pager >&2 || true
    die "面板未能在 30 秒内响应，请查看: journalctl -u $SERVICE"
  fi
  if [[ $PRESETS == 1 ]]; then
    create_presets
  fi

  local url
  url="http://$(public_ip):$PORT"
  echo
  echo "${C_GREEN}HAPanel $PKG_VERSION 安装完成${C_RESET}"
  echo "  地址:   $url"
  echo "  用户名: $ADMIN_USER"
  echo "  密码:   $ADMIN_PASS"
  echo "  配置:   $DIR/config.yaml（修改后 systemctl restart $SERVICE）"
  echo
  echo "下一步: 登录面板 → 节点 → 添加节点，复制节点的安装命令到节点服务器上运行。"
  echo "请确认防火墙 / 安全组已放行 TCP $PORT。"
  if [[ ! -f $DIR/$IPDB_REL ]]; then
    echo "未安装 IP 库：网段集合只能使用手填网段，见 README「IP 库」。"
  fi
}

copy_if() { # copy_if 源 目标目录
  if [[ -e $1 ]]; then cp -a "$1" "$2"; fi
}

do_update() {
  check_system
  detect_dir
  normalize_dir
  [[ -f $DIR/config.yaml ]] || die "$DIR 下没有找到已安装的面板（缺少 config.yaml）"
  local old_version port backup f
  old_version=$(head -n1 "$DIR/VERSION" 2>/dev/null || echo 未知)
  port=$(config_port)

  install_deps
  fetch_package
  if [[ $old_version == "$PKG_VERSION" ]]; then
    info "当前已是 $PKG_VERSION，重新安装程序文件"
  fi

  backup=$DIR/backup/$(date +%Y%m%d-%H%M%S)
  info "停止服务，备份到 $backup"
  systemctl stop "$SERVICE" 2>/dev/null || true
  mkdir -p "$backup/server" "$backup/web" "$backup/bin"
  chmod 700 "$DIR/backup"
  copy_if "$DIR/server/hapanel-server" "$backup/server/"
  copy_if "$DIR/web/build" "$backup/web/"
  copy_if "$DIR/bin/bifrost" "$backup/bin/"
  copy_if "$DIR/bin/bifrost-arm64" "$backup/bin/"
  for f in VERSION config.yaml data.sql data.sql-wal data.sql-shm .jwt_secret; do
    copy_if "$DIR/$f" "$backup/"
  done

  place_files
  install_ipdb
  if [[ ! -f $UNIT_FILE ]]; then
    write_unit
  fi
  systemctl enable "$SERVICE" >/dev/null 2>&1 || true
  systemctl start "$SERVICE"
  info "等待面板启动"
  if [[ -n "$port" ]] && ! wait_http "$port"; then
    journalctl -u "$SERVICE" -n 20 --no-pager >&2 || true
    if [[ ! -f $backup/server/hapanel-server ]]; then
      die "面板未能启动，请查看: journalctl -u $SERVICE"
    fi
    warn "新版本未能启动，回滚到 $old_version"
    systemctl stop "$SERVICE" 2>/dev/null || true
    cp -a "$backup/server/hapanel-server" "$DIR/server/"
    copy_if "$backup/bin/bifrost" "$DIR/bin/"
    rm -f "$DIR/bin/bifrost-arm64"
    copy_if "$backup/bin/bifrost-arm64" "$DIR/bin/"
    if [[ -d $backup/web/build ]]; then
      rm -rf "$DIR/web/build"
      cp -a "$backup/web/build" "$DIR/web/"
    fi
    for f in VERSION data.sql data.sql-wal data.sql-shm; do
      copy_if "$backup/$f" "$DIR/"
    done
    systemctl start "$SERVICE"
    die "更新失败，已回滚。备份: $backup"
  fi

  # 只保留最近 5 份备份
  find "$DIR/backup" -mindepth 1 -maxdepth 1 -type d | sort | head -n -5 | xargs -r rm -rf
  info "已从 $old_version 更新到 $PKG_VERSION（配置和数据未改动，备份: $backup）"
  echo "节点上的 bifrost 可在面板中推送更新。"
}

do_uninstall() {
  [[ $EUID -eq 0 ]] || die "请使用 root 运行"
  detect_dir
  normalize_dir
  if [[ $PURGE == 1 ]]; then
    confirm "将删除 $DIR 下的全部文件（含配置和数据库），确定吗？" || die "已取消"
  else
    confirm "将卸载面板（保留 $DIR 中的配置和数据），确定吗？" || die "已取消"
  fi
  if [[ -f $UNIT_FILE ]]; then
    systemctl disable --now "$SERVICE" >/dev/null 2>&1 || true
    rm -f "$UNIT_FILE"
    systemctl daemon-reload
    systemctl reset-failed "$SERVICE" >/dev/null 2>&1 || true
  fi
  if [[ ! -d $DIR ]]; then
    info "已卸载（$DIR 不存在）"
    return 0
  fi
  if [[ $PURGE == 1 ]]; then
    if [[ -f $DIR/config.yaml || -f $DIR/VERSION || -f $DIR/server/hapanel-server ]] || [[ -z "$(ls -A "$DIR")" ]]; then
      rm -rf "$DIR"
      info "已卸载并删除 $DIR"
    else
      die "$DIR 看起来不是面板目录，未删除"
    fi
  else
    rm -rf "${DIR:?}/server" "${DIR:?}/web" "${DIR:?}/bin" "${DIR:?}/VERSION"
    info "已卸载。保留了 $DIR 中的 config.yaml、data.sql、.jwt_secret、data/、backup/"
    echo "保留数据重新安装: $SELF_CMD update"
    echo "彻底删除: $SELF_CMD uninstall --purge"
  fi
}

case $ACTION in
  install) do_install ;;
  update) do_update ;;
  uninstall) do_uninstall ;;
  presets) do_presets ;;
esac
