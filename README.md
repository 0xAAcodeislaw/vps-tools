# vps-tools (vt)

轻量级 Linux VPS 运维工具箱。借鉴自 [kejilion/sh](https://github.com/kejilion/sh)，去除了广告、数据统计上报及过重的建站/面板/游戏服务等功能，保留最常用、最核心的 VPS 日常管理能力。

## 特点

- **极简轻量**：单文件 Shell 脚本，零广告、零埋点上报、无额外重型依赖。
- **快捷返回**：每一层子菜单均支持 **直接按回车** 返回上一级菜单（无需输入 `0`）。
- **多发行版兼容**：自动识别 `apt` (Debian/Ubuntu)、`dnf`/`yum` (RHEL/CentOS/Rocky/Alma)、`apk` (Alpine)、`pacman` (Arch)、`zypper` (openSUSE)。
- **支持 CLI 子命令**：除交互式菜单外，支持 `vt info`、`vt update`、`vt clean` 等直达命令。

## 快速开始

### 一键远程运行（推荐）

```bash
bash <(curl -sL https://raw.githubusercontent.com/0xAAcodeislaw/vps-tools/main/vps.sh)
```

首次以 `root` 运行会自动将快捷命令安装到 `/usr/local/bin/vt`，之后随时在终端输入 `vt` 即可启动菜单。

### 手动下载安装

```bash
curl -sL https://raw.githubusercontent.com/0xAAcodeislaw/vps-tools/main/vps.sh -o /usr/local/bin/vt && chmod +x /usr/local/bin/vt && vt
```

## 功能列表

1. **系统信息查询**：主机名、系统/内核版本、虚拟化类型、CPU 型号与实时占用、内存/Swap/磁盘、TCP/UDP 连接数、网卡累计流量、BBR 状态、公网 IPv4/IPv6、地理位置、DNS、时区与运行时长。
2. **系统更新**：一键更新全系统软件包。
3. **系统清理**：清理包管理器缓存、孤立依赖、systemd 日志及过期 `/tmp` 文件，并汇报释放空间。
4. **基础工具**：可视化展示常用工具（`curl`、`wget`、`sudo`、`socat`、`htop`、`iftop`、`tmux`、`btop`、`ncdu`、`fzf`、`vim`、`nano`、`git`、`jq`、`mtr`、`lsof` 等）安装状态，支持单个安装、一键装必备、全部安装与卸载。
5. **BBR 管理**：开启原版 BBR (`fq` / `fq_pie`)、关闭 BBR、Debian/Ubuntu x86_64 一键管理 XanMod BBRv3 内核、Linux 内核网络参数场景调优（高性能 / Web 高并发 / 均衡 / 还原）。
6. **Docker 管理**：自动区分国内/海外安装 Docker、全局状态查看、容器/镜像/网络/卷子菜单管理、清理无用资源、配置国内镜像加速源、编辑 `daemon.json`、开启/关闭 IPv6、彻底卸载。
7. **测试脚本合集**：集成 IP 质量体检 (`IP.Check.Place`)、流媒体与 ChatGPT 解锁检测、NetQuality、NextTrace 回程路由、backtrace、Speedtest、YABS、GB5、Bench.sh、融合怪 ECS、NodeQuality 等常用测试。
8. **系统工具**：自定义启动快捷键、修改密码、修改 SSH 端口、SSH 密钥/密码登录管理（支持 GitHub/URL 导入公钥）、DNS 优化、IPv4/IPv6 优先级切换、端口占用查看、Swap 管理、时区调整、iptables 防火墙管理、主机名、crontab 定时任务、Hosts 解析、Fail2ban SSH 防护、随机密码/UUID 生成器、命令历史、重启与卸载。
9. **脚本更新**：检测 GitHub 最新版本并校验语法后热更新，支持开启/关闭每日自动更新。

## 命令行直达

```bash
vt              # 打开交互式主菜单
vt info         # 直接输出系统信息
vt update       # 执行系统更新
vt clean        # 执行系统清理
vt tools        # 进入基础工具管理
vt bbr          # 进入 BBR 管理
vt docker       # 进入 Docker 管理
vt test         # 进入测试脚本合集
vt sys          # 进入系统工具
vt upgrade      # 进入脚本更新
vt --help       # 查看帮助
```
