#!/usr/bin/env bash
#
# SOCKS5 一键部署脚本
# https://github.com/xiaoxiami556/1socks5-setup
#
# 用法:
#   安装:   bash <(curl -fsSL https://raw.githubusercontent.com/xiaoxiami556/1socks5-setup/main/install.sh)
#   快捷唤起管理菜单: 1socks     (与仓库名 1socks5-setup 对应)
#   卸载:   socks5 uninstall
#   状态:   socks5 status
#   添加节点: socks5 add         (创建时可填写备注)
#   删除节点: socks5 del
#   节点列表: socks5 list        (显示备注)
#   修改备注: socks5 note
#   重启服务: socks5 restart
#   查看信息: socks5 info

set -euo pipefail

# ============ 颜色 ============
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[0;33m'
CYAN='\033[0;36m'
BOLD='\033[1m'
NC='\033[0m'

# ============ 常量 ============
INSTALL_DIR="/usr/local/bin"
CONFIG_DIR="/etc/socks5"
CONFIG_FILE="${CONFIG_DIR}/config.yaml"
USERS_FILE="${CONFIG_DIR}/users.txt"
NOTES_FILE="${CONFIG_DIR}/notes.txt"
SERVICE_NAME="socks5-proxy"
SERVICE_FILE="/etc/systemd/system/${SERVICE_NAME}.service"
GOST_BIN="${INSTALL_DIR}/gost"
SOCKS5_CMD="${INSTALL_DIR}/socks5"
# 快捷方式: 1socks, 与仓库名 1socks5-setup 对应, 好记;
# 不是系统常见命令, 也不与 ls/ll/ss 等 shell 别名冲突。
SHORTCUT_CMD="${INSTALL_DIR}/1socks"
SCRIPT_VERSION="1.2.0"
GOST_VERSION="3.3.3"
GOST_REPO="https://github.com/go-gost/gost/releases/download/v${GOST_VERSION}"

# ============ 工具函数 ============
msg()   { printf "${GREEN}[✓]${NC} %s\n" "$*"; }
warn()  { printf "${YELLOW}[!]${NC} %s\n" "$*"; }
err()   { printf "${RED}[✗]${NC} %s\n" "$*"; exit 1; }
info()  { printf "${CYAN}[i]${NC} %s\n" "$*"; }

check_root() {
    [[ $EUID -eq 0 ]] || err "请使用 root 权限运行此脚本 (sudo bash ...)"
}

# ============ 系统检测 ============
detect_os() {
    if [[ -f /etc/os-release ]]; then
        . /etc/os-release
        OS_ID="${ID,,}"
        OS_VERSION="${VERSION_ID:-unknown}"
    elif command -v lsb_release &>/dev/null; then
        OS_ID="$(lsb_release -si | tr '[:upper:]' '[:lower:]')"
        OS_VERSION="$(lsb_release -sr)"
    elif [[ -f /etc/redhat-release ]]; then
        OS_ID="centos"
        OS_VERSION="$(grep -oP '[0-9]+' /etc/redhat-release | head -1)"
    else
        OS_ID="unknown"
        OS_VERSION="unknown"
    fi

    case "$OS_ID" in
        ubuntu|debian|linuxmint|pop) PKG_MGR="apt" ;;
        centos|rhel|rocky|alma|fedora|ol) PKG_MGR="yum" ;;
        alpine) PKG_MGR="apk" ;;
        arch|manjaro) PKG_MGR="pacman" ;;
        opensuse*|sles) PKG_MGR="zypper" ;;
        *) PKG_MGR="unknown" ;;
    esac

    info "检测到系统: ${OS_ID} ${OS_VERSION} (包管理器: ${PKG_MGR})"
}

detect_arch() {
    local arch
    arch="$(uname -m)"
    case "$arch" in
        x86_64|amd64)  ARCH="amd64" ;;
        aarch64|arm64) ARCH="arm64" ;;
        armv7*|armhf)  ARCH="armv7" ;;
        i686|i386)     ARCH="386" ;;
        *) err "不支持的架构: $arch" ;;
    esac
    info "检测到架构: ${ARCH}"
}

# ============ 依赖安装 ============
install_deps() {
    info "安装必要依赖..."
    case "$PKG_MGR" in
        apt)
            apt-get update -qq
            apt-get install -y -qq curl wget tar gzip >/dev/null 2>&1
            ;;
        yum)
            yum install -y -q curl wget tar gzip >/dev/null 2>&1
            ;;
        apk)
            apk add --no-cache curl wget tar gzip >/dev/null 2>&1
            ;;
        pacman)
            pacman -Sy --noconfirm curl wget tar gzip >/dev/null 2>&1
            ;;
        zypper)
            zypper install -y -q curl wget tar gzip >/dev/null 2>&1
            ;;
        *)
            warn "未知包管理器，请确保已安装 curl wget tar"
            ;;
    esac
    msg "依赖安装完成"
}

# ============ 获取公网 IP ============
get_public_ip() {
    local ip=""
    for url in "https://api.ipify.org" "https://ifconfig.me" "https://icanhazip.com" "https://ip.sb"; do
        ip="$(curl -s --max-time 5 "$url" 2>/dev/null | tr -d '[:space:]')" && [[ -n "$ip" ]] && break
    done
    [[ -z "$ip" ]] && ip="$(hostname -I | awk '{print $1}')"
    echo "$ip"
}

# ============ 随机生成 ============
rand_port() {
    shuf -i 10000-65000 -n 1
}

rand_str() {
    local len="${1:-8}"
    head -c 256 /dev/urandom | tr -dc 'a-zA-Z0-9' | head -c "$len" || true
}

# 备注单独存放在 notes.txt (用户名<TAB>备注), 不改动 users.txt 的旧格式,
# 旧版本创建的节点升级后依然可用, 只是暂时没有备注。
# 这里把制表符/回车换成空格并去掉首尾空格, 避免破坏一行一条的存储格式。
sanitize_note() {
    local note="$1"
    note="${note//$'\t'/ }"
    note="${note//$'\r'/ }"
    note="${note#"${note%%[![:space:]]*}"}"
    note="${note%"${note##*[![:space:]]}"}"
    printf '%s' "$note"
}

# YAML 单引号字符串: 内部单引号双写即可, 双引号/反斜杠等强密码字符
# 不再破坏 gost 配置 (旧版用双引号包裹, 密码含 " 或 \ 时配置无效、服务起不来)。
yaml_quote() {
    local v="$1"
    v="${v//\'/\'\'}"
    printf "'%s'" "$v"
}

# 连接链接里的用户名/密码做百分号编码, 密码含 @ : / # ? 等字符时链接仍可用;
# 终端上单独显示的密码仍是原文, 不受影响。
url_encode() {
    local LC_ALL=C
    local v="$1" out="" c i
    for ((i = 0; i < ${#v}; i++)); do
        c="${v:i:1}"
        case "$c" in
            [A-Za-z0-9._~-]) out+="$c" ;;
            *) printf -v c '%%%02X' "'$c"; out+="$c" ;;
        esac
    done
    printf '%s' "$out"
}

# ============ 防火墙 ============
configure_firewall() {
    local port="$1"
    info "配置防火墙 (端口: ${port})..."

    # ufw
    if command -v ufw &>/dev/null && ufw status | grep -q "active"; then
        ufw allow "$port"/tcp >/dev/null 2>&1
        msg "ufw 已放行端口 ${port}"
        return
    fi

    # firewalld
    if command -v firewall-cmd &>/dev/null && systemctl is-active --quiet firewalld; then
        firewall-cmd --permanent --add-port="${port}/tcp" >/dev/null 2>&1
        firewall-cmd --reload >/dev/null 2>&1
        msg "firewalld 已放行端口 ${port}"
        return
    fi

    # iptables
    if command -v iptables &>/dev/null; then
        if ! iptables -C INPUT -p tcp --dport "$port" -j ACCEPT 2>/dev/null; then
            iptables -I INPUT -p tcp --dport "$port" -j ACCEPT 2>/dev/null
            # 保存规则
            if command -v iptables-save &>/dev/null; then
                iptables-save > /etc/iptables.rules 2>/dev/null || true
            fi
            msg "iptables 已放行端口 ${port}"
        fi
        return
    fi

    warn "未检测到活跃的防火墙，跳过配置"
}

remove_firewall_rule() {
    local port="$1"
    if command -v ufw &>/dev/null && ufw status | grep -q "active"; then
        ufw delete allow "$port"/tcp >/dev/null 2>&1 || true
    fi
    if command -v firewall-cmd &>/dev/null && systemctl is-active --quiet firewalld; then
        firewall-cmd --permanent --remove-port="${port}/tcp" >/dev/null 2>&1 || true
        firewall-cmd --reload >/dev/null 2>&1 || true
    fi
    if command -v iptables &>/dev/null; then
        iptables -D INPUT -p tcp --dport "$port" -j ACCEPT 2>/dev/null || true
    fi
}

# ============ 生成配置 ============
# gost 3.3 起 handler 下不再有 auths 列表 (未知字段会被忽略, 只换核心
# 不换配置格式会变成无认证的开放代理), 多用户改走顶层 authers +
# handler.auther 引用。旧版 3.0.0-rc10 的 handler.auths 写法已废弃。
generate_config() {
    local port="$1"

    cat > "$CONFIG_FILE" <<YAML
services:
- name: socks5-service
  addr: ":${port}"
  handler:
    type: socks5
    auther: socks5-auther
  listener:
    type: tcp
authers:
- name: socks5-auther
  auths:
$(while IFS=: read -r user pass || [[ -n "${user:-}" ]]; do
    [[ -z "$user" ]] && continue
    echo "  - username: $(yaml_quote "$user")"
    echo "    password: $(yaml_quote "$pass")"
done < "$USERS_FILE")
YAML
}

# 从现有配置读端口 (升级时保留原端口); 兼容旧版 addr 写法。
get_existing_port() {
    grep -oP 'addr:\s*"?:(\d+)"?' "$CONFIG_FILE" 2>/dev/null | tr -dc '0-9' || true
}

# ============ systemd 服务 ============
create_service() {
    cat > "$SERVICE_FILE" <<EOF
[Unit]
Description=SOCKS5 Proxy Service (gost)
After=network.target
Wants=network-online.target

[Service]
Type=simple
ExecStart=${GOST_BIN} -C ${CONFIG_FILE}
Restart=always
RestartSec=5
LimitNOFILE=65535

[Install]
WantedBy=multi-user.target
EOF

    systemctl daemon-reload
    systemctl enable "${SERVICE_NAME}" >/dev/null 2>&1
    systemctl restart "${SERVICE_NAME}"
    msg "服务已启动并设置开机自启"
}

# ============ 管理命令 ============
# 生成 /usr/local/bin/socks5 管理命令, 并创建快捷方式 /usr/local/bin/1socks
# (符号链接指向 socks5)。直接运行 1socks 或 socks5 都会打开交互菜单,
# 带参数时 1socks 与 socks5 完全等价, 例如 1socks list。
create_socks5_cmd() {
    cat > "$SOCKS5_CMD" <<'SCRIPT'
#!/usr/bin/env bash
set -euo pipefail

CONFIG_DIR="/etc/socks5"
CONFIG_FILE="${CONFIG_DIR}/config.yaml"
USERS_FILE="${CONFIG_DIR}/users.txt"
NOTES_FILE="${CONFIG_DIR}/notes.txt"
SERVICE_NAME="socks5-proxy"
GOST_BIN="/usr/local/bin/gost"
SOCKS5_CMD="/usr/local/bin/socks5"
SHORTCUT_CMD="/usr/local/bin/1socks"
VERSION="1.2.0"

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[0;33m'; CYAN='\033[0;36m'; BOLD='\033[1m'; NC='\033[0m'
msg()  { printf "${GREEN}[✓]${NC} %s\n" "$*"; }
warn() { printf "${YELLOW}[!]${NC} %s\n" "$*"; }
err()  { printf "${RED}[✗]${NC} %s\n" "$*"; exit 1; }
info() { printf "${CYAN}[i]${NC} %s\n" "$*"; }

[[ $EUID -eq 0 ]] || err "请使用 root 权限运行"

NODE_USERS=()
SELECTED_USER=""
UNINSTALLED=0

get_port() { grep -oP 'addr:\s*"?:(\d+)"?' "$CONFIG_FILE" 2>/dev/null | tr -dc '0-9' || true; }

get_public_ip() {
    local ip=""
    for url in "https://api.ipify.org" "https://ifconfig.me" "https://icanhazip.com"; do
        ip="$(curl -s --max-time 5 "$url" 2>/dev/null | tr -d '[:space:]')" && [[ -n "$ip" ]] && break
    done
    [[ -z "$ip" ]] && ip="$(hostname -I 2>/dev/null | awk '{print $1}')"
    echo "$ip"
}

rand_str() { head -c 256 /dev/urandom | tr -dc 'a-zA-Z0-9' | head -c "${1:-8}" || true; }

# ---------- 节点备注 ----------
# 备注单独存放在 notes.txt, 一行一条: 用户名<TAB>备注。
# 不改动 users.txt 的旧格式 (用户名:密码), 旧版本创建的节点升级后
# 照常可用, 只是暂时没有备注, 可用 socks5 note 随时补上。
sanitize_note() {
    local note="$1"
    note="${note//$'\t'/ }"
    note="${note//$'\r'/ }"
    note="${note#"${note%%[![:space:]]*}"}"
    note="${note%"${note##*[![:space:]]}"}"
    printf '%s' "$note"
}

# YAML 单引号字符串: 内部单引号双写即可, 双引号/反斜杠等强密码字符
# 不再破坏 gost 配置 (旧版用双引号包裹, 密码含 " 或 \ 时配置无效、服务起不来)。
yaml_quote() {
    local v="$1"
    v="${v//\'/\'\'}"
    printf "'%s'" "$v"
}

# 连接链接里的用户名/密码做百分号编码, 密码含 @ : / # ? 等字符时链接仍可用;
# 终端上单独显示的密码仍是原文, 不受影响。
url_encode() {
    local LC_ALL=C
    local v="$1" out="" c i
    for ((i = 0; i < ${#v}; i++)); do
        c="${v:i:1}"
        case "$c" in
            [A-Za-z0-9._~-]) out+="$c" ;;
            *) printf -v c '%%%02X' "'$c"; out+="$c" ;;
        esac
    done
    printf '%s' "$out"
}

ensure_notes_file() {
    mkdir -p "$CONFIG_DIR"
    touch "$NOTES_FILE"
    chmod 600 "$NOTES_FILE"
}

get_note() {
    local target="$1" user note
    [[ -f "$NOTES_FILE" ]] || return 0
    while IFS=$'\t' read -r user note || [[ -n "${user:-}" ]]; do
        if [[ "$user" == "$target" ]]; then
            printf '%s' "${note:-}"
            return 0
        fi
    done < "$NOTES_FILE"
}

# 设置备注; 备注为空表示删除该节点的备注。
set_note() {
    local target="$1" note tmp
    note="$(sanitize_note "$2")"
    ensure_notes_file
    tmp="$(mktemp "${NOTES_FILE}.tmp.XXXXXX")"
    if ! awk -F '\t' -v u="$target" '$1 != u' "$NOTES_FILE" > "$tmp"; then
        rm -f "$tmp"
        warn "备注保存失败"
        return 1
    fi
    if [[ -n "$note" ]]; then
        printf '%s\t%s\n' "$target" "$note" >> "$tmp"
    fi
    chmod 600 "$tmp"
    mv "$tmp" "$NOTES_FILE"
}

# ---------- 节点列表 ----------
load_node_users() {
    NODE_USERS=()
    local user pass
    [[ -f "$USERS_FILE" ]] || return 0
    while IFS=: read -r user pass || [[ -n "${user:-}" ]]; do
        [[ -z "$user" ]] && continue
        NODE_USERS+=("$user")
    done < "$USERS_FILE"
}

user_exists() {
    local target="$1" user
    load_node_users
    for user in "${NODE_USERS[@]}"; do
        [[ "$user" == "$target" ]] && return 0
    done
    return 1
}

# 带编号和备注的节点列表, 供删除/改备注时选择。
print_node_list() {
    load_node_users
    local i user note
    for i in "${!NODE_USERS[@]}"; do
        user="${NODE_USERS[$i]}"
        note="$(get_note "$user")"
        if [[ -n "$note" ]]; then
            printf "  %s) ${CYAN}%s${NC}  [备注: %s]\n" "$((i + 1))" "$user" "$note"
        else
            echo -e "  $((i + 1))) ${CYAN}${user}${NC}  [无备注]"
        fi
    done
}

# 输入可以是列表编号, 也可以是用户名; 结果放在 SELECTED_USER。
resolve_node_input() {
    local input="$1" user
    SELECTED_USER=""
    load_node_users
    if [[ "$input" =~ ^[0-9]+$ ]] && (( input >= 1 && input <= ${#NODE_USERS[@]} )); then
        SELECTED_USER="${NODE_USERS[$((input - 1))]}"
        return 0
    fi
    for user in "${NODE_USERS[@]}"; do
        if [[ "$user" == "$input" ]]; then
            SELECTED_USER="$user"
            return 0
        fi
    done
    return 1
}

regenerate_config() {
    local port
    port="$(get_port)"
    # 与安装器 generate_config 保持一致: gost 3.3 的多用户认证走
    # 顶层 authers + handler.auther, 不再是旧版的 handler.auths。
    cat > "$CONFIG_FILE" <<YAML
services:
- name: socks5-service
  addr: ":${port}"
  handler:
    type: socks5
    auther: socks5-auther
  listener:
    type: tcp
authers:
- name: socks5-auther
  auths:
$(while IFS=: read -r user pass || [[ -n "${user:-}" ]]; do
    [[ -z "$user" ]] && continue
    echo "  - username: $(yaml_quote "$user")"
    echo "    password: $(yaml_quote "$pass")"
done < "$USERS_FILE")
YAML
    systemctl restart "$SERVICE_NAME"
}

# ---------- 各管理动作 ----------
show_info() {
    local ip port user pass note
    ip="$(get_public_ip)"
    port="$(get_port)"
    echo ""
    echo -e "${BOLD}═══════════════════════════════════════${NC}"
    echo -e "${BOLD}       SOCKS5 节点信息${NC}"
    echo -e "${BOLD}═══════════════════════════════════════${NC}"
    echo -e " 服务器: ${CYAN}${ip}${NC}"
    echo -e " 端口:   ${CYAN}${port}${NC}"
    echo ""
    echo -e " ${BOLD}连接链接:${NC}"
    while IFS=: read -r user pass || [[ -n "${user:-}" ]]; do
        [[ -z "$user" ]] && continue
        note="$(get_note "$user")"
        if [[ -n "$note" ]]; then
            printf "  ${BOLD}[%s]${NC}\n" "$note"
        else
            echo -e "  ${BOLD}[无备注]${NC}"
        fi
        printf "  ${GREEN}socks5://%s:%s@%s:%s${NC}\n" "$(url_encode "$user")" "$(url_encode "$pass")" "$ip" "$port"
    done < "$USERS_FILE"
    echo -e "${BOLD}═══════════════════════════════════════${NC}"
    echo ""
}

do_list() {
    local ip port user pass note
    echo ""
    info "当前节点列表:"
    ip="$(get_public_ip)"
    port="$(get_port)"
    while IFS=: read -r user pass || [[ -n "${user:-}" ]]; do
        [[ -z "$user" ]] && continue
        note="$(get_note "$user")"
        if [[ -n "$note" ]]; then
            printf "  ${CYAN}%s${NC} [备注: %s] -> socks5://%s:%s@%s:%s\n" "$user" "$note" "$(url_encode "$user")" "$(url_encode "$pass")" "$ip" "$port"
        else
            printf "  ${CYAN}%s${NC} [无备注] -> socks5://%s:%s@%s:%s\n" "$user" "$(url_encode "$user")" "$(url_encode "$pass")" "$ip" "$port"
        fi
    done < "$USERS_FILE"
    echo ""
}

do_add() {
    local new_user new_pass new_note ip port
    read -rp "用户名 (回车随机): " new_user
    [[ -z "$new_user" ]] && new_user="user_$(rand_str 4)"
    if ! [[ "$new_user" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]]; then
        warn "用户名只能包含字母、数字、点、下划线和连字符, 且不能以符号开头"
        return 1
    fi
    if user_exists "$new_user"; then
        warn "节点 ${new_user} 已存在, 换个用户名, 或用 socks5 note 修改它的备注"
        return 1
    fi
    read -rp "密码 (回车随机): " new_pass
    [[ -z "$new_pass" ]] && new_pass="$(rand_str 12)"
    echo "${new_user}:${new_pass}" >> "$USERS_FILE"
    chmod 600 "$USERS_FILE"
    # 节点创建后立刻可以加备注, 方便以后认出这个节点是给谁/给什么设备用的。
    read -rp "备注 (可选, 回车跳过, 如: 香港节点/电视用): " new_note
    new_note="$(sanitize_note "$new_note")"
    if [[ -n "$new_note" ]]; then
        set_note "$new_user" "$new_note" || true
    fi
    if ! regenerate_config; then
        warn "节点已保存, 但服务重启失败, 请运行 socks5 status 查看"
        return 1
    fi
    ip="$(get_public_ip)"
    port="$(get_port)"
    msg "节点已添加"
    [[ -n "$new_note" ]] && printf "  备注: ${BOLD}%s${NC}\n" "$new_note"
    printf "  ${GREEN}socks5://%s:%s@%s:%s${NC}\n" "$(url_encode "$new_user")" "$(url_encode "$new_pass")" "$ip" "$port"
}

do_del() {
    local input del_user del_note tmp
    load_node_users
    if [[ ${#NODE_USERS[@]} -eq 0 ]]; then
        warn "没有节点可删除"
        return 0
    fi
    echo ""
    info "当前节点列表:"
    print_node_list
    echo ""
    read -rp "输入要删除的编号或用户名: " input
    if ! resolve_node_input "$input"; then
        warn "节点 ${input} 不存在"
        return 1
    fi
    del_user="$SELECTED_USER"
    del_note="$(get_note "$del_user")"
    tmp="$(mktemp "${USERS_FILE}.tmp.XXXXXX")"
    if ! awk -F: -v u="$del_user" '$1 != u' "$USERS_FILE" > "$tmp"; then
        rm -f "$tmp"
        warn "删除失败"
        return 1
    fi
    chmod 600 "$tmp"
    mv "$tmp" "$USERS_FILE"
    set_note "$del_user" "" || true
    if [[ ! -s "$USERS_FILE" ]]; then
        warn "警告: 已无节点, 服务将无法认证"
    fi
    if ! regenerate_config; then
        warn "节点已删除, 但服务重启失败, 请运行 socks5 status 查看"
        return 1
    fi
    if [[ -n "$del_note" ]]; then
        msg "节点 ${del_user} [备注: ${del_note}] 已删除"
    else
        msg "节点 ${del_user} 已删除"
    fi
}

do_note() {
    local input target current new_note
    load_node_users
    if [[ ${#NODE_USERS[@]} -eq 0 ]]; then
        warn "没有节点可设置备注"
        return 0
    fi
    echo ""
    info "当前节点列表:"
    print_node_list
    echo ""
    read -rp "输入要设置备注的编号或用户名: " input
    if ! resolve_node_input "$input"; then
        warn "节点 ${input} 不存在"
        return 1
    fi
    target="$SELECTED_USER"
    current="$(get_note "$target")"
    if [[ -n "$current" ]]; then
        info "节点 ${target} 当前备注: ${current}"
    else
        info "节点 ${target} 当前无备注"
    fi
    read -rp "输入新备注 (回车保持不变, 输入 - 清空备注): " new_note
    if [[ -z "$new_note" ]]; then
        info "备注未修改"
        return 0
    fi
    if [[ "$new_note" == "-" ]]; then
        set_note "$target" "" || return 1
        msg "节点 ${target} 的备注已清空"
        return 0
    fi
    new_note="$(sanitize_note "$new_note")"
    set_note "$target" "$new_note" || return 1
    msg "节点 ${target} 的备注已设置为: ${new_note}"
}

do_uninstall() {
    local confirm port
    echo ""
    warn "即将卸载 SOCKS5 代理服务"
    read -rp "确认卸载? (y/N): " confirm
    if [[ "${confirm,,}" != "y" ]]; then
        info "已取消"
        return 0
    fi
    port="$(get_port)" || port=""
    systemctl stop "$SERVICE_NAME" 2>/dev/null || true
    systemctl disable "$SERVICE_NAME" 2>/dev/null || true
    rm -f "/etc/systemd/system/${SERVICE_NAME}.service"
    systemctl daemon-reload 2>/dev/null || true
    rm -f "$GOST_BIN"
    rm -rf "$CONFIG_DIR"
    # 清理防火墙
    if [[ -n "${port:-}" ]]; then
        if command -v ufw &>/dev/null; then ufw delete allow "$port"/tcp 2>/dev/null || true; fi
        if command -v firewall-cmd &>/dev/null; then
            firewall-cmd --permanent --remove-port="${port}/tcp" 2>/dev/null || true
            firewall-cmd --reload 2>/dev/null || true
        fi
        if command -v iptables &>/dev/null; then
            iptables -D INPUT -p tcp --dport "$port" -j ACCEPT 2>/dev/null || true
        fi
    fi
    # 只删除指向本工具的 1socks 快捷方式, 不动用户自己的同名文件。
    if [[ -L "$SHORTCUT_CMD" ]]; then
        case "$(readlink "$SHORTCUT_CMD")" in
            "$SOCKS5_CMD"|socks5) rm -f "$SHORTCUT_CMD" ;;
        esac
    fi
    rm -f "$SOCKS5_CMD"
    UNINSTALLED=1
    msg "卸载完成"
}

show_help() {
    echo ""
    echo -e "${BOLD}SOCKS5 管理工具 v${VERSION}${NC}"
    echo ""
    echo -e "  快捷唤起管理菜单: ${CYAN}1socks${NC}"
    echo ""
    echo "  安装完成后可使用 socks5 命令管理:"
    echo ""
    echo "  socks5 info       查看连接信息"
    echo "  socks5 status     查看服务状态"
    echo "  socks5 start      启动服务"
    echo "  socks5 stop       停止服务"
    echo "  socks5 restart    重启服务"
    echo "  socks5 add        添加节点 (创建时可填写备注)"
    echo "  socks5 del        删除节点"
    echo "  socks5 list       节点列表 (显示备注)"
    echo "  socks5 note       设置/修改节点备注"
    echo "  socks5 uninstall  卸载"
    echo "  socks5 menu       打开交互菜单 (直接运行 1socks 或 socks5 也可以)"
    echo ""
}

# ---------- 交互菜单 ----------
# 菜单项目与顺序按「安装完成后可使用 socks5 命令管理」的命令列表显示,
# 每项同时标出对应的 socks5 命令, 方便记住命令本身。
show_menu() {
    local choice
    while true; do
        if [[ -t 1 ]]; then clear 2>/dev/null || true; fi
        echo ""
        echo -e "${BOLD}╔═══════════════════════════════════════╗${NC}"
        echo -e "${BOLD}║       SOCKS5 管理菜单                 ║${NC}"
        echo -e "${BOLD}╚═══════════════════════════════════════╝${NC}"
        echo ""
        echo "  安装完成后可使用 socks5 命令管理"
        echo -e "  快捷唤起: ${CYAN}1socks${NC}"
        echo ""
        echo "   1) 查看连接信息          socks5 info"
        echo "   2) 查看服务状态          socks5 status"
        echo "   3) 启动服务              socks5 start"
        echo "   4) 停止服务              socks5 stop"
        echo "   5) 重启服务              socks5 restart"
        echo "   6) 添加节点 (可加备注)   socks5 add"
        echo "   7) 删除节点              socks5 del"
        echo "   8) 查看节点列表          socks5 list"
        echo "   9) 设置/修改节点备注     socks5 note"
        echo "  10) 一键卸载              socks5 uninstall"
        echo "   0) 退出"
        echo ""
        read -rp "请选择 [0-10]: " choice || return 0
        echo ""
        case "$choice" in
            1) show_info || true ;;
            2) systemctl status "$SERVICE_NAME" --no-pager || true ;;
            3) systemctl start "$SERVICE_NAME" && msg "服务已启动" || warn "服务启动失败, 请查看 socks5 status" ;;
            4) systemctl stop "$SERVICE_NAME" && msg "服务已停止" || warn "服务停止失败, 请查看 socks5 status" ;;
            5) systemctl restart "$SERVICE_NAME" && msg "服务已重启" || warn "服务重启失败, 请查看 socks5 status" ;;
            6) do_add || true ;;
            7) do_del || true ;;
            8) do_list || true ;;
            9) do_note || true ;;
            10)
                do_uninstall || true
                [[ "$UNINSTALLED" -eq 1 ]] && return 0
                ;;
            0|q|Q) return 0 ;;
            *) warn "无效选项: ${choice}, 请输入 0-10" ;;
        esac
        echo ""
        read -rp "按回车返回菜单..." _ || return 0
    done
}

# 直接运行 1socks 或 socks5 (不带参数) 打开交互菜单;
# 带参数时两者等价, 例如 1socks list 与 socks5 list 相同。
case "${1:-menu}" in
    menu)      show_menu ;;
    status)    systemctl status "$SERVICE_NAME" --no-pager ;;
    restart)   systemctl restart "$SERVICE_NAME"; msg "服务已重启" ;;
    stop)      systemctl stop "$SERVICE_NAME"; msg "服务已停止" ;;
    start)     systemctl start "$SERVICE_NAME"; msg "服务已启动" ;;
    info)      show_info ;;
    add)       do_add ;;
    del)       do_del ;;
    list)      do_list ;;
    note)      do_note ;;
    uninstall) do_uninstall ;;
    version|--version) echo "socks5 管理工具 v${VERSION} (快捷方式: 1socks)" ;;
    help|-h|--help) show_help ;;
    *)
        warn "未知命令: $1"
        show_help
        exit 1
        ;;
esac
SCRIPT
    chmod +x "$SOCKS5_CMD"

    # 创建快捷方式 1socks -> socks5。若 1socks 已被其他程序占用则不覆盖,
    # 避免重演 ll 之类短命令被别名/已有命令遮蔽的问题; 此时仍可用
    # socks5 命令 (不带参数即打开菜单)。
    if [[ -L "$SHORTCUT_CMD" ]]; then
        case "$(readlink "$SHORTCUT_CMD")" in
            "$SOCKS5_CMD"|socks5)
                msg "快捷方式已存在: 1socks (输入 1socks 打开管理菜单)"
                return 0
                ;;
        esac
    fi
    if [[ -e "$SHORTCUT_CMD" || -L "$SHORTCUT_CMD" ]]; then
        warn "检测到已有 ${SHORTCUT_CMD}, 未覆盖; 请使用 socks5 命令打开管理菜单"
        return 0
    fi
    ln -s "$SOCKS5_CMD" "$SHORTCUT_CMD"
    msg "快捷方式已创建: 1socks (输入 1socks 打开管理菜单)"
}

# ============ 下载 gost ============
download_gost() {
    info "下载 gost v${GOST_VERSION} (${ARCH})..."
    local filename="gost_${GOST_VERSION}_linux_${ARCH}.tar.gz"
    local url="${GOST_REPO}/${filename}"
    local tmp_dir
    tmp_dir="$(mktemp -d)"

    if ! curl -fsSL --retry 3 --connect-timeout 10 -o "${tmp_dir}/${filename}" "$url"; then
        rm -rf "$tmp_dir"
        err "下载失败，请检查网络连接后重试 (现有安装未改动)"
    fi

    # 用上游 checksums.txt 校验, 对不上就停, 不替换现有核心。
    if ! curl -fsSL --retry 3 --connect-timeout 10 -o "${tmp_dir}/checksums.txt" "${GOST_REPO}/checksums.txt"; then
        rm -rf "$tmp_dir"
        err "下载 checksums.txt 失败 (现有安装未改动)"
    fi
    if ! (cd "$tmp_dir" && grep -E "  ${filename}$" checksums.txt | sha256sum -c - >/dev/null 2>&1); then
        rm -rf "$tmp_dir"
        err "gost 压缩包 SHA-256 校验失败, 已中止 (现有安装未改动)"
    fi

    if ! tar -xzf "${tmp_dir}/${filename}" -C "${tmp_dir}" || [[ ! -f "${tmp_dir}/gost" ]]; then
        rm -rf "$tmp_dir"
        err "gost 压缩包解压失败或不含 gost 二进制 (现有安装未改动)"
    fi
    chmod +x "${tmp_dir}/gost"
    # 替换前备份旧核心, 升级后服务起不来时可回滚。
    [[ -f "$GOST_BIN" ]] && cp -a "$GOST_BIN" "${GOST_BIN}.bak"
    cp "${tmp_dir}/gost" "${GOST_BIN}.new"
    chmod +x "${GOST_BIN}.new"
    mv "${GOST_BIN}.new" "$GOST_BIN"
    rm -rf "$tmp_dir"
    msg "gost v${GOST_VERSION} 下载并校验完成"
}

# 已装机器升级: 更新管理命令 + gost 核心, 按新格式重生成配置,
# 节点/端口/备注保留; 服务起不来则回滚旧核心和旧配置。
upgrade_existing() {
    local port
    port="$(get_existing_port)"
    [[ "$port" =~ ^[0-9]+$ ]] || err "无法从现有配置读出端口, 已中止升级 (现有安装未改动)"
    [[ -f "$USERS_FILE" ]] || err "找不到 ${USERS_FILE}, 已中止升级 (现有安装未改动)"

    mkdir -p "$CONFIG_DIR"
    touch "$NOTES_FILE"
    chmod 600 "$NOTES_FILE"

    # 先下载校验新核心 (失败时什么都不动), 再备份配置并切换。
    download_gost
    cp -a "$CONFIG_FILE" "${CONFIG_FILE}.bak"
    [[ -f "$SOCKS5_CMD" ]] && cp -a "$SOCKS5_CMD" "${SOCKS5_CMD}.bak"
    generate_config "$port"
    create_socks5_cmd
    if systemctl restart "$SERVICE_NAME" && systemctl is-active --quiet "$SERVICE_NAME"; then
        msg "已升级到 v${SCRIPT_VERSION} (gost v${GOST_VERSION}), 现有节点、备注和端口已保留"
        info "输入 1socks 打开管理菜单; 旧核心备份在 ${GOST_BIN}.bak, 旧配置备份在 ${CONFIG_FILE}.bak"
        return 0
    fi
    warn "新版服务启动失败, 正在回滚旧核心和旧配置..."
    [[ -f "${GOST_BIN}.bak" ]] && mv "${GOST_BIN}.bak" "$GOST_BIN"
    mv "${CONFIG_FILE}.bak" "$CONFIG_FILE"
    [[ -f "${SOCKS5_CMD}.bak" ]] && mv "${SOCKS5_CMD}.bak" "$SOCKS5_CMD"
    systemctl restart "$SERVICE_NAME" || true
    err "升级失败已回滚, 请运行 systemctl status ${SERVICE_NAME} 查看原因"
}

# ============ 主安装流程 ============
do_install() {
    # 修复 bash <(curl ...) 方式运行时 stdin 被占用的问题
    exec < /dev/tty || err "无法连接终端，请在交互式终端中运行此脚本"

    echo ""
    echo -e "${BOLD}╔═══════════════════════════════════════╗${NC}"
    echo -e "${BOLD}║     SOCKS5 一键部署脚本 v${SCRIPT_VERSION}        ║${NC}"
    echo -e "${BOLD}╚═══════════════════════════════════════╝${NC}"
    echo ""

    check_root
    detect_os
    detect_arch

    # 检查是否已安装。升级脚本时选 1 即可拿到 1socks 快捷方式、交互菜单
    # 和备注功能, 现有节点、端口和备注全部保留, 不必重新安装。
    if [[ -f "$GOST_BIN" ]] && [[ -f "$CONFIG_FILE" ]]; then
        warn "检测到已有安装"
        echo "  1) 升级管理命令和 gost 核心到 v${GOST_VERSION} (保留现有节点、备注和端口, 升级推荐)"
        echo "  2) 重新安装 (覆盖现有节点和备注)"
        echo "  0) 取消"
        local existing_choice
        read -rp "请选择 [0-2]: " existing_choice
        case "$existing_choice" in
            1)
                upgrade_existing
                return 0
                ;;
            2)
                systemctl stop "$SERVICE_NAME" 2>/dev/null || true
                ;;
            *)
                info "已取消"
                exit 0
                ;;
        esac
    fi

    install_deps

    # 端口
    local default_port
    default_port="$(rand_port)"
    read -rp "$(echo -e "${CYAN}[?]${NC} 端口 (回车随机 ${default_port}): ")" S5_PORT
    S5_PORT="${S5_PORT:-$default_port}"

    # 验证端口是否为合法数字
    if ! [[ "$S5_PORT" =~ ^[0-9]+$ ]] || (( S5_PORT < 1 || S5_PORT > 65535 )); then
        err "无效端口: ${S5_PORT}，请输入 1-65535 之间的数字"
    fi

    # 检查端口是否被占用
    if ss -tlnp | grep -q ":${S5_PORT} "; then
        err "端口 ${S5_PORT} 已被占用，请更换"
    fi

    # 用户名
    local default_user="user_$(rand_str 4)"
    read -rp "$(echo -e "${CYAN}[?]${NC} 用户名 (回车随机 ${default_user}): ")" S5_USER
    S5_USER="${S5_USER:-$default_user}"
    if ! [[ "$S5_USER" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]]; then
        err "用户名只能包含字母、数字、点、下划线和连字符, 且不能以符号开头"
    fi

    # 密码
    local default_pass
    default_pass="$(rand_str 16)"
    read -rp "$(echo -e "${CYAN}[?]${NC} 密码 (回车随机): ")" S5_PASS
    S5_PASS="${S5_PASS:-$default_pass}"

    # 备注: 给这个节点起个好认的名字, 之后在菜单、list、info 里都会显示
    read -rp "$(echo -e "${CYAN}[?]${NC} 备注 (可选, 回车跳过, 如: 香港节点/电视用): ")" S5_NOTE
    S5_NOTE="$(sanitize_note "$S5_NOTE")"

    echo ""
    info "开始安装..."

    # 下载 gost
    download_gost

    # 创建配置目录
    mkdir -p "$CONFIG_DIR"

    # 保存用户和备注
    echo "${S5_USER}:${S5_PASS}" > "$USERS_FILE"
    chmod 600 "$USERS_FILE"
    if [[ -n "$S5_NOTE" ]]; then
        printf '%s\t%s\n' "$S5_USER" "$S5_NOTE" > "$NOTES_FILE"
    else
        : > "$NOTES_FILE"
    fi
    chmod 600 "$NOTES_FILE"

    # 生成配置
    generate_config "$S5_PORT"

    # 防火墙
    configure_firewall "$S5_PORT"

    # 创建服务
    create_service

    # 创建管理命令
    create_socks5_cmd

    # 获取公网 IP
    local PUBLIC_IP
    PUBLIC_IP="$(get_public_ip)"

    # 输出信息
    echo ""
    echo -e "${BOLD}═══════════════════════════════════════════${NC}"
    echo -e "${GREEN}${BOLD}  ✓ 安装完成!${NC}"
    echo -e "${BOLD}═══════════════════════════════════════════${NC}"
    echo ""
    echo -e "  服务器:  ${CYAN}${PUBLIC_IP}${NC}"
    echo -e "  端口:    ${CYAN}${S5_PORT}${NC}"
    printf "  用户名:  ${CYAN}%s${NC}\n" "$S5_USER"
    printf "  密码:    ${CYAN}%s${NC}\n" "$S5_PASS"
    if [[ -n "$S5_NOTE" ]]; then
        printf "  备注:    ${CYAN}%s${NC}\n" "$S5_NOTE"
    fi
    echo ""
    echo -e "  ${BOLD}连接链接:${NC}"
    printf "  ${GREEN}${BOLD}socks5://%s:%s@%s:%s${NC}\n" "$(url_encode "$S5_USER")" "$(url_encode "$S5_PASS")" "$PUBLIC_IP" "$S5_PORT"
    echo ""
    echo -e "${BOLD}═══════════════════════════════════════════${NC}"
    echo -e "  快捷唤起管理菜单: ${CYAN}1socks${NC}"
    echo -e "  管理命令: ${CYAN}socks5 help${NC}"
    echo -e "${BOLD}═══════════════════════════════════════════${NC}"
    echo ""
}

# ============ 入口 ============
# 如果通过 socks5 命令调用则转发参数
# 如果直接运行则执行安装
case "${1:-install}" in
    install) do_install ;;
    *) 
        # 如果存在管理命令则转发
        if [[ -x "$SOCKS5_CMD" ]]; then
            exec "$SOCKS5_CMD" "$@"
        else
            do_install
        fi
        ;;
esac
