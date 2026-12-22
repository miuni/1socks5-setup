# SOCKS5 一键部署

在任意 Linux VPS 上一键部署 SOCKS5 代理节点，自动检测系统，随机端口/密码，开箱即用。

## 🚀 一键安装

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/miuni/1socks5-setup/main/install.sh)
```

安装过程中可自定义端口、用户名、密码，并可给节点填写备注（如「香港节点/电视用」），直接回车则随机生成/跳过。

## 📋 功能

- ✅ 自动检测系统（Ubuntu/Debian/CentOS/Rocky/Alpine/Arch 等）
- ✅ 自动检测架构（amd64/arm64/armv7）
- ✅ 用户名 + 密码认证
- ✅ 随机端口 & 密码（可自定义）
- ✅ 开机自启（systemd）
- ✅ 自动放行防火墙（ufw/firewalld/iptables）
- ✅ 多节点管理，每个节点可加备注，方便记忆是给谁/给什么设备用的
- ✅ 快捷方式 `1socks` 一键唤起交互管理菜单（与仓库名 `1socks5-setup` 对应，不与常见命令冲突）
- ✅ 一键卸载
- ✅ 安装完成输出 `socks5://` 连接链接

## 🔧 管理命令

### 快捷唤起：`1socks`

安装完成后输入 `1socks` 即可快速唤起管理菜单（与仓库名 `1socks5-setup` 对应，好记且不与常见命令冲突）。直接运行 `socks5`（不带参数）也会打开同一个菜单；带参数时两者等价，如 `1socks list` 与 `socks5 list` 相同。

唤醒后的管理菜单按「安装完成后可使用 socks5 命令管理」的命令列表显示，每项同时标出对应的 `socks5` 命令：

```
╔═══════════════════════════════════════╗
║       SOCKS5 管理菜单                 ║
╚═══════════════════════════════════════╝

  安装完成后可使用 socks5 命令管理
  快捷唤起: 1socks

   1) 查看连接信息          socks5 info
   2) 查看服务状态          socks5 status
   3) 启动服务              socks5 start
   4) 停止服务              socks5 stop
   5) 重启服务              socks5 restart
   6) 添加节点 (可加备注)   socks5 add
   7) 删除节点              socks5 del
   8) 查看节点列表          socks5 list
   9) 设置/修改节点备注     socks5 note
  10) 一键卸载              socks5 uninstall
   0) 退出
```

### socks5 命令

安装完成后可使用 `socks5` 命令管理：

```bash
socks5 info        # 查看连接信息（显示备注）
socks5 status      # 查看服务状态
socks5 start       # 启动服务
socks5 stop        # 停止服务
socks5 restart     # 重启服务
socks5 add         # 添加节点（创建后可填写备注）
socks5 del         # 删除节点（可按编号或用户名）
socks5 list        # 查看节点列表（显示备注）
socks5 note        # 设置/修改/清空节点备注
socks5 menu        # 打开交互菜单（或直接运行 1socks）
socks5 uninstall   # 一键卸载（同时删除 1socks 快捷方式）
```

### 节点备注

- 首次安装和 `socks5 add` 创建每个节点时都会询问备注，可选填，如「香港节点/电视用」「给手机用」，回车跳过。
- 备注会显示在菜单的节点列表、`socks5 list` 和 `socks5 info` 中，节点多了也认得出每个是干什么的。
- 已创建的节点（含旧版本创建的）可随时用菜单第 9 项或 `socks5 note` 补备注、改备注；输入 `-` 清空备注，回车保持不变。
- 备注保存在 `/etc/socks5/notes.txt`，不改动原有节点数据格式，旧节点升级后照常可用。

### 从旧版本升级

已安装旧版本时，重新运行一键安装命令，脚本检测到已有安装后选择 `1) 仅更新管理命令和 1socks 快捷方式`，即可拿到快捷方式、交互菜单和备注功能，现有节点、端口和备注全部保留，无需重新安装。

## 📦 技术栈

- 底层代理: [gost v3](https://github.com/go-gost/gost) — 轻量单二进制文件
- 服务管理: systemd
- 配置格式: YAML

## 🖥️ 支持系统

| 系统 | 版本 | 状态 |
|------|------|------|
| Ubuntu | 18.04+ | ✅ |
| Debian | 10+ | ✅ |
| CentOS | 7+ | ✅ |
| Rocky Linux | 8+ | ✅ |
| AlmaLinux | 8+ | ✅ |
| Fedora | 36+ | ✅ |
| Alpine | 3.15+ | ✅ |
| Arch Linux | latest | ✅ |

支持架构: `amd64` `arm64` `armv7`

## 📖 使用示例

### 安装

```
$ bash <(curl -fsSL https://raw.githubusercontent.com/miuni/1socks5-setup/main/install.sh)

╔═══════════════════════════════════════╗
║     SOCKS5 一键部署脚本 v1.1.0        ║
╚═══════════════════════════════════════╝

[i] 检测到系统: ubuntu 22.04 (包管理器: apt)
[i] 检测到架构: amd64
[✓] 依赖安装完成
[?] 端口 (回车随机 34521):
[?] 用户名 (回车随机 user_a3Kx):
[?] 密码 (回车随机):
[?] 备注 (可选, 回车跳过, 如: 香港节点/电视用): 香港节点
[i] 开始安装...
[✓] gost 下载完成
[✓] ufw 已放行端口 34521
[✓] 服务已启动并设置开机自启
[✓] 快捷方式已创建: 1socks (输入 1socks 打开管理菜单)

═══════════════════════════════════════════
  ✓ 安装完成!
═══════════════════════════════════════════

  服务器:  1.2.3.4
  端口:    34521
  用户名:  user_a3Kx
  密码:    xK9mP2vL8nQw5rT1
  备注:    香港节点

  连接链接:
  socks5://user_a3Kx:xK9mP2vL8nQw5rT1@1.2.3.4:34521

═══════════════════════════════════════════
  快捷唤起管理菜单: 1socks
  管理命令: socks5 help
═══════════════════════════════════════════
```

### 测试连接

```bash
curl -x socks5://user:pass@ip:port https://httpbin.org/ip
```

## ⚠️ 注意事项

- 需要 root 权限运行
- 确保 VPS 安全组/面板防火墙已放行对应端口
- 建议使用强密码

## 📄 License

MIT


