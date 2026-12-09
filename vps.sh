#!/bin/bash
# ==============================================================================
# vps-tools (vt) - 轻量级 Linux VPS 运维工具箱
# Clean, modular, ad-free & telemetry-free edition inspired by kejilion/sh
# ==============================================================================

VERSION="1.0.0"
REPO_OWNER="0xAAcodeislaw"
REPO_NAME="vps-tools"
RAW_BASE="https://raw.githubusercontent.com/${REPO_OWNER}/${REPO_NAME}/main"
SHORTCUT_NAME="vt"
INSTALL_BIN="/usr/local/bin/${SHORTCUT_NAME}"

# 颜色定义
C_GRAY='\033[37m'
C_RED='\033[31m'
C_GREEN='\033[32m'
C_YELLOW='\033[33m'
C_BLUE='\033[34m'
C_PURPLE='\033[35m'
C_CYAN='\033[96m'
C_RESET='\033[0m'

# ==============================================================================
# 基础通用函数
# ==============================================================================

safe_clear() {
    if [ -t 1 ] && [ "${VPS_NO_CLEAR:-0}" != "1" ]; then
        clear 2>/dev/null || true
    fi
}

pause_continue() {
    local rc="${1:-0}"
    if [ "$rc" -eq 0 ]; then
        echo -e "${C_GREEN}操作完成${C_RESET}"
    elif [ "$rc" -eq 130 ]; then
        echo -e "${C_YELLOW}已取消操作${C_RESET}"
    else
        echo -e "${C_RED}操作失败或存在警告 (退出码: $rc)${C_RESET}"
    fi
    if [ -t 0 ]; then
        echo -n "按任意键继续..."
        read -n 1 -s -r _
        echo ""
    fi
}

require_root() {
    if [ "${EUID:-$(id -u)}" -ne 0 ]; then
        echo -e "${C_YELLOW}提示: 该功能需要 root 权限才能运行，请使用 root 或 sudo 运行！${C_RESET}"
        pause_continue 1
        return 1
    fi
    return 0
}

confirm_action() {
    local prompt="${1:-确定继续吗？}"
    local ans
    read -e -r -p "$(echo -e "${C_YELLOW}${prompt} (y/N): ${C_RESET}")" ans
    [[ "$ans" =~ ^[Yy]$ ]]
}

detect_pm() {
    if command -v apt-get >/dev/null 2>&1; then
        echo "apt"
    elif command -v dnf >/dev/null 2>&1; then
        echo "dnf"
    elif command -v yum >/dev/null 2>&1; then
        echo "yum"
    elif command -v apk >/dev/null 2>&1; then
        echo "apk"
    elif command -v pacman >/dev/null 2>&1; then
        echo "pacman"
    elif command -v zypper >/dev/null 2>&1; then
        echo "zypper"
    else
        echo "unknown"
    fi
}

fix_dpkg_if_needed() {
    if command -v dpkg >/dev/null 2>&1; then
        if [ -f /var/lib/dpkg/lock-frontend ] || [ -f /var/lib/dpkg/lock ]; then
            if ! fuser /var/lib/dpkg/lock-frontend >/dev/null 2>&1 && ! fuser /var/lib/dpkg/lock >/dev/null 2>&1; then
                rm -f /var/lib/dpkg/lock-frontend /var/lib/dpkg/lock
            fi
        fi
        DEBIAN_FRONTEND=noninteractive dpkg --configure -a >/dev/null 2>&1 || true
    fi
}

pkg_install() {
    [ $# -eq 0 ] && return 1
    local pm
    pm=$(detect_pm)
    local missing=()
    local pkg
    for pkg in "$@"; do
        if ! command -v "$pkg" >/dev/null 2>&1; then
            missing+=("$pkg")
        fi
    done
    [ ${#missing[@]} -eq 0 ] && return 0

    echo -e "${C_CYAN}正在安装: ${missing[*]} ...${C_RESET}"
    case "$pm" in
        apt)
            fix_dpkg_if_needed
            local apt_pkgs=() p
            for p in "${missing[@]}"; do
                if [ "$p" = "mtr" ] && apt-cache show mtr-tiny >/dev/null 2>&1; then
                    apt_pkgs+=("mtr-tiny")
                else
                    apt_pkgs+=("$p")
                fi
            done
            DEBIAN_FRONTEND=noninteractive apt-get update -y && \
            DEBIAN_FRONTEND=noninteractive apt-get install -y "${apt_pkgs[@]}"
            ;;
        dnf)
            dnf install -y epel-release >/dev/null 2>&1 || true
            dnf install -y "${missing[@]}"
            ;;
        yum)
            yum install -y epel-release >/dev/null 2>&1 || true
            yum install -y "${missing[@]}"
            ;;
        apk)
            apk update && apk add --no-cache "${missing[@]}"
            ;;
        pacman)
            pacman -Sy --noconfirm "${missing[@]}"
            ;;
        zypper)
            zypper refresh && zypper install -y "${missing[@]}"
            ;;
        *)
            echo -e "${C_RED}未识别的包管理器，请手动安装: ${missing[*]}${C_RESET}"
            return 1
            ;;
    esac
}

pkg_remove() {
    [ $# -eq 0 ] && return 1
    local pm
    pm=$(detect_pm)
    echo -e "${C_CYAN}正在卸载: $* ...${C_RESET}"
    case "$pm" in
        apt)    DEBIAN_FRONTEND=noninteractive apt-get purge -y "$@" ;;
        dnf)    dnf remove -y "$@" ;;
        yum)    yum remove -y "$@" ;;
        apk)    apk del "$@" ;;
        pacman) pacman -Rns --noconfirm "$@" ;;
        zypper) zypper remove -y "$@" ;;
        *)
            echo -e "${C_RED}未识别的包管理器${C_RESET}"
            return 1
            ;;
    esac
}

svc_ctl() {
    local action="$1"
    local svc="$2"
    if command -v systemctl >/dev/null 2>&1 && [ -d /run/systemd/system ]; then
        systemctl "$action" "$svc"
    elif command -v rc-service >/dev/null 2>&1; then
        case "$action" in
            enable) rc-update add "$svc" default ;;
            disable) rc-update del "$svc" default ;;
            *) rc-service "$svc" "$action" ;;
        esac
    elif command -v service >/dev/null 2>&1; then
        service "$svc" "$action"
    else
        echo -e "${C_RED}未找到服务管理器 (systemctl/rc-service/service)${C_RESET}"
        return 1
    fi
}

get_local_ip() {
    ip route get 8.8.8.8 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="src"){print $(i+1); exit}}' || \
    hostname -I 2>/dev/null | awk '{print $1}'
}

get_ip_info() {
    PUB_IPV4=$(curl -4 -s --max-time 3 https://ipinfo.io/ip 2>/dev/null || curl -4 -s --max-time 3 https://api.ipify.org 2>/dev/null || true)
    PUB_IPV6=$(curl -6 -s --max-time 2 https://v6.ipinfo.io/ip 2>/dev/null || curl -6 -s --max-time 2 https://api64.ipify.org 2>/dev/null || true)
    local info
    info=$(curl -s --max-time 3 https://ipinfo.io/json 2>/dev/null || true)
    IP_COUNTRY=$(echo "$info" | grep '"country"' | awk -F'"' '{print $4}')
    IP_CITY=$(echo "$info" | grep '"city"' | awk -F'"' '{print $4}')
    IP_ISP=$(echo "$info" | grep '"org"' | awk -F'"' '{print $4}')
    [ -z "$PUB_IPV4" ] && PUB_IPV4=$(get_local_ip)
}

current_timezone() {
    if command -v timedatectl >/dev/null 2>&1 && [ -d /run/systemd/system ]; then
        timedatectl show --property=Timezone --value 2>/dev/null || timedatectl | awk -F': ' '/Time zone/{print $2}'
    elif [ -L /etc/localtime ]; then
        readlink /etc/localtime | sed 's|.*/zoneinfo/||'
    else
        date +"%Z %z"
    fi
}

get_net_traffic() {
    awk 'BEGIN { rx_total = 0; tx_total = 0 }
        $1 ~ /^(eth|ens|enp|eno|venet|wlan|veth)[0-9a-zA-Z]*:/ {
            rx_total += $2
            tx_total += $10
        }
        END {
            rx_u="B"; tx_u="B"
            if (rx_total >= 1024) { rx_total /= 1024; rx_u="KB" }
            if (rx_total >= 1024) { rx_total /= 1024; rx_u="MB" }
            if (rx_total >= 1024) { rx_total /= 1024; rx_u="GB" }
            if (rx_total >= 1024) { rx_total /= 1024; rx_u="TB" }
            if (tx_total >= 1024) { tx_total /= 1024; tx_u="KB" }
            if (tx_total >= 1024) { tx_total /= 1024; tx_u="MB" }
            if (tx_total >= 1024) { tx_total /= 1024; tx_u="GB" }
            if (tx_total >= 1024) { tx_total /= 1024; tx_u="TB" }
            printf "%.2f%s %.2f%s\n", rx_total, rx_u, tx_total, tx_u
        }' /proc/net/dev 2>/dev/null || echo "0B 0B"
}

get_mem_mb() {
    awk '/MemTotal/ {printf "%d", $2/1024}' /proc/meminfo 2>/dev/null || echo "1024"
}

# ==============================================================================
# 1. 系统信息查询
# ==============================================================================

sys_info() {
    safe_clear
    echo -e "${C_CYAN}正在查询系统信息...${C_RESET}"

    get_ip_info

    local hostname os_info kernel_ver virt_type
    hostname=$(uname -n)
    os_info=$(grep -m1 '^PRETTY_NAME=' /etc/os-release 2>/dev/null | cut -d'=' -f2- | tr -d '"' || uname -s)
    kernel_ver=$(uname -r)
    virt_type=$(systemd-detect-virt 2>/dev/null || echo "未知")

    local cpu_arch cpu_model cpu_cores cpu_freq cpu_usage
    cpu_arch=$(uname -m)
    cpu_model=$(lscpu 2>/dev/null | awk -F': +' '/Model name:/ {print $2; exit}')
    [ -z "$cpu_model" ] && cpu_model=$(awk -F': +' '/model name|Hardware|Processor/ {print $2; exit}' /proc/cpuinfo 2>/dev/null || echo "未知")
    cpu_cores=$(nproc 2>/dev/null || grep -c '^processor' /proc/cpuinfo 2>/dev/null || echo "1")
    cpu_freq=$(awk -F': +' '/cpu MHz/ {printf "%.2f GHz", $2/1000; exit}' /proc/cpuinfo 2>/dev/null || echo "未知")
    cpu_usage=$(awk '{u=$2+$4; t=$2+$4+$5; if (NR==1){u1=u; t1=t;} else printf "%.1f%%", (($2+$4-u1)*100/(t-t1))}' \
        <(grep 'cpu ' /proc/stat 2>/dev/null) <(sleep 1; grep 'cpu ' /proc/stat 2>/dev/null) 2>/dev/null || echo "N/A")

    local load mem_info swap_info disk_info
    load=$(awk '{print $1, $2, $3}' /proc/loadavg 2>/dev/null || uptime | awk -F'load average:' '{print $2}')
    mem_info=$(free -m 2>/dev/null | awk 'NR==2{printf "%sM / %sM (%.1f%%)", $3, $2, ($2>0 ? $3*100/$2 : 0)}')
    swap_info=$(free -m 2>/dev/null | awk 'NR==3{printf "%sM / %sM (%.1f%%)", $3, $2, ($2>0 ? $3*100/$2 : 0)}')
    disk_info=$(df -h / 2>/dev/null | awk 'NR==2{printf "%s / %s (%s)", $3, $2, $5}')

    local tcp_cnt udp_cnt rx_tx rx tx
    tcp_cnt=$(ss -t 2>/dev/null | tail -n +2 | wc -l | tr -d ' ')
    udp_cnt=$(ss -u 2>/dev/null | tail -n +2 | wc -l | tr -d ' ')
    rx_tx=$(get_net_traffic)
    rx=$(echo "$rx_tx" | awk '{print $1}')
    tx=$(echo "$rx_tx" | awk '{print $2}')

    local cc qdisc dns_list tz now_time runtime
    cc=$(sysctl -n net.ipv4.tcp_congestion_control 2>/dev/null || echo "N/A")
    qdisc=$(sysctl -n net.core.default_qdisc 2>/dev/null || echo "N/A")
    dns_list=$(awk '/^nameserver/{printf "%s ", $2}' /etc/resolv.conf 2>/dev/null)
    tz=$(current_timezone)
    now_time=$(date "+%Y-%m-%d %H:%M:%S")
    runtime=$(awk -F. '{d=int($1/86400); h=int(($1%86400)/3600); m=int(($1%3600)/60); if(d>0)printf"%d天 ",d; if(h>0)printf"%d时 ",h; printf"%d分",m}' /proc/uptime 2>/dev/null || echo "N/A")

    safe_clear
    echo -e "${C_CYAN}========== 系统信息查询 ==========${C_RESET}"
    echo -e "${C_CYAN}主机名:         ${C_RESET}${hostname}"
    echo -e "${C_CYAN}系统版本:       ${C_RESET}${os_info}"
    echo -e "${C_CYAN}内核版本:       ${C_RESET}${kernel_ver} (${virt_type})"
    echo -e "${C_GRAY}----------------------------------${C_RESET}"
    echo -e "${C_CYAN}CPU架构:        ${C_RESET}${cpu_arch}"
    echo -e "${C_CYAN}CPU型号:        ${C_RESET}${cpu_model}"
    echo -e "${C_CYAN}CPU核心/频率:   ${C_RESET}${cpu_cores} 核 @ ${cpu_freq}"
    echo -e "${C_CYAN}CPU占用:        ${C_RESET}${cpu_usage}"
    echo -e "${C_GRAY}----------------------------------${C_RESET}"
    echo -e "${C_CYAN}系统负载:       ${C_RESET}${load}"
    echo -e "${C_CYAN}物理内存:       ${C_RESET}${mem_info}"
    echo -e "${C_CYAN}虚拟内存:       ${C_RESET}${swap_info}"
    echo -e "${C_CYAN}根分区占用:     ${C_RESET}${disk_info}"
    echo -e "${C_GRAY}----------------------------------${C_RESET}"
    echo -e "${C_CYAN}TCP | UDP连接:  ${C_RESET}${tcp_cnt} | ${udp_cnt}"
    echo -e "${C_CYAN}总接收 | 发送:  ${C_RESET}${rx} | ${tx}"
    echo -e "${C_CYAN}拥塞算法:       ${C_RESET}${cc} (${qdisc})"
    echo -e "${C_GRAY}----------------------------------${C_RESET}"
    [ -n "$IP_ISP" ]     && echo -e "${C_CYAN}运营商:         ${C_RESET}${IP_ISP}"
    [ -n "$PUB_IPV4" ]   && echo -e "${C_CYAN}IPv4地址:       ${C_RESET}${PUB_IPV4}"
    [ -n "$PUB_IPV6" ]   && echo -e "${C_CYAN}IPv6地址:       ${C_RESET}${PUB_IPV6}"
    [ -n "$IP_COUNTRY" ] && echo -e "${C_CYAN}地理位置:       ${C_RESET}${IP_COUNTRY} ${IP_CITY}"
    echo -e "${C_CYAN}DNS地址:        ${C_RESET}${dns_list:-无}"
    echo -e "${C_CYAN}系统时间:       ${C_RESET}${tz} ${now_time}"
    echo -e "${C_CYAN}运行时长:       ${C_RESET}${runtime}"
    echo -e "${C_CYAN}==================================${C_RESET}"
}

# ==============================================================================
# 2. 系统更新
# ==============================================================================

sys_update() {
    require_root || return 1
    safe_clear
    echo -e "${C_CYAN}正在更新系统软件包...${C_RESET}"
    local pm rc=0
    pm=$(detect_pm)
    case "$pm" in
        apt)
            fix_dpkg_if_needed
            DEBIAN_FRONTEND=noninteractive apt-get update -y && \
            DEBIAN_FRONTEND=noninteractive apt-get full-upgrade -y
            rc=$?
            ;;
        dnf)
            dnf -y upgrade --refresh || dnf -y update
            rc=$?
            ;;
        yum)
            yum -y update
            rc=$?
            ;;
        apk)
            apk update && apk upgrade
            rc=$?
            ;;
        pacman)
            pacman -Syu --noconfirm
            rc=$?
            ;;
        zypper)
            zypper refresh && zypper update -y
            rc=$?
            ;;
        *)
            echo -e "${C_RED}未知的包管理器！${C_RESET}"
            rc=1
            ;;
    esac
    return $rc
}

# ==============================================================================
# 3. 系统清理
# ==============================================================================

sys_clean() {
    require_root || return 1
    safe_clear
    echo -e "${C_CYAN}正在执行系统垃圾清理...${C_RESET}"
    local before_kb after_kb freed_mb pm
    before_kb=$(df -k / | awk 'NR==2{print $4}')
    pm=$(detect_pm)

    case "$pm" in
        apt)
            fix_dpkg_if_needed
            DEBIAN_FRONTEND=noninteractive apt-get autoremove --purge -y
            apt-get clean -y
            apt-get autoclean -y
            ;;
        dnf)
            rpm --rebuilddb 2>/dev/null || true
            dnf autoremove -y
            dnf clean all
            ;;
        yum)
            rpm --rebuilddb 2>/dev/null || true
            yum autoremove -y
            yum clean all
            ;;
        apk)
            apk cache clean 2>/dev/null || true
            rm -rf /var/cache/apk/*
            ;;
        pacman)
            local orphans
            orphans=$(pacman -Qdtq 2>/dev/null || true)
            [ -n "$orphans" ] && pacman -Rns $orphans --noconfirm
            pacman -Scc --noconfirm
            ;;
        zypper)
            zypper clean --all
            ;;
        *)
            echo -e "${C_YELLOW}未知包管理器，跳过包缓存清理${C_RESET}"
            ;;
    esac

    if command -v journalctl >/dev/null 2>&1; then
        echo -e "${C_CYAN}正在清理 systemd 日志 (保留最近7天 / 最大100M)...${C_RESET}"
        journalctl --rotate >/dev/null 2>&1 || true
        journalctl --vacuum-time=7d >/dev/null 2>&1 || true
        journalctl --vacuum-size=100M >/dev/null 2>&1 || true
    fi

    # 清理 /tmp 下超过 7 天未访问的临时文件
    find /tmp -mindepth 1 -mtime +7 -delete 2>/dev/null || true

    after_kb=$(df -k / | awk 'NR==2{print $4}')
    freed_mb=$(( (after_kb - before_kb) / 1024 ))
    if [ "$freed_mb" -gt 0 ]; then
        echo -e "${C_GREEN}本次清理释放空间: ${freed_mb} MB${C_RESET}"
    else
        echo -e "${C_GREEN}清理完成，系统已保持整洁${C_RESET}"
    fi
}

# ==============================================================================
# 4. 基础工具
# ==============================================================================

basic_tools() {
    local tools=(
        curl wget sudo socat htop iftop
        unzip tar tmux btop ncdu fzf
        vim nano git jq mtr lsof
    )

    while true; do
        safe_clear
        local pm
        pm=$(detect_pm)
        echo -e "${C_CYAN}基础工具管理${C_RESET} (包管理器: ${C_YELLOW}${pm}${C_RESET})"
        echo -e "${C_CYAN}--------------------------------------------------------------${C_RESET}"

        local i left right
        for ((i=0; i<${#tools[@]}; i+=2)); do
            if command -v "${tools[i]}" >/dev/null 2>&1; then
                left=$(printf "${C_GREEN}[已装]${C_RESET} %-10s" "${tools[i]}")
            else
                left=$(printf "${C_RED}[未装]${C_RESET} %-10s" "${tools[i]}")
            fi
            if [ -n "${tools[i+1]:-}" ]; then
                if command -v "${tools[i+1]}" >/dev/null 2>&1; then
                    right=$(printf "${C_GREEN}[已装]${C_RESET} %-10s" "${tools[i+1]}")
                else
                    right=$(printf "${C_RED}[未装]${C_RESET} %-10s" "${tools[i+1]}")
                fi
                echo -e "  ${left}          ${right}"
            else
                echo -e "  ${left}"
            fi
        done

        echo -e "${C_CYAN}--------------------------------------------------------------${C_RESET}"
        echo -e "${C_CYAN}1.  ${C_RESET}curl        ${C_CYAN}2.  ${C_RESET}wget        ${C_CYAN}3.  ${C_RESET}sudo        ${C_CYAN}4.  ${C_RESET}socat"
        echo -e "${C_CYAN}5.  ${C_RESET}htop        ${C_CYAN}6.  ${C_RESET}iftop       ${C_CYAN}7.  ${C_RESET}unzip       ${C_CYAN}8.  ${C_RESET}tar"
        echo -e "${C_CYAN}9.  ${C_RESET}tmux        ${C_RESET}${C_CYAN}10. ${C_RESET}btop        ${C_CYAN}11. ${C_RESET}ncdu        ${C_CYAN}12. ${C_RESET}fzf"
        echo -e "${C_CYAN}13. ${C_RESET}vim         ${C_CYAN}14. ${C_RESET}nano        ${C_CYAN}15. ${C_RESET}git         ${C_CYAN}16. ${C_RESET}jq"
        echo -e "${C_CYAN}17. ${C_RESET}mtr         ${C_CYAN}18. ${C_RESET}lsof"
        echo -e "${C_CYAN}--------------------------------------------------------------${C_RESET}"
        echo -e "${C_YELLOW}21. ${C_RESET}一键安装常用必备工具 (curl wget sudo socat htop unzip tar tmux btop ncdu vim nano git jq)"
        echo -e "${C_YELLOW}22. ${C_RESET}一键安装以上全部工具"
        echo -e "${C_YELLOW}23. ${C_RESET}安装指定软件包"
        echo -e "${C_YELLOW}24. ${C_RESET}卸载指定软件包"
        echo -e "${C_CYAN}--------------------------------------------------------------${C_RESET}"
        echo -e "${C_GRAY}0 / 直接回车: 返回主菜单${C_RESET}"
        echo -e "${C_CYAN}--------------------------------------------------------------${C_RESET}"
        local choice
        read -e -r -p "请输入你的选择: " choice
        [ -z "$choice" ] || [ "$choice" = "0" ] && return 0

        safe_clear
        case "$choice" in
            1|2|3|4|5|6|7|8|9|10|11|12|13|14|15|16|17|18)
                require_root || continue
                local pkg="${tools[$((choice - 1))]}"
                pkg_install "$pkg"
                local rc=$?
                if [ "$rc" -eq 0 ]; then
                    case "$pkg" in
                        htop|btop|iftop|ncdu) "$pkg" ;;
                        *) echo -e "${C_GREEN}${pkg} 已就绪${C_RESET}" ;;
                    esac
                fi
                pause_continue $rc
                ;;
            21)
                require_root || continue
                pkg_install curl wget sudo socat htop unzip tar tmux btop ncdu vim nano git jq
                pause_continue $?
                ;;
            22)
                require_root || continue
                pkg_install "${tools[@]}"
                pause_continue $?
                ;;
            23)
                require_root || continue
                local pkg_name
                read -e -r -p "请输入要安装的软件包名 (直接回车返回): " pkg_name
                [ -z "$pkg_name" ] && continue
                pkg_install $pkg_name
                pause_continue $?
                ;;
            24)
                require_root || continue
                local pkg_name
                read -e -r -p "请输入要卸载的软件包名 (直接回车返回): " pkg_name
                [ -z "$pkg_name" ] && continue
                pkg_remove $pkg_name
                pause_continue $?
                ;;
            *)
                echo -e "${C_RED}无效输入!${C_RESET}"
                pause_continue 1
                ;;
        esac
    done
}

# ==============================================================================
# 5. BBR 管理 & 内核网络调优
# ==============================================================================

bbr_apply() {
    local cc="${1:-bbr}"
    local qdisc="${2:-fq}"
    local conf="/etc/sysctl.d/99-vps-bbr.conf"
    mkdir -p /etc/sysctl.d
    modprobe tcp_bbr >/dev/null 2>&1 || true
    cat > "$conf" <<EOF
net.core.default_qdisc = ${qdisc}
net.ipv4.tcp_congestion_control = ${cc}
EOF
    sed -i '/net.ipv4.tcp_congestion_control/d' /etc/sysctl.conf 2>/dev/null || true
    sed -i '/net.core.default_qdisc/d' /etc/sysctl.conf 2>/dev/null || true
    sysctl -p "$conf" >/dev/null 2>&1 || sysctl --system >/dev/null 2>&1 || true
    local cur_cc cur_qd
    cur_cc=$(sysctl -n net.ipv4.tcp_congestion_control 2>/dev/null || echo "N/A")
    cur_qd=$(sysctl -n net.core.default_qdisc 2>/dev/null || echo "N/A")
    if [ "$cur_cc" = "$cc" ]; then
        echo -e "${C_GREEN}已应用拥塞控制: ${cur_cc} / ${cur_qd}${C_RESET}"
        return 0
    else
        echo -e "${C_YELLOW}提示: 未能切换为 ${cc} (当前仍为 ${cur_cc})，LXC 容器或受限虚拟化环境需在宿主机开启${C_RESET}"
        return 1
    fi
}

xanmod_bbrv3_menu() {
    require_root || return 1
    local arch
    arch=$(uname -m)
    if [ "$arch" = "aarch64" ]; then
        echo -e "${C_YELLOW}检测到 ARM64 架构，XanMod 官方仓库主要支持 x86_64。${C_RESET}"
        pause_continue 1
        return 1
    fi
    if [ ! -f /etc/os-release ]; then
        echo -e "${C_RED}无法识别操作系统${C_RESET}"
        pause_continue 1
        return 1
    fi
    local os_id os_codename
    os_id=$(. /etc/os-release && echo "$ID")
    os_codename=$(. /etc/os-release && echo "${VERSION_CODENAME:-}")
    if [ "$os_id" != "debian" ] && [ "$os_id" != "ubuntu" ]; then
        echo -e "${C_YELLOW}XanMod BBRv3 仅支持 Debian / Ubuntu (当前: $os_id)${C_RESET}"
        pause_continue 1
        return 1
    fi

    xanmod_psabi_level() {
        awk 'BEGIN {
            while (!/flags/) if (getline < "/proc/cpuinfo" != 1) exit 1
            if (/lm/&&/cmov/&&/cx8/&&/fpu/&&/fxsr/&&/mmx/&&/syscall/&&/sse2/) level = 1
            if (level == 1 && /cx16/&&/lahf/&&/popcnt/&&/sse4_1/&&/sse4_2/&&/ssse3/) level = 2
            if (level == 2 && /avx/&&/avx2/&&/bmi1/&&/bmi2/&&/f16c/&&/fma/&&/abm/&&/movbe/&&/xsave/) level = 3
            if (level > 0) { print level; exit }
            exit 1
        }' /proc/cpuinfo 2>/dev/null
    }

    while true; do
        safe_clear
        local installed="false"
        dpkg-query -W -f='${Package}\n' 'linux-*xanmod*' 2>/dev/null | grep -q '^linux-.*xanmod' && installed="true"
        echo -e "${C_CYAN}XanMod BBRv3 内核管理${C_RESET}"
        echo -e "当前内核: ${C_YELLOW}$(uname -r)${C_RESET} | 系统代号: ${C_YELLOW}${os_codename:-未知}${C_RESET}"
        echo -e "XanMod状态: $([ "$installed" = "true" ] && echo -e "${C_GREEN}已安装${C_RESET}" || echo -e "${C_GRAY}未安装${C_RESET}")"
        echo -e "${C_CYAN}----------------------------------${C_RESET}"
        echo -e "1. 安装 / 更新 XanMod BBRv3 内核"
        echo -e "2. 卸载 XanMod 内核"
        echo -e "${C_CYAN}----------------------------------${C_RESET}"
        echo -e "${C_GRAY}0 / 直接回车: 返回上一级${C_RESET}"
        echo -e "${C_CYAN}----------------------------------${C_RESET}"
        local sub
        read -e -r -p "请输入你的选择: " sub
        [ -z "$sub" ] || [ "$sub" = "0" ] && return 0

        case "$sub" in
            1)
                if echo "jammy focal bullseye buster" | grep -qw "$os_codename"; then
                    echo -e "${C_RED}XanMod 官方已停止对 ${os_codename} 的 APT 支持，请使用 Debian 12+ 或 Ubuntu 24.04+${C_RESET}"
                    pause_continue 1
                    continue
                fi
                pkg_install wget gnupg ca-certificates
                mkdir -p /usr/share/keyrings /etc/apt/sources.list.d
                wget -qO - https://dl.xanmod.org/archive.key | gpg --dearmor -o /usr/share/keyrings/xanmod-archive-keyring.gpg --yes || {
                    echo -e "${C_RED}XanMod 密钥下载失败${C_RESET}"
                    pause_continue 1
                    continue
                }
                echo "deb [signed-by=/usr/share/keyrings/xanmod-archive-keyring.gpg] http://deb.xanmod.org ${os_codename} main" > /etc/apt/sources.list.d/xanmod-release.list
                apt-get update -y
                local lvl pkg_name=""
                lvl=$(xanmod_psabi_level || echo "1")
                while [ "$lvl" -ge 1 ]; do
                    if apt-cache policy "linux-xanmod-x64v${lvl}" 2>/dev/null | grep -q 'Candidate: [^ ]'; then
                        pkg_name="linux-xanmod-x64v${lvl}"
                        break
                    fi
                    lvl=$((lvl - 1))
                done
                if [ -z "$pkg_name" ]; then
                    echo -e "${C_RED}未找到适配当前 CPU 的 XanMod 内核包${C_RESET}"
                    pause_continue 1
                    continue
                fi
                apt-get install -y "$pkg_name" && bbr_apply bbr fq
                local rc=$?
                echo -e "${C_GREEN}XanMod (${pkg_name}) 处理完成，重启服务器后生效${C_RESET}"
                if [ $rc -eq 0 ] && confirm_action "是否立即重启服务器以启用新内核？"; then
                    reboot
                fi
                pause_continue $rc
                ;;
            2)
                apt-get purge -y 'linux-*xanmod*'
                apt-get autoremove -y
                update-grub 2>/dev/null || true
                rm -f /etc/apt/sources.list.d/xanmod-release.list /usr/share/keyrings/xanmod-archive-keyring.gpg
                echo -e "${C_GREEN}XanMod 内核已卸载，重启后生效${C_RESET}"
                pause_continue 0
                ;;
            *)
                echo -e "${C_RED}无效输入!${C_RESET}"
                pause_continue 1
                ;;
        esac
    done
}

kernel_optimize_menu() {
    require_root || return 1
    local conf="/etc/sysctl.d/99-vps-optimize.conf"

    apply_kernel_profile() {
        local name="$1" scene="$2"
        local mem_mb swappiness dirty dirty_bg overcommit rmem_max wmem_max tcp_rmem tcp_wmem somaxconn backlog
        mem_mb=$(get_mem_mb)

        case "$scene" in
            high)
                swappiness=10; dirty=15; dirty_bg=5; overcommit=1
                rmem_max=67108864; wmem_max=67108864
                tcp_rmem="4096 262144 67108864"; tcp_wmem="4096 262144 67108864"
                somaxconn=8192; backlog=250000
                ;;
            web)
                swappiness=10; dirty=20; dirty_bg=10; overcommit=1
                rmem_max=33554432; wmem_max=33554432
                tcp_rmem="4096 131072 33554432"; tcp_wmem="4096 131072 33554432"
                somaxconn=16384; backlog=10000
                ;;
            balanced)
                swappiness=30; dirty=20; dirty_bg=10; overcommit=0
                rmem_max=16777216; wmem_max=16777216
                tcp_rmem="4096 87380 16777216"; tcp_wmem="4096 65536 16777216"
                somaxconn=4096; backlog=5000
                ;;
        esac

        if [ "$mem_mb" -lt 1024 ]; then
            swappiness=30; overcommit=0
            rmem_max=4194304; wmem_max=4194304
            tcp_rmem="4096 32768 4194304"; tcp_wmem="4096 32768 4194304"
        elif [ "$mem_mb" -lt 4096 ] && [ "$scene" != "balanced" ]; then
            rmem_max=16777216; wmem_max=16777216
            tcp_rmem="4096 87380 16777216"; tcp_wmem="4096 65536 16777216"
        fi

        local cc="bbr" qdisc="fq"
        modprobe tcp_bbr >/dev/null 2>&1 || true
        if ! sysctl net.ipv4.tcp_available_congestion_control 2>/dev/null | grep -qw bbr; then
            cc="cubic"; qdisc="fq_codel"
        fi

        mkdir -p /etc/sysctl.d
        cat > "$conf" <<EOF
# vps-tools 内核调优
# 模式: ${name} | 内存: ${mem_mb}MB
net.core.default_qdisc = ${qdisc}
net.ipv4.tcp_congestion_control = ${cc}
net.core.rmem_max = ${rmem_max}
net.core.wmem_max = ${wmem_max}
net.ipv4.tcp_rmem = ${tcp_rmem}
net.ipv4.tcp_wmem = ${tcp_wmem}
net.core.somaxconn = ${somaxconn}
net.core.netdev_max_backlog = ${backlog}
net.ipv4.tcp_fastopen = 3
net.ipv4.tcp_tw_reuse = 1
net.ipv4.tcp_fin_timeout = 15
net.ipv4.tcp_keepalive_time = 600
net.ipv4.tcp_syncookies = 1
net.ipv4.tcp_mtu_probing = 1
net.ipv4.ip_local_port_range = 1024 65535
vm.swappiness = ${swappiness}
vm.dirty_ratio = ${dirty}
vm.dirty_background_ratio = ${dirty_bg}
vm.overcommit_memory = ${overcommit}
fs.file-max = 1048576
EOF
        local applied=0 skipped=0 line
        while IFS= read -r line; do
            [[ "$line" =~ ^[[:space:]]*# ]] && continue
            [ -z "${line// /}" ] && continue
            if sysctl -w "$line" >/dev/null 2>&1; then
                applied=$((applied + 1))
            else
                skipped=$((skipped + 1))
            fi
        done < "$conf"
        echo -e "${C_GREEN}${name} 已生效 (应用 ${applied} 项${skipped:+，跳过 ${skipped} 项})${C_RESET}"
    }

    while true; do
        safe_clear
        local cur_mode
        cur_mode=$(grep -m1 '^# 模式:' "$conf" 2>/dev/null | sed 's/# 模式: //; s/ |.*//')
        echo -e "${C_CYAN}Linux 内核参数调优${C_RESET}"
        echo -e "当前模式: ${C_YELLOW}${cur_mode:-未配置 (系统默认)}${C_RESET}"
        echo -e "${C_CYAN}----------------------------------${C_RESET}"
        echo -e "1. 高性能网络模式 (大带宽/代理/低延迟)"
        echo -e "2. 网站高并发模式 (Nginx/Web 服务)"
        echo -e "3. 均衡优化模式   (日常通用推荐)"
        echo -e "4. 还原系统默认设置"
        echo -e "${C_CYAN}----------------------------------${C_RESET}"
        echo -e "${C_GRAY}0 / 直接回车: 返回上一级${C_RESET}"
        echo -e "${C_CYAN}----------------------------------${C_RESET}"
        local sub
        read -e -r -p "请输入你的选择: " sub
        [ -z "$sub" ] || [ "$sub" = "0" ] && return 0

        case "$sub" in
            1) apply_kernel_profile "高性能网络模式" "high"; pause_continue 0 ;;
            2) apply_kernel_profile "网站高并发模式" "web"; pause_continue 0 ;;
            3) apply_kernel_profile "均衡优化模式" "balanced"; pause_continue 0 ;;
            4)
                rm -f "$conf"
                sysctl --system >/dev/null 2>&1
                echo -e "${C_GREEN}已还原系统默认内核参数${C_RESET}"
                pause_continue 0
                ;;
            *) echo -e "${C_RED}无效输入!${C_RESET}"; pause_continue 1 ;;
        esac
    done
}

bbr_menu() {
    while true; do
        safe_clear
        local cc qdisc avail kver
        cc=$(sysctl -n net.ipv4.tcp_congestion_control 2>/dev/null || echo "N/A")
        qdisc=$(sysctl -n net.core.default_qdisc 2>/dev/null || echo "N/A")
        avail=$(sysctl -n net.ipv4.tcp_available_congestion_control 2>/dev/null || echo "N/A")
        kver=$(uname -r)

        echo -e "${C_CYAN}BBR 加速管理${C_RESET}"
        echo -e "${C_CYAN}----------------------------------${C_RESET}"
        echo -e "内核版本:   ${C_YELLOW}${kver}${C_RESET}"
        echo -e "当前算法:   ${C_GREEN}${cc}${C_RESET} (队列: ${C_GREEN}${qdisc}${C_RESET})"
        echo -e "可用算法:   ${C_GRAY}${avail}${C_RESET}"
        echo -e "${C_CYAN}----------------------------------${C_RESET}"
        echo -e "1. 开启原版 BBR + FQ ${C_YELLOW}★ 推荐${C_RESET}"
        echo -e "2. 开启原版 BBR + FQ_PIE"
        echo -e "3. 关闭 BBR (恢复 cubic + fq_codel)"
        echo -e "4. XanMod BBRv3 内核管理 (Debian/Ubuntu x86_64)"
        echo -e "5. Linux 内核网络参数调优"
        echo -e "${C_CYAN}----------------------------------${C_RESET}"
        echo -e "${C_GRAY}0 / 直接回车: 返回主菜单${C_RESET}"
        echo -e "${C_CYAN}----------------------------------${C_RESET}"
        local choice
        read -e -r -p "请输入你的选择: " choice
        [ -z "$choice" ] || [ "$choice" = "0" ] && return 0

        case "$choice" in
            1)
                require_root || continue
                bbr_apply bbr fq
                pause_continue $?
                ;;
            2)
                require_root || continue
                bbr_apply bbr fq_pie
                pause_continue $?
                ;;
            3)
                require_root || continue
                rm -f /etc/sysctl.d/99-vps-bbr.conf
                bbr_apply cubic fq_codel
                rm -f /etc/sysctl.d/99-vps-bbr.conf
                echo -e "${C_GREEN}已关闭 BBR${C_RESET}"
                pause_continue 0
                ;;
            4) xanmod_bbrv3_menu ;;
            5) kernel_optimize_menu ;;
            *)
                echo -e "${C_RED}无效输入!${C_RESET}"
                pause_continue 1
                ;;
        esac
    done
}

# ==============================================================================
# 6. Docker 管理
# ==============================================================================

docker_configure_mirrors() {
    require_root || return 1
    mkdir -p /etc/docker
    cat > /etc/docker/daemon.json <<'EOF'
{
  "registry-mirrors": [
    "https://docker.1ms.run",
    "https://docker.m.daocloud.io",
    "https://hub.rat.dev",
    "https://dockerproxy.net",
    "https://hub.1panel.dev"
  ]
}
EOF
    svc_ctl restart docker >/dev/null 2>&1 || true
    echo -e "${C_GREEN}Docker 镜像加速源已配置并重启服务${C_RESET}"
}

docker_install_env() {
    require_root || return 1
    echo -e "${C_CYAN}正在安装 / 更新 Docker 环境...${C_RESET}"
    local country
    country=$(curl -s --max-time 3 https://ipinfo.io/country 2>/dev/null || true)

    if command -v apt-get >/dev/null 2>&1 || command -v dnf >/dev/null 2>&1 || command -v yum >/dev/null 2>&1; then
        pkg_install curl
        if [ "$country" = "CN" ]; then
            curl -fsSL https://get.docker.com | sh -s -- --mirror Aliyun || return 1
        else
            curl -fsSL https://get.docker.com | sh || return 1
        fi
    else
        pkg_install docker docker-compose || return 1
    fi

    svc_ctl enable docker >/dev/null 2>&1 || true
    svc_ctl start docker >/dev/null 2>&1 || true
    if [ "$country" = "CN" ] && [ ! -f /etc/docker/daemon.json ]; then
        docker_configure_mirrors
    fi
    docker -v
}

docker_ps_menu() {
    while true; do
        safe_clear
        echo -e "${C_CYAN}Docker 容器管理${C_RESET}"
        echo -e "${C_CYAN}--------------------------------------------------------------${C_RESET}"
        docker ps -a --format "table {{.ID}}\t{{.Names}}\t{{.Status}}\t{{.Ports}}" 2>/dev/null || echo "Docker 未运行"
        echo -e "${C_CYAN}--------------------------------------------------------------${C_RESET}"
        echo -e "1. 创建新容器 (输入 docker run 命令)"
        echo -e "2. 启动指定容器             6. 启动所有容器"
        echo -e "3. 停止指定容器             7. 停止所有容器"
        echo -e "4. 删除指定容器             8. 删除所有容器"
        echo -e "5. 重启指定容器             9. 重启所有容器"
        echo -e "11. 进入容器终端            12. 查看容器日志"
        echo -e "13. 查看容器网络IP          14. 查看容器资源占用"
        echo -e "${C_CYAN}--------------------------------------------------------------${C_RESET}"
        echo -e "${C_GRAY}0 / 直接回车: 返回上一级${C_RESET}"
        echo -e "${C_CYAN}--------------------------------------------------------------${C_RESET}"
        local sub
        read -e -r -p "请输入你的选择: " sub
        [ -z "$sub" ] || [ "$sub" = "0" ] && return 0

        local target
        case "$sub" in
            1)
                read -e -r -p "请输入完整 docker run 命令 (直接回车返回): " target
                [ -z "$target" ] && continue
                eval "$target"
                pause_continue $?
                ;;
            2)
                read -e -r -p "请输入要启动的容器名/ID (空格分隔，回车返回): " target
                [ -z "$target" ] && continue
                docker start $target
                pause_continue $?
                ;;
            3)
                read -e -r -p "请输入要停止的容器名/ID (空格分隔，回车返回): " target
                [ -z "$target" ] && continue
                docker stop $target
                pause_continue $?
                ;;
            4)
                read -e -r -p "请输入要强制删除的容器名/ID (空格分隔，回车返回): " target
                [ -z "$target" ] && continue
                docker rm -f $target
                pause_continue $?
                ;;
            5)
                read -e -r -p "请输入要重启的容器名/ID (空格分隔，回车返回): " target
                [ -z "$target" ] && continue
                docker restart $target
                pause_continue $?
                ;;
            6) docker start $(docker ps -a -q) 2>/dev/null; pause_continue $? ;;
            7) docker stop $(docker ps -q) 2>/dev/null; pause_continue $? ;;
            8)
                if confirm_action "确定强制删除所有容器吗？"; then
                    docker rm -f $(docker ps -a -q) 2>/dev/null
                    pause_continue $?
                fi
                ;;
            9) docker restart $(docker ps -q) 2>/dev/null; pause_continue $? ;;
            11)
                read -e -r -p "请输入容器名/ID (回车返回): " target
                [ -z "$target" ] && continue
                docker exec -it "$target" /bin/bash 2>/dev/null || docker exec -it "$target" /bin/sh
                pause_continue $?
                ;;
            12)
                read -e -r -p "请输入容器名/ID (回车返回): " target
                [ -z "$target" ] && continue
                docker logs --tail 200 "$target"
                pause_continue $?
                ;;
            13)
                printf "%-24s %-22s %-18s\n" "容器名称" "网络名称" "IP地址"
                for cid in $(docker ps -q); do
                    docker inspect --format '{{.Name}}{{range $n,$c := .NetworkSettings.Networks}} {{$n}} {{$c.IPAddress}}{{end}}' "$cid" | \
                    awk '{name=$1; sub(/^\//,"",name); for(i=2;i<=NF;i+=2) printf "%-24s %-22s %-18s\n", name, $i, $(i+1)}'
                done
                pause_continue 0
                ;;
            14)
                docker stats --no-stream
                pause_continue $?
                ;;
            *)
                echo -e "${C_RED}无效输入!${C_RESET}"
                pause_continue 1
                ;;
        esac
    done
}

docker_image_menu() {
    while true; do
        safe_clear
        echo -e "${C_CYAN}Docker 镜像管理${C_RESET}"
        echo -e "${C_CYAN}--------------------------------------------------------------${C_RESET}"
        docker image ls 2>/dev/null || true
        echo -e "${C_CYAN}--------------------------------------------------------------${C_RESET}"
        echo -e "1. 拉取 / 更新指定镜像      3. 清理悬空镜像 (dangling)"
        echo -e "2. 删除指定镜像             4. 删除所有未使用镜像"
        echo -e "${C_CYAN}--------------------------------------------------------------${C_RESET}"
        echo -e "${C_GRAY}0 / 直接回车: 返回上一级${C_RESET}"
        echo -e "${C_CYAN}--------------------------------------------------------------${C_RESET}"
        local sub imgs name
        read -e -r -p "请输入你的选择: " sub
        [ -z "$sub" ] || [ "$sub" = "0" ] && return 0

        case "$sub" in
            1)
                read -e -r -p "请输入镜像名 (空格分隔，回车返回): " imgs
                [ -z "$imgs" ] && continue
                for name in $imgs; do docker pull "$name"; done
                pause_continue $?
                ;;
            2)
                read -e -r -p "请输入要删除的镜像名/ID (空格分隔，回车返回): " imgs
                [ -z "$imgs" ] && continue
                docker rmi -f $imgs
                pause_continue $?
                ;;
            3)
                docker image prune -f
                pause_continue $?
                ;;
            4)
                if confirm_action "确定删除所有未被容器使用的镜像吗？"; then
                    docker image prune -af
                    pause_continue $?
                fi
                ;;
            *)
                echo -e "${C_RED}无效输入!${C_RESET}"
                pause_continue 1
                ;;
        esac
    done
}

docker_network_menu() {
    while true; do
        safe_clear
        echo -e "${C_CYAN}Docker 网络管理${C_RESET}"
        echo -e "${C_CYAN}--------------------------------------------------------------${C_RESET}"
        docker network ls 2>/dev/null || true
        echo -e "${C_CYAN}--------------------------------------------------------------${C_RESET}"
        echo -e "1. 创建网络    2. 容器加入网络    3. 容器退出网络    4. 删除网络"
        echo -e "${C_CYAN}--------------------------------------------------------------${C_RESET}"
        echo -e "${C_GRAY}0 / 直接回车: 返回上一级${C_RESET}"
        echo -e "${C_CYAN}--------------------------------------------------------------${C_RESET}"
        local sub net containers c
        read -e -r -p "请输入你的选择: " sub
        [ -z "$sub" ] || [ "$sub" = "0" ] && return 0

        case "$sub" in
            1)
                read -e -r -p "请输入新网络名称 (回车返回): " net
                [ -z "$net" ] && continue
                docker network create "$net"
                pause_continue $?
                ;;
            2)
                read -e -r -p "请输入网络名称 (回车返回): " net
                [ -z "$net" ] && continue
                read -e -r -p "请输入容器名 (空格分隔): " containers
                for c in $containers; do docker network connect "$net" "$c"; done
                pause_continue $?
                ;;
            3)
                read -e -r -p "请输入网络名称 (回车返回): " net
                [ -z "$net" ] && continue
                read -e -r -p "请输入容器名 (空格分隔): " containers
                for c in $containers; do docker network disconnect "$net" "$c"; done
                pause_continue $?
                ;;
            4)
                read -e -r -p "请输入要删除的网络名称 (回车返回): " net
                [ -z "$net" ] && continue
                docker network rm "$net"
                pause_continue $?
                ;;
            *)
                echo -e "${C_RED}无效输入!${C_RESET}"
                pause_continue 1
                ;;
        esac
    done
}

docker_volume_menu() {
    while true; do
        safe_clear
        echo -e "${C_CYAN}Docker 卷管理${C_RESET}"
        echo -e "${C_CYAN}--------------------------------------------------------------${C_RESET}"
        docker volume ls 2>/dev/null || true
        echo -e "${C_CYAN}--------------------------------------------------------------${C_RESET}"
        echo -e "1. 创建新卷        2. 删除指定卷        3. 清理所有未使用卷"
        echo -e "${C_CYAN}--------------------------------------------------------------${C_RESET}"
        echo -e "${C_GRAY}0 / 直接回车: 返回上一级${C_RESET}"
        echo -e "${C_CYAN}--------------------------------------------------------------${C_RESET}"
        local sub vol
        read -e -r -p "请输入你的选择: " sub
        [ -z "$sub" ] || [ "$sub" = "0" ] && return 0

        case "$sub" in
            1)
                read -e -r -p "请输入新卷名称 (回车返回): " vol
                [ -z "$vol" ] && continue
                docker volume create "$vol"
                pause_continue $?
                ;;
            2)
                read -e -r -p "请输入要删除的卷名 (空格分隔，回车返回): " vol
                [ -z "$vol" ] && continue
                docker volume rm $vol
                pause_continue $?
                ;;
            3)
                if confirm_action "确定清理所有未使用的卷吗？"; then
                    docker volume prune -f
                    pause_continue $?
                fi
                ;;
            *)
                echo -e "${C_RED}无效输入!${C_RESET}"
                pause_continue 1
                ;;
        esac
    done
}

docker_ipv6_toggle() {
    local mode="$1"
    require_root || return 1
    pkg_install jq
    local cfg="/etc/docker/daemon.json"
    mkdir -p /etc/docker
    [ -f "$cfg" ] || echo '{}' > "$cfg"

    if [ "$mode" = "on" ]; then
        local updated
        updated=$(jq '. + {ipv6: true, "fixed-cidr-v6": "fd00:dead:beef::/64"}' "$cfg") && \
        echo "$updated" > "$cfg" && \
        svc_ctl restart docker
        echo -e "${C_GREEN}Docker IPv6 已开启${C_RESET}"
    else
        local updated
        updated=$(jq 'del(.["fixed-cidr-v6"]) | .ipv6 = false' "$cfg") && \
        echo "$updated" > "$cfg" && \
        svc_ctl restart docker
        echo -e "${C_GREEN}Docker IPv6 已关闭${C_RESET}"
    fi
}

docker_menu() {
    while true; do
        safe_clear
        echo -e "${C_CYAN}Docker 管理${C_RESET}"
        if command -v docker >/dev/null 2>&1; then
            local c_cnt i_cnt n_cnt v_cnt
            c_cnt=$(docker ps -a -q 2>/dev/null | wc -l | tr -d ' ')
            i_cnt=$(docker images -q 2>/dev/null | wc -l | tr -d ' ')
            n_cnt=$(docker network ls -q 2>/dev/null | wc -l | tr -d ' ')
            v_cnt=$(docker volume ls -q 2>/dev/null | wc -l | tr -d ' ')
            echo -e "${C_GREEN}Docker 已安装${C_RESET} | 容器: ${C_GREEN}${c_cnt}${C_RESET}  镜像: ${C_GREEN}${i_cnt}${C_RESET}  网络: ${C_GREEN}${n_cnt}${C_RESET}  卷: ${C_GREEN}${v_cnt}${C_RESET}"
        else
            echo -e "${C_YELLOW}Docker 尚未安装${C_RESET}"
        fi
        echo -e "${C_CYAN}----------------------------------${C_RESET}"
        echo -e "1.  安装 / 更新 Docker 环境 ${C_YELLOW}★${C_RESET}"
        echo -e "2.  查看 Docker 全局状态"
        echo -e "3.  Docker 容器管理 ${C_YELLOW}★${C_RESET}"
        echo -e "4.  Docker 镜像管理"
        echo -e "5.  Docker 网络管理"
        echo -e "6.  Docker 卷管理"
        echo -e "7.  清理无用的容器/镜像/网络/卷"
        echo -e "8.  写入国内 Docker 镜像加速源"
        echo -e "9.  编辑 daemon.json 配置文件"
        echo -e "10. 开启 Docker IPv6 访问"
        echo -e "11. 关闭 Docker IPv6 访问"
        echo -e "12. 卸载 Docker 环境"
        echo -e "${C_CYAN}----------------------------------${C_RESET}"
        echo -e "${C_GRAY}0 / 直接回车: 返回主菜单${C_RESET}"
        echo -e "${C_CYAN}----------------------------------${C_RESET}"
        local choice
        read -e -r -p "请输入你的选择: " choice
        [ -z "$choice" ] || [ "$choice" = "0" ] && return 0

        case "$choice" in
            1) safe_clear; docker_install_env; pause_continue $? ;;
            2)
                safe_clear
                docker -v 2>/dev/null || { echo "Docker 未安装"; pause_continue 1; continue; }
                docker compose version 2>/dev/null || true
                echo -e "\n--- 镜像 ---"; docker image ls
                echo -e "\n--- 容器 ---"; docker ps -a
                echo -e "\n--- 卷 ---"; docker volume ls
                echo -e "\n--- 网络 ---"; docker network ls
                pause_continue 0
                ;;
            3) docker_ps_menu ;;
            4) docker_image_menu ;;
            5) docker_network_menu ;;
            6) docker_volume_menu ;;
            7)
                if confirm_action "确定清理所有未使用的镜像、容器、网络和卷吗？"; then
                    docker system prune -af --volumes
                    pause_continue $?
                fi
                ;;
            8) docker_configure_mirrors; pause_continue $? ;;
            9)
                require_root || continue
                pkg_install nano
                mkdir -p /etc/docker
                ${EDITOR:-nano} /etc/docker/daemon.json
                svc_ctl restart docker
                pause_continue $?
                ;;
            10) docker_ipv6_toggle on; pause_continue $? ;;
            11) docker_ipv6_toggle off; pause_continue $? ;;
            12)
                require_root || continue
                if confirm_action "危险操作：确定彻底卸载 Docker 环境吗？"; then
                    docker ps -a -q 2>/dev/null | xargs -r docker rm -f
                    docker images -q 2>/dev/null | xargs -r docker rmi -f
                    pkg_remove docker docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin docker-compose
                    rm -rf /etc/docker/daemon.json
                    hash -r
                    pause_continue $?
                fi
                ;;
            *)
                echo -e "${C_RED}无效输入!${C_RESET}"
                pause_continue 1
                ;;
        esac
    done
}

# ==============================================================================
# 7. 测试脚本合集
# ==============================================================================

test_menu() {
    while true; do
        safe_clear
        echo -e "${C_CYAN}测试脚本合集${C_RESET}"
        echo -e "${C_CYAN}----------------------------------${C_RESET}"
        echo -e "${C_YELLOW}[IP 与解锁检测]${C_RESET}"
        echo -e "1.  IP 质量体检脚本 (IP.Check.Place) ${C_YELLOW}★${C_RESET}"
        echo -e "2.  Region 流媒体解锁测试 (check.unlock.media)"
        echo -e "3.  ChatGPT / OpenAI 解锁状态检测"
        echo -e "${C_YELLOW}[网络质量与回程测速]${C_RESET}"
        echo -e "11. NetQuality 网络质量体检 ${C_YELLOW}★${C_RESET}"
        echo -e "12. NextTrace 快速三网回程路由"
        echo -e "13. NextTrace 指定 IP 回程路由"
        echo -e "14. backtrace 三网回程线路测试"
        echo -e "15. i-abc 多功能测速脚本"
        echo -e "16. Superspeed 三网测速"
        echo -e "17. TcpQuality TCP 重传探测"
        echo -e "${C_YELLOW}[硬件与综合测评]${C_RESET}"
        echo -e "21. YABS 综合性能测试 (Geekbench 5 + 磁盘 + 网络)"
        echo -e "22. GB5 CPU 性能测试 (i-abc/GB5)"
        echo -e "23. Bench.sh 基础性能测试"
        echo -e "24. 融合怪测评 ECS (spiritLHLS/ecs) ${C_YELLOW}★${C_RESET}"
        echo -e "25. NodeQuality 综合测评 ${C_YELLOW}★${C_RESET}"
        echo -e "${C_CYAN}----------------------------------${C_RESET}"
        echo -e "${C_GRAY}0 / 直接回车: 返回主菜单${C_RESET}"
        echo -e "${C_CYAN}----------------------------------${C_RESET}"
        local choice
        read -e -r -p "请输入你的选择: " choice
        [ -z "$choice" ] || [ "$choice" = "0" ] && return 0

        safe_clear
        case "$choice" in
            1)  bash <(curl -Ls https://IP.Check.Place) ;;
            2)  bash <(curl -Ls https://check.unlock.media) ;;
            3)  bash <(curl -Ls https://cdn.jsdelivr.net/gh/missuo/OpenAI-Checker/openai.sh) ;;
            11) bash <(curl -sL https://Net.Check.Place) ;;
            12)
                curl -fsSL https://nxtrace.org/nt | bash && nexttrace --fast-trace --tcp
                ;;
            13)
                echo "参考测试 IP:"
                echo "  北京电信: 219.141.136.12 | 北京联通: 202.106.50.1  | 北京移动: 221.179.155.161"
                echo "  上海电信: 202.96.209.133 | 上海联通: 210.22.97.1   | 上海移动: 211.136.112.200"
                echo "  广州电信: 58.60.188.222  | 广州联通: 210.21.196.6  | 广州移动: 120.196.165.24"
                local testip
                read -e -r -p "请输入目标 IP (直接回车返回): " testip
                [ -z "$testip" ] && continue
                curl -fsSL https://nxtrace.org/nt | bash && nexttrace "$testip"
                ;;
            14) curl -sSf https://raw.githubusercontent.com/ludashi2020/backtrace/main/install.sh | sh ;;
            15) bash <(curl -sL https://raw.githubusercontent.com/i-abc/Speedtest/main/speedtest.sh) ;;
            16) bash <(curl -Lso- https://git.io/superspeed_uxh) ;;
            17) bash <(curl -sL https://raw.githubusercontent.com/ibsgss/TcpQuality/main/runTcpQuality.sh) ;;
            21) curl -sL yabs.sh | bash -s -- -i -5 ;;
            22) bash <(curl -fsSL https://raw.githubusercontent.com/i-abc/GB5/main/gb5-test.sh) ;;
            23) curl -Lso- bench.sh | bash ;;
            24) bash <(curl -Ls https://raw.githubusercontent.com/spiritLHLS/ecs/main/ecs.sh) ;;
            25) bash <(curl -sL https://run.NodeQuality.com) ;;
            *)
                echo -e "${C_RED}无效输入!${C_RESET}"
                pause_continue 1
                continue
                ;;
        esac
        pause_continue $?
    done
}

# ==============================================================================
# 8. 系统工具 (含二级/三级子菜单，全部支持直接回车返回上一级)
# ==============================================================================

ssh_restart_service() {
    svc_ctl restart sshd >/dev/null 2>&1 || svc_ctl restart ssh >/dev/null 2>&1
}

tool_shortcut_menu() {
    require_root || return 1
    while true; do
        safe_clear
        echo -e "${C_CYAN}设置脚本启动快捷键${C_RESET}"
        echo -e "当前默认命令: ${C_YELLOW}${SHORTCUT_NAME}${C_RESET} -> ${INSTALL_BIN}"
        echo -e "${C_CYAN}----------------------------------${C_RESET}"
        local key
        read -e -r -p "请输入新的快捷命令 (直接回车返回): " key
        [ -z "$key" ] || [ "$key" = "0" ] && return 0
        if [[ ! "$key" =~ ^[a-zA-Z0-9_-]+$ ]]; then
            echo -e "${C_RED}快捷键只能包含字母、数字、下划线或连字符${C_RESET}"
            pause_continue 1
            continue
        fi
        ln -sf "$INSTALL_BIN" "/usr/local/bin/${key}"
        echo -e "${C_GREEN}快捷键 '${key}' 已设置成功，随时输入 ${key} 即可启动！${C_RESET}"
        pause_continue 0
        return 0
    done
}

tool_ssh_port_menu() {
    require_root || return 1
    while true; do
        safe_clear
        local cur_port
        cur_port=$(grep -E '^[[:space:]]*Port[[:space:]]+[0-9]+' /etc/ssh/sshd_config 2>/dev/null | awk '{print $2}' | head -n1)
        cur_port="${cur_port:-22}"
        echo -e "${C_CYAN}修改 SSH 连接端口${C_RESET}"
        echo -e "当前 SSH 端口: ${C_YELLOW}${cur_port}${C_RESET}"
        echo -e "${C_CYAN}----------------------------------${C_RESET}"
        local new_port
        read -e -r -p "请输入新的端口号 1-65535 (直接回车返回): " new_port
        [ -z "$new_port" ] || [ "$new_port" = "0" ] && return 0

        if ! [[ "$new_port" =~ ^[0-9]+$ ]] || [ "$new_port" -lt 1 ] || [ "$new_port" -gt 65535 ]; then
            echo -e "${C_RED}端口号无效，请输入 1 到 65535 之间的数字${C_RESET}"
            pause_continue 1
            continue
        fi

        cp -f /etc/ssh/sshd_config /etc/ssh/sshd_config.bak
        sed -i '/^[[:space:]]*#\?[[:space:]]*Port[[:space:]]\+/d' /etc/ssh/sshd_config
        sed -i "1i Port ${new_port}" /etc/ssh/sshd_config

        if command -v sshd >/dev/null 2>&1 && ! sshd -t; then
            cp -f /etc/ssh/sshd_config.bak /etc/ssh/sshd_config
            echo -e "${C_RED}sshd 配置语法校验失败，已自动回滚${C_RESET}"
            pause_continue 1
            continue
        fi

        # 若防火墙启用则自动放行新端口
        if command -v ufw >/dev/null 2>&1 && ufw status 2>/dev/null | grep -q "Status: active"; then
            ufw allow "${new_port}/tcp" >/dev/null 2>&1 || true
        elif command -v iptables >/dev/null 2>&1; then
            iptables -I INPUT 1 -p tcp --dport "$new_port" -j ACCEPT >/dev/null 2>&1 || true
        fi

        ssh_restart_service
        echo -e "${C_GREEN}SSH 端口已修改为 ${new_port}，请用新端口测试连接后再关闭当前会话！${C_RESET}"
        pause_continue 0
        return 0
    done
}

tool_ssh_auth_menu() {
    require_root || return 1
    while true; do
        safe_clear
        local key_stat pwd_stat
        key_stat=$(grep -Ei '^[[:space:]]*PubkeyAuthentication' /etc/ssh/sshd_config 2>/dev/null | tail -n1 | awk '{print $2}')
        pwd_stat=$(grep -Ei '^[[:space:]]*PasswordAuthentication' /etc/ssh/sshd_config 2>/dev/null | tail -n1 | awk '{print $2}')
        echo -e "${C_CYAN}SSH 登录与密钥管理${C_RESET}"
        echo -e "公钥登录: ${C_YELLOW}${key_stat:-默认}${C_RESET} | 密码登录: ${C_YELLOW}${pwd_stat:-默认}${C_RESET}"
        echo -e "${C_CYAN}----------------------------------${C_RESET}"
        echo -e "1. 开启密码登录模式 (并可重设密码)"
        echo -e "2. 生成新 Ed25519 密钥对并禁用密码登录"
        echo -e "3. 手动粘贴导入公钥"
        echo -e "4. 从 GitHub 用户名导入公钥"
        echo -e "5. 从 URL 导入公钥"
        echo -e "6. 查看 / 编辑 authorized_keys"
        echo -e "${C_CYAN}----------------------------------${C_RESET}"
        echo -e "${C_GRAY}0 / 直接回车: 返回上一级${C_RESET}"
        echo -e "${C_CYAN}----------------------------------${C_RESET}"
        local sub
        read -e -r -p "请输入你的选择: " sub
        [ -z "$sub" ] || [ "$sub" = "0" ] && return 0

        enable_key_only() {
            sed -i -e 's/^\s*#\?\s*PermitRootLogin .*/PermitRootLogin prohibit-password/' \
                   -e 's/^\s*#\?\s*PasswordAuthentication .*/PasswordAuthentication no/' \
                   -e 's/^\s*#\?\s*PubkeyAuthentication .*/PubkeyAuthentication yes/' /etc/ssh/sshd_config
            ssh_restart_service
            echo -e "${C_GREEN}已开启仅密钥登录并重启 SSH${C_RESET}"
        }

        case "$sub" in
            1)
                local target_user
                read -e -r -p "输入修改密码的用户名 (默认 root，输入 - 跳过改密): " target_user
                target_user="${target_user:-root}"
                if [ "$target_user" != "-" ]; then
                    passwd "$target_user" || { pause_continue 1; continue; }
                fi
                sed -i -e 's/^\s*#\?\s*PermitRootLogin .*/PermitRootLogin yes/' \
                       -e 's/^\s*#\?\s*PasswordAuthentication .*/PasswordAuthentication yes/' /etc/ssh/sshd_config
                ssh_restart_service
                echo -e "${C_GREEN}已开启 SSH 密码登录${C_RESET}"
                pause_continue 0
                ;;
            2)
                mkdir -p "${HOME}/.ssh" && chmod 700 "${HOME}/.ssh"
                ssh-keygen -t ed25519 -f "${HOME}/.ssh/vt_id_ed25519" -N "" -C "vps-tools"
                cat "${HOME}/.ssh/vt_id_ed25519.pub" >> "${HOME}/.ssh/authorized_keys"
                chmod 600 "${HOME}/.ssh/authorized_keys"
                echo -e "${C_YELLOW}请务必复制并保存以下私钥:${C_RESET}"
                echo "----------------------------------"
                cat "${HOME}/.ssh/vt_id_ed25519"
                echo "----------------------------------"
                enable_key_only
                pause_continue 0
                ;;
            3)
                local pub
                read -e -r -p "请粘贴 SSH 公钥 (直接回车返回): " pub
                [ -z "$pub" ] && continue
                if [[ ! "$pub" =~ ^ssh-(rsa|ed25519|ecdsa) ]]; then
                    echo -e "${C_RED}公钥格式不正确${C_RESET}"
                    pause_continue 1
                    continue
                fi
                mkdir -p "${HOME}/.ssh" && chmod 700 "${HOME}/.ssh"
                touch "${HOME}/.ssh/authorized_keys" && chmod 600 "${HOME}/.ssh/authorized_keys"
                grep -Fxq "$pub" "${HOME}/.ssh/authorized_keys" || echo "$pub" >> "${HOME}/.ssh/authorized_keys"
                if confirm_action "是否同时关闭密码登录，改为仅密钥登录？"; then
                    enable_key_only
                fi
                pause_continue 0
                ;;
            4|5)
                local url="" gh_user=""
                if [ "$sub" = "4" ]; then
                    read -e -r -p "请输入 GitHub 用户名 (直接回车返回): " gh_user
                    [ -z "$gh_user" ] && continue
                    url="https://github.com/${gh_user}.keys"
                else
                    read -e -r -p "请输入公钥 URL (直接回车返回): " url
                    [ -z "$url" ] && continue
                fi
                local tmp_keys
                tmp_keys=$(mktemp)
                if curl -fsSL --max-time 10 "$url" -o "$tmp_keys" && [ -s "$tmp_keys" ]; then
                    mkdir -p "${HOME}/.ssh" && chmod 700 "${HOME}/.ssh"
                    touch "${HOME}/.ssh/authorized_keys" && chmod 600 "${HOME}/.ssh/authorized_keys"
                    local added=0 line
                    while IFS= read -r line; do
                        [[ -z "$line" || "$line" =~ ^# ]] && continue
                        if ! grep -Fxq "$line" "${HOME}/.ssh/authorized_keys"; then
                            echo "$line" >> "${HOME}/.ssh/authorized_keys"
                            added=$((added + 1))
                        fi
                    done < "$tmp_keys"
                    rm -f "$tmp_keys"
                    echo -e "${C_GREEN}成功导入 ${added} 条公钥${C_RESET}"
                    if [ "$added" -gt 0 ] && confirm_action "是否关闭密码登录，改为仅密钥登录？"; then
                        enable_key_only
                    fi
                    pause_continue 0
                else
                    rm -f "$tmp_keys"
                    echo -e "${C_RED}拉取公钥失败或内容为空${C_RESET}"
                    pause_continue 1
                fi
                ;;
            6)
                mkdir -p "${HOME}/.ssh" && touch "${HOME}/.ssh/authorized_keys"
                cat -n "${HOME}/.ssh/authorized_keys"
                if confirm_action "是否使用编辑器修改 authorized_keys？"; then
                    pkg_install nano
                    ${EDITOR:-nano} "${HOME}/.ssh/authorized_keys"
                fi
                pause_continue 0
                ;;
            *)
                echo -e "${C_RED}无效输入!${C_RESET}"
                pause_continue 1
                ;;
        esac
    done
}

tool_dns_menu() {
    require_root || return 1
    while true; do
        safe_clear
        echo -e "${C_CYAN}优化 DNS 地址${C_RESET}"
        echo -e "${C_CYAN}----------------------------------${C_RESET}"
        echo "当前 /etc/resolv.conf:"
        cat /etc/resolv.conf 2>/dev/null
        echo -e "${C_CYAN}----------------------------------${C_RESET}"
        echo -e "1. 海外优选 DNS (1.1.1.1 / 8.8.8.8)"
        echo -e "2. 国内优选 DNS (223.5.5.5 / 119.29.29.29)"
        echo -e "3. 手动编辑 /etc/resolv.conf"
        echo -e "${C_CYAN}----------------------------------${C_RESET}"
        echo -e "${C_GRAY}0 / 直接回车: 返回上一级${C_RESET}"
        echo -e "${C_CYAN}----------------------------------${C_RESET}"
        local sub
        read -e -r -p "请输入你的选择: " sub
        [ -z "$sub" ] || [ "$sub" = "0" ] && return 0

        chattr -i /etc/resolv.conf 2>/dev/null || true
        case "$sub" in
            1)
                cat > /etc/resolv.conf <<'EOF'
nameserver 1.1.1.1
nameserver 8.8.8.8
nameserver 2606:4700:4700::1111
nameserver 2001:4860:4860::8888
EOF
                echo -e "${C_GREEN}已设置为海外 DNS${C_RESET}"
                pause_continue 0
                ;;
            2)
                cat > /etc/resolv.conf <<'EOF'
nameserver 223.5.5.5
nameserver 119.29.29.29
nameserver 2400:3200::1
EOF
                echo -e "${C_GREEN}已设置为国内 DNS${C_RESET}"
                pause_continue 0
                ;;
            3)
                pkg_install nano
                ${EDITOR:-nano} /etc/resolv.conf
                pause_continue $?
                ;;
            *)
                echo -e "${C_RED}无效输入!${C_RESET}"
                pause_continue 1
                ;;
        esac
    done
}

tool_ipv46_menu() {
    require_root || return 1
    while true; do
        safe_clear
        local mode="IPv6 优先 (系统默认)"
        if grep -Eq '^\s*precedence\s+::ffff:0:0/96\s+100\s*$' /etc/gai.conf 2>/dev/null; then
            mode="IPv4 优先"
        fi
        echo -e "${C_CYAN}IPv4 / IPv6 优先级设置${C_RESET}"
        echo -e "当前策略: ${C_YELLOW}${mode}${C_RESET}"
        echo -e "${C_CYAN}----------------------------------${C_RESET}"
        echo -e "1. 设置 IPv4 优先"
        echo -e "2. 设置 IPv6 优先"
        echo -e "${C_CYAN}----------------------------------${C_RESET}"
        echo -e "${C_GRAY}0 / 直接回车: 返回上一级${C_RESET}"
        echo -e "${C_CYAN}----------------------------------${C_RESET}"
        local sub
        read -e -r -p "请输入你的选择: " sub
        [ -z "$sub" ] || [ "$sub" = "0" ] && return 0

        case "$sub" in
            1)
                touch /etc/gai.conf
                sed -i '/::ffff:0:0\/96/d' /etc/gai.conf
                echo "precedence ::ffff:0:0/96  100" >> /etc/gai.conf
                echo -e "${C_GREEN}已切换为 IPv4 优先${C_RESET}"
                pause_continue 0
                ;;
            2)
                sed -i '/::ffff:0:0\/96/d' /etc/gai.conf 2>/dev/null || true
                echo -e "${C_GREEN}已切换为 IPv6 优先${C_RESET}"
                pause_continue 0
                ;;
            *)
                echo -e "${C_RED}无效输入!${C_RESET}"
                pause_continue 1
                ;;
        esac
    done
}

tool_swap_menu() {
    require_root || return 1
    set_swap_size() {
        local mb="$1"
        if ! [[ "$mb" =~ ^[0-9]+$ ]] || [ "$mb" -lt 64 ]; then
            echo -e "${C_RED}请输入大于等于 64 的整数 (单位 MB)${C_RESET}"
            return 1
        fi
        swapoff /swapfile 2>/dev/null || true
        rm -f /swapfile
        if ! fallocate -l "${mb}M" /swapfile 2>/dev/null; then
            dd if=/dev/zero of=/swapfile bs=1M count="$mb" status=progress
        fi
        chmod 600 /swapfile
        if mkswap /swapfile && swapon /swapfile; then
            sed -i '/\/swapfile/d' /etc/fstab
            echo "/swapfile swap swap defaults 0 0" >> /etc/fstab
            echo -e "${C_GREEN}虚拟内存已设置为 ${mb}M${C_RESET}"
        else
            rm -f /swapfile
            sed -i '/\/swapfile/d' /etc/fstab
            echo -e "${C_RED}启用 Swap 失败（LXC 容器或受限虚拟化环境可能不支持 swapon）${C_RESET}"
            return 1
        fi
    }

    while true; do
        safe_clear
        local swap_info
        swap_info=$(free -m | awk 'NR==3{printf "%sM / %sM (%.1f%%)", $3, $2, ($2>0?$3*100/$2:0)}')
        echo -e "${C_CYAN}虚拟内存 (Swap) 管理${C_RESET}"
        echo -e "当前 Swap: ${C_YELLOW}${swap_info}${C_RESET}"
        echo -e "${C_CYAN}----------------------------------${C_RESET}"
        echo -e "1. 分配 1024M (1G)    2. 分配 2048M (2G)"
        echo -e "3. 分配 4096M (4G)    4. 自定义大小 (MB)"
        echo -e "5. 关闭并删除 /swapfile"
        echo -e "${C_CYAN}----------------------------------${C_RESET}"
        echo -e "${C_GRAY}0 / 直接回车: 返回上一级${C_RESET}"
        echo -e "${C_CYAN}----------------------------------${C_RESET}"
        local sub custom_mb
        read -e -r -p "请输入你的选择: " sub
        [ -z "$sub" ] || [ "$sub" = "0" ] && return 0

        case "$sub" in
            1) set_swap_size 1024; pause_continue $? ;;
            2) set_swap_size 2048; pause_continue $? ;;
            3) set_swap_size 4096; pause_continue $? ;;
            4)
                read -e -r -p "请输入 Swap 大小 (MB，直接回车返回): " custom_mb
                [ -z "$custom_mb" ] && continue
                set_swap_size "$custom_mb"
                pause_continue $?
                ;;
            5)
                swapoff /swapfile 2>/dev/null || true
                rm -f /swapfile
                sed -i '/\/swapfile/d' /etc/fstab
                echo -e "${C_GREEN}已删除 /swapfile${C_RESET}"
                pause_continue 0
                ;;
            *) echo -e "${C_RED}无效输入!${C_RESET}"; pause_continue 1 ;;
        esac
    done
}

tool_timezone_menu() {
    require_root || return 1
    apply_tz() {
        local tz="$1"
        if command -v timedatectl >/dev/null 2>&1 && [ -d /run/systemd/system ]; then
            timedatectl set-timezone "$tz"
        else
            pkg_install tzdata
            ln -sf "/usr/share/zoneinfo/${tz}" /etc/localtime
            echo "$tz" > /etc/timezone 2>/dev/null || true
        fi
        echo -e "${C_GREEN}时区已切换为 ${tz}${C_RESET}"
    }

    while true; do
        safe_clear
        echo -e "${C_CYAN}系统时区调整${C_RESET}"
        echo -e "当前时区: ${C_YELLOW}$(current_timezone)${C_RESET} | 时间: ${C_YELLOW}$(date '+%Y-%m-%d %H:%M:%S')${C_RESET}"
        echo -e "${C_CYAN}----------------------------------${C_RESET}"
        echo -e "1. 上海 (Asia/Shanghai)       2. 香港 (Asia/Hong_Kong)"
        echo -e "3. 东京 (Asia/Tokyo)          4. 新加坡 (Asia/Singapore)"
        echo -e "5. 伦敦 (Europe/London)       6. 法兰克福 (Europe/Berlin)"
        echo -e "7. 美西 (America/Los_Angeles) 8. 美东 (America/New_York)"
        echo -e "9. UTC  (标准时间)"
        echo -e "${C_CYAN}----------------------------------${C_RESET}"
        echo -e "${C_GRAY}0 / 直接回车: 返回上一级${C_RESET}"
        echo -e "${C_CYAN}----------------------------------${C_RESET}"
        local sub
        read -e -r -p "请输入你的选择: " sub
        [ -z "$sub" ] || [ "$sub" = "0" ] && return 0

        case "$sub" in
            1) apply_tz Asia/Shanghai; pause_continue $? ;;
            2) apply_tz Asia/Hong_Kong; pause_continue $? ;;
            3) apply_tz Asia/Tokyo; pause_continue $? ;;
            4) apply_tz Asia/Singapore; pause_continue $? ;;
            5) apply_tz Europe/London; pause_continue $? ;;
            6) apply_tz Europe/Berlin; pause_continue $? ;;
            7) apply_tz America/Los_Angeles; pause_continue $? ;;
            8) apply_tz America/New_York; pause_continue $? ;;
            9) apply_tz UTC; pause_continue $? ;;
            *) echo -e "${C_RED}无效输入!${C_RESET}"; pause_continue 1 ;;
        esac
    done
}

tool_firewall_menu() {
    require_root || return 1
    pkg_install iptables
    while true; do
        safe_clear
        echo -e "${C_CYAN}防火墙管理 (iptables)${C_RESET}"
        echo -e "${C_CYAN}----------------------------------${C_RESET}"
        iptables -L INPUT -n --line-numbers | head -n 20
        echo -e "${C_CYAN}----------------------------------${C_RESET}"
        echo -e "1. 开放指定端口 (TCP+UDP)     2. 关闭指定端口 (TCP+UDP)"
        echo -e "3. 放行指定 IP / 网段         4. 封禁指定 IP / 网段"
        echo -e "5. 删除指定规则行号           6. 开放所有端口 (清空规则)"
        echo -e "${C_CYAN}----------------------------------${C_RESET}"
        echo -e "${C_GRAY}0 / 直接回车: 返回上一级${C_RESET}"
        echo -e "${C_CYAN}----------------------------------${C_RESET}"
        local sub val
        read -e -r -p "请输入你的选择: " sub
        [ -z "$sub" ] || [ "$sub" = "0" ] && return 0

        case "$sub" in
            1)
                read -e -r -p "请输入要开放的端口号 (回车返回): " val
                [ -z "$val" ] && continue
                iptables -I INPUT 1 -p tcp --dport "$val" -j ACCEPT
                iptables -I INPUT 1 -p udp --dport "$val" -j ACCEPT
                echo -e "${C_GREEN}已开放端口 ${val}${C_RESET}"
                pause_continue 0
                ;;
            2)
                read -e -r -p "请输入要屏蔽的端口号 (回车返回): " val
                [ -z "$val" ] && continue
                iptables -I INPUT 1 -p tcp --dport "$val" -j DROP
                iptables -I INPUT 1 -p udp --dport "$val" -j DROP
                echo -e "${C_GREEN}已屏蔽端口 ${val}${C_RESET}"
                pause_continue 0
                ;;
            3)
                read -e -r -p "请输入要放行的 IP/CIDR (回车返回): " val
                [ -z "$val" ] && continue
                iptables -I INPUT 1 -s "$val" -j ACCEPT
                echo -e "${C_GREEN}已放行 ${val}${C_RESET}"
                pause_continue 0
                ;;
            4)
                read -e -r -p "请输入要封禁的 IP/CIDR (回车返回): " val
                [ -z "$val" ] && continue
                iptables -I INPUT 1 -s "$val" -j DROP
                echo -e "${C_GREEN}已封禁 ${val}${C_RESET}"
                pause_continue 0
                ;;
            5)
                read -e -r -p "请输入要删除的 INPUT 规则行号 (回车返回): " val
                [ -z "$val" ] && continue
                iptables -D INPUT "$val"
                pause_continue $?
                ;;
            6)
                if confirm_action "确定清空所有 iptables 规则并放行全部端口吗？"; then
                    iptables -P INPUT ACCEPT
                    iptables -P FORWARD ACCEPT
                    iptables -P OUTPUT ACCEPT
                    iptables -F
                    echo -e "${C_GREEN}已放行全部端口${C_RESET}"
                    pause_continue 0
                fi
                ;;
            *) echo -e "${C_RED}无效输入!${C_RESET}"; pause_continue 1 ;;
        esac
    done
}

tool_cron_menu() {
    require_root || return 1
    while true; do
        safe_clear
        echo -e "${C_CYAN}定时任务管理 (crontab)${C_RESET}"
        echo -e "${C_CYAN}----------------------------------${C_RESET}"
        crontab -l 2>/dev/null || echo "(当前无定时任务)"
        echo -e "${C_CYAN}----------------------------------${C_RESET}"
        echo -e "1. 添加定时任务     2. 按关键字删除任务     3. 编辑 crontab"
        echo -e "${C_CYAN}----------------------------------${C_RESET}"
        echo -e "${C_GRAY}0 / 直接回车: 返回上一级${C_RESET}"
        echo -e "${C_CYAN}----------------------------------${C_RESET}"
        local sub cmd expr kw
        read -e -r -p "请输入你的选择: " sub
        [ -z "$sub" ] || [ "$sub" = "0" ] && return 0

        case "$sub" in
            1)
                read -e -r -p "请输入执行命令 (回车返回): " cmd
                [ -z "$cmd" ] && continue
                read -e -r -p "请输入 Cron 表达式 (如 '0 3 * * *'，回车返回): " expr
                [ -z "$expr" ] && continue
                (crontab -l 2>/dev/null; echo "${expr} ${cmd}") | crontab -
                pause_continue $?
                ;;
            2)
                read -e -r -p "请输入要删除任务的关键字 (回车返回): " kw
                [ -z "$kw" ] && continue
                crontab -l 2>/dev/null | grep -vF "$kw" | crontab -
                pause_continue $?
                ;;
            3)
                crontab -e
                pause_continue $?
                ;;
            *) echo -e "${C_RED}无效输入!${C_RESET}"; pause_continue 1 ;;
        esac
    done
}

tool_hosts_menu() {
    require_root || return 1
    while true; do
        safe_clear
        echo -e "${C_CYAN}本机 Hosts 解析管理 (/etc/hosts)${C_RESET}"
        echo -e "${C_CYAN}----------------------------------${C_RESET}"
        cat -n /etc/hosts 2>/dev/null
        echo -e "${C_CYAN}----------------------------------${C_RESET}"
        echo -e "1. 添加解析记录        2. 按关键字删除记录"
        echo -e "${C_CYAN}----------------------------------${C_RESET}"
        echo -e "${C_GRAY}0 / 直接回车: 返回上一级${C_RESET}"
        echo -e "${C_CYAN}----------------------------------${C_RESET}"
        local sub entry kw
        read -e -r -p "请输入你的选择: " sub
        [ -z "$sub" ] || [ "$sub" = "0" ] && return 0

        case "$sub" in
            1)
                read -e -r -p "请输入解析记录 (格式: IP 域名，回车返回): " entry
                [ -z "$entry" ] && continue
                echo "$entry" >> /etc/hosts
                pause_continue 0
                ;;
            2)
                read -e -r -p "请输入要删除的关键字 (回车返回): " kw
                [ -z "$kw" ] && continue
                sed -i "/${kw}/d" /etc/hosts
                pause_continue $?
                ;;
            *) echo -e "${C_RED}无效输入!${C_RESET}"; pause_continue 1 ;;
        esac
    done
}

tool_fail2ban_menu() {
    require_root || return 1
    while true; do
        safe_clear
        local f2b_state="${C_GRAY}未安装${C_RESET}"
        command -v fail2ban-client >/dev/null 2>&1 && f2b_state="${C_GREEN}已安装${C_RESET}"
        echo -e "${C_CYAN}SSH 防暴力破解 (Fail2ban)${C_RESET} [$f2b_state]"
        echo -e "${C_CYAN}----------------------------------${C_RESET}"
        fail2ban-client status sshd 2>/dev/null || true
        echo -e "${C_CYAN}----------------------------------${C_RESET}"
        echo -e "1. 安装并启用 Fail2ban (默认5次失败封禁1小时)"
        echo -e "2. 解封指定 IP"
        echo -e "3. 卸载 Fail2ban"
        echo -e "${C_CYAN}----------------------------------${C_RESET}"
        echo -e "${C_GRAY}0 / 直接回车: 返回上一级${C_RESET}"
        echo -e "${C_CYAN}----------------------------------${C_RESET}"
        local sub ip
        read -e -r -p "请输入你的选择: " sub
        [ -z "$sub" ] || [ "$sub" = "0" ] && return 0

        case "$sub" in
            1)
                pkg_install fail2ban
                mkdir -p /etc/fail2ban
                cat > /etc/fail2ban/jail.local <<'EOF'
[DEFAULT]
bantime = 3600
findtime = 600
maxretry = 5

[sshd]
enabled = true
EOF
                svc_ctl enable fail2ban
                svc_ctl restart fail2ban
                pause_continue $?
                ;;
            2)
                read -e -r -p "请输入要解封的 IP (回车返回): " ip
                [ -z "$ip" ] && continue
                fail2ban-client set sshd unbanip "$ip"
                pause_continue $?
                ;;
            3)
                svc_ctl stop fail2ban 2>/dev/null || true
                pkg_remove fail2ban
                rm -rf /etc/fail2ban
                pause_continue $?
                ;;
            *) echo -e "${C_RED}无效输入!${C_RESET}"; pause_continue 1 ;;
        esac
    done
}

tool_random_generator() {
    safe_clear
    echo -e "${C_CYAN}随机信息生成器${C_RESET}"
    echo -e "${C_CYAN}----------------------------------${C_RESET}"
    echo -e "${C_YELLOW}随机用户名:${C_RESET}"
    for _ in 1 2 3; do
        echo "  user_$(LC_ALL=C tr -dc 'a-z0-9' </dev/urandom | head -c 6)"
    done
    echo -e "\n${C_YELLOW}随机 UUID:${C_RESET}"
    for _ in 1 2 3; do
        if [ -r /proc/sys/kernel/random/uuid ]; then
            echo "  $(cat /proc/sys/kernel/random/uuid)"
        else
            uuidgen 2>/dev/null | tr '[:upper:]' '[:lower:]' | sed 's/^/  /'
        fi
    done
    echo -e "\n${C_YELLOW}16位强密码:${C_RESET}"
    for _ in 1 2 3; do
        echo "  $(LC_ALL=C tr -dc 'A-Za-z0-9_@#' </dev/urandom | head -c 16)"
    done
    echo -e "\n${C_YELLOW}32位强密码:${C_RESET}"
    for _ in 1 2 3; do
        echo "  $(LC_ALL=C tr -dc 'A-Za-z0-9_@#' </dev/urandom | head -c 32)"
    done
    echo -e "${C_CYAN}----------------------------------${C_RESET}"
}

sys_tools_menu() {
    while true; do
        safe_clear
        echo -e "${C_CYAN}系统工具${C_RESET}"
        echo -e "${C_CYAN}--------------------------------------------------------------${C_RESET}"
        echo -e "${C_CYAN}1.  ${C_RESET}设置脚本快捷命令         ${C_CYAN}2.  ${C_RESET}修改登录密码"
        echo -e "${C_CYAN}3.  ${C_RESET}修改 SSH 连接端口        ${C_CYAN}4.  ${C_RESET}SSH 登录与密钥管理"
        echo -e "${C_CYAN}5.  ${C_RESET}优化 DNS 地址            ${C_CYAN}6.  ${C_RESET}切换 IPv4/IPv6 优先级"
        echo -e "${C_CYAN}7.  ${C_RESET}查看端口占用状态         ${C_CYAN}8.  ${C_RESET}修改虚拟内存 (Swap)"
        echo -e "${C_CYAN}9.  ${C_RESET}系统时区调整             ${C_CYAN}10. ${C_RESET}防火墙管理 (iptables)"
        echo -e "${C_CYAN}11. ${C_RESET}修改主机名               ${C_CYAN}12. ${C_RESET}定时任务管理 (crontab)"
        echo -e "${C_CYAN}13. ${C_RESET}本机 Hosts 解析管理      ${C_CYAN}14. ${C_RESET}SSH 防御 (Fail2ban)"
        echo -e "${C_CYAN}15. ${C_RESET}随机密码/UUID 生成器     ${C_CYAN}16. ${C_RESET}查看命令行历史记录"
        echo -e "${C_CYAN}17. ${C_RESET}重启服务器               ${C_CYAN}18. ${C_RESET}卸载本脚本"
        echo -e "${C_CYAN}--------------------------------------------------------------${C_RESET}"
        echo -e "${C_GRAY}0 / 直接回车: 返回主菜单${C_RESET}"
        echo -e "${C_CYAN}--------------------------------------------------------------${C_RESET}"
        local choice
        read -e -r -p "请输入你的选择: " choice
        [ -z "$choice" ] || [ "$choice" = "0" ] && return 0

        case "$choice" in
            1) tool_shortcut_menu ;;
            2)
                require_root || continue
                safe_clear
                passwd
                pause_continue $?
                ;;
            3) tool_ssh_port_menu ;;
            4) tool_ssh_auth_menu ;;
            5) tool_dns_menu ;;
            6) tool_ipv46_menu ;;
            7)
                safe_clear
                ss -tulnape
                pause_continue $?
                ;;
            8) tool_swap_menu ;;
            9) tool_timezone_menu ;;
            10) tool_firewall_menu ;;
            11)
                require_root || continue
                safe_clear
                local cur_hn new_hn
                cur_hn=$(uname -n)
                echo -e "当前主机名: ${C_YELLOW}${cur_hn}${C_RESET}"
                read -e -r -p "请输入新的主机名 (直接回车返回): " new_hn
                [ -z "$new_hn" ] && continue
                if command -v hostnamectl >/dev/null 2>&1 && [ -d /run/systemd/system ]; then
                    hostnamectl set-hostname "$new_hn"
                else
                    echo "$new_hn" > /etc/hostname
                    hostname "$new_hn"
                fi
                echo -e "${C_GREEN}主机名已修改为: ${new_hn}${C_RESET}"
                pause_continue 0
                ;;
            12) tool_cron_menu ;;
            13) tool_hosts_menu ;;
            14) tool_fail2ban_menu ;;
            15) tool_random_generator; pause_continue 0 ;;
            16)
                safe_clear
                local hf
                for hf in "$HOME/.bash_history" "$HOME/.zsh_history" "$HOME/.ash_history"; do
                    if [ -f "$hf" ]; then
                        tail -n 100 "$hf" | cat -n
                        break
                    fi
                done
                pause_continue 0
                ;;
            17)
                require_root || continue
                if confirm_action "确定立即重启服务器吗？"; then
                    reboot
                fi
                ;;
            18)
                require_root || continue
                if confirm_action "确定卸载 vps-tools 脚本及快捷命令吗？"; then
                    rm -f "$INSTALL_BIN" /usr/local/bin/vps-tools
                    crontab -l 2>/dev/null | grep -v "vps-tools" | crontab - 2>/dev/null || true
                    echo -e "${C_GREEN}卸载完成，感谢使用！${C_RESET}"
                    exit 0
                fi
                ;;
            *)
                echo -e "${C_RED}无效输入!${C_RESET}"
                pause_continue 1
                ;;
        esac
    done
}

# ==============================================================================
# 9. 脚本更新
# ==============================================================================

script_update_menu() {
    while true; do
        safe_clear
        local remote_url="${RAW_BASE}/vps.sh"
        local remote_ver
        remote_ver=$(curl -fsSL --max-time 8 -r 0-512 "$remote_url" 2>/dev/null | grep -m1 -o 'VERSION="[0-9.]*"' | cut -d'"' -f2)

        echo -e "${C_CYAN}脚本更新${C_RESET}"
        echo -e "${C_CYAN}----------------------------------${C_RESET}"
        echo -e "当前版本: ${C_YELLOW}v${VERSION}${C_RESET}"
        if [ -z "$remote_ver" ]; then
            echo -e "最新版本: ${C_RED}获取失败 (请检查网络连接)${C_RESET}"
        elif [ "$remote_ver" = "$VERSION" ]; then
            echo -e "最新版本: ${C_GREEN}v${remote_ver} (已是最新)${C_RESET}"
        else
            echo -e "最新版本: ${C_GREEN}v${remote_ver} (发现新版本!)${C_RESET}"
        fi

        if crontab -l 2>/dev/null | grep -q "vps-tools-autoupdate"; then
            echo -e "自动更新: ${C_GREEN}已开启 (每天凌晨 3:00)${C_RESET}"
        else
            echo -e "自动更新: ${C_GRAY}未开启${C_RESET}"
        fi
        echo -e "${C_CYAN}----------------------------------${C_RESET}"
        echo -e "1. 立即更新到最新版本"
        echo -e "2. 开启每天自动更新"
        echo -e "3. 关闭自动更新"
        echo -e "${C_CYAN}----------------------------------${C_RESET}"
        echo -e "${C_GRAY}0 / 直接回车: 返回主菜单${C_RESET}"
        echo -e "${C_CYAN}----------------------------------${C_RESET}"
        local choice
        read -e -r -p "请输入你的选择: " choice
        [ -z "$choice" ] || [ "$choice" = "0" ] && return 0

        case "$choice" in
            1)
                require_root || continue
                local tmp_script
                tmp_script=$(mktemp)
                if curl -fsSL --max-time 30 "$remote_url" -o "$tmp_script" && \
                   [ -s "$tmp_script" ] && \
                   head -n1 "$tmp_script" | grep -q '^#!/bin/bash' && \
                   bash -n "$tmp_script"; then
                    chmod +x "$tmp_script"
                    mv -f "$tmp_script" "$INSTALL_BIN"
                    echo -e "${C_GREEN}更新成功！正在重新启动新版本...${C_RESET}"
                    sleep 1
                    exec "$INSTALL_BIN"
                else
                    rm -f "$tmp_script"
                    echo -e "${C_RED}更新失败：下载出错或脚本校验未通过${C_RESET}"
                    pause_continue 1
                fi
                ;;
            2)
                require_root || continue
                local cron_cmd="0 3 * * * curl -fsSL ${remote_url} -o ${INSTALL_BIN}.tmp && bash -n ${INSTALL_BIN}.tmp && chmod +x ${INSTALL_BIN}.tmp && mv -f ${INSTALL_BIN}.tmp ${INSTALL_BIN} # vps-tools-autoupdate"
                (crontab -l 2>/dev/null | grep -v "vps-tools-autoupdate"; echo "$cron_cmd") | crontab -
                echo -e "${C_GREEN}已开启每天凌晨 3:00 自动更新${C_RESET}"
                pause_continue 0
                ;;
            3)
                require_root || continue
                (crontab -l 2>/dev/null | grep -v "vps-tools-autoupdate") | crontab -
                echo -e "${C_GREEN}已关闭自动更新${C_RESET}"
                pause_continue 0
                ;;
            *)
                echo -e "${C_RED}无效输入!${C_RESET}"
                pause_continue 1
                ;;
        esac
    done
}

# ==============================================================================
# 主菜单与命令行入口
# ==============================================================================

self_install_shortcut() {
    [ "${VPS_NO_SELF_INSTALL:-0}" = "1" ] && return 0
    # 首次以 root 运行且尚未安装到 /usr/local/bin/vt 时，自动部署快捷命令
    if [ "${EUID:-$(id -u)}" -eq 0 ] && [ ! -f "$INSTALL_BIN" ]; then
        if [ -f "${BASH_SOURCE[0]}" ] && [ ! -p "${BASH_SOURCE[0]}" ]; then
            cp -f "${BASH_SOURCE[0]}" "$INSTALL_BIN" 2>/dev/null && chmod +x "$INSTALL_BIN" 2>/dev/null || true
        else
            local tmp_dl
            tmp_dl=$(mktemp 2>/dev/null) || return 0
            if curl -sL --fail --max-time 15 "${RAW_BASE}/vps.sh" -o "$tmp_dl" 2>/dev/null && \
               [ -s "$tmp_dl" ] && \
               head -n1 "$tmp_dl" | grep -q '^#!/bin/bash' && \
               bash -n "$tmp_dl" 2>/dev/null; then
                chmod +x "$tmp_dl" && mv -f "$tmp_dl" "$INSTALL_BIN"
            else
                rm -f "$tmp_dl"
            fi
        fi
    fi
}

show_help() {
    cat <<EOF
vps-tools v${VERSION} - 轻量级 Linux VPS 工具箱

用法:
  ${SHORTCUT_NAME}              进入交互式主菜单
  ${SHORTCUT_NAME} info         查询系统信息
  ${SHORTCUT_NAME} update       系统更新
  ${SHORTCUT_NAME} clean        系统清理
  ${SHORTCUT_NAME} tools        基础工具管理
  ${SHORTCUT_NAME} bbr          BBR 管理
  ${SHORTCUT_NAME} docker       Docker 管理
  ${SHORTCUT_NAME} test         测试脚本合集
  ${SHORTCUT_NAME} sys          系统工具
  ${SHORTCUT_NAME} upgrade      脚本更新
EOF
}

main_menu() {
    self_install_shortcut
    while true; do
        safe_clear
        echo -e "${C_CYAN}"
        echo "╦  ╦╔═╗╔═╗   ╔╦╗╔═╗╔═╗╦  ╔═╗"
        echo "╚╗╔╝╠═╝╚═╗─── ║ ║ ║║ ║║  ╚═╗"
        echo " ╚╝ ╩  ╚═╝    ╩ ╚═╝╚═╝╩═╝╚═╝"
        echo -e "${C_RESET}轻量级 VPS 运维工具箱 ${C_YELLOW}v${VERSION}${C_RESET}"
        echo -e "${C_GRAY}提示: 快捷命令 ${C_YELLOW}${SHORTCUT_NAME}${C_GRAY} | 子菜单直接回车即可返回上一级${C_RESET}"
        echo -e "${C_CYAN}----------------------------------${C_RESET}"
        echo -e "${C_CYAN}1. ${C_RESET}系统信息查询"
        echo -e "${C_CYAN}2. ${C_RESET}系统更新"
        echo -e "${C_CYAN}3. ${C_RESET}系统清理"
        echo -e "${C_CYAN}4. ${C_RESET}基础工具"
        echo -e "${C_CYAN}5. ${C_RESET}BBR管理"
        echo -e "${C_CYAN}6. ${C_RESET}Docker管理"
        echo -e "${C_CYAN}7. ${C_RESET}测试脚本合集"
        echo -e "${C_CYAN}8. ${C_RESET}系统工具"
        echo -e "${C_CYAN}9. ${C_RESET}脚本更新"
        echo -e "${C_CYAN}----------------------------------${C_RESET}"
        echo -e "${C_GRAY}0. 退出脚本${C_RESET}"
        echo -e "${C_CYAN}----------------------------------${C_RESET}"
        local choice
        read -e -r -p "请输入你的选择: " choice

        case "$choice" in
            "") continue ;;
            1) sys_info; pause_continue $? ;;
            2) sys_update; pause_continue $? ;;
            3) sys_clean; pause_continue $? ;;
            4) basic_tools ;;
            5) bbr_menu ;;
            6) docker_menu ;;
            7) test_menu ;;
            8) sys_tools_menu ;;
            9) script_update_menu ;;
            0) safe_clear; exit 0 ;;
            *) echo -e "${C_RED}无效的输入!${C_RESET}"; pause_continue 1 ;;
        esac
    done
}

# 支持 source 导入（方便单元测试）而不自动执行主循环
if [[ "${BASH_SOURCE[0]}" == "${0}" ]] || [[ "${0##*/}" == "bash" ]] || [[ "${0##*/}" == "-bash" ]]; then
    case "${1:-}" in
        "")          main_menu ;;
        info)        sys_info ;;
        update)      sys_update ;;
        clean)       sys_clean ;;
        tools)       basic_tools ;;
        bbr)         bbr_menu ;;
        docker)      docker_menu ;;
        test)        test_menu ;;
        sys)         sys_tools_menu ;;
        upgrade)     script_update_menu ;;
        -h|--help|help) show_help ;;
        *)           echo "未知参数: $1"; show_help; exit 1 ;;
    esac
fi
