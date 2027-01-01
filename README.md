# windows-hotspot-dns-fix

解决 Windows 10/11 连接手机热点（如小米/Android/iPhone 热点）后**“已连接但无法上网 / 网页打不开”**的网卡残留 DNS 排查与一键修复工具。

## 问题现象与原因

如果你之前在电脑上配置过**旁路由**或**手动指定过固定 DNS**（例如 `192.168.31.2`），切换到手机热点时可能会遇到以下情况：

- Wi-Fi 显示“已连接”，甚至能 `ping` 通纯 IP（如 `223.5.5.5`）；
- 但所有网页都打不开，`ping baidu.com` 提示解析失败或超时。

**根本原因**：即使在 Windows 网络设置里改回了“自动获得 DNS 服务器地址”，系统注册表路径：

```text
HKLM\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\Interfaces\<InterfaceGuid>
```

及其配置文件子键中的 `NameServer` 或 `ProfileNameServer` 字段，仍可能残留之前的 DNS 地址，从而覆盖热点 DHCP 下发的正常 DNS。

## 功能特性

- **交互式网卡选择**：自动识别 WLAN / 以太网等硬件网卡，支持输入 `0` 切换显示全部网卡（含 VPN / 虚拟网卡 / 蓝牙）。
- **连通性预检**：对比 `ping 223.5.5.5` 与 `ping baidu.com`，快速区分是断网还是 DNS 解析残留问题。
- **安全可回滚**：清理前自动用 `reg export` 将对应网卡的注册表导出备份至桌面（`dns-backup-<网卡名>-<时间戳>.reg`），备份失败则中止清理。
- **深度清理**：重置常规 DNS（`Set-DnsClientServerAddress -ResetServerAddresses`）的同时，递归删除注册表父键及子键中匹配的 `NameServer` / `ProfileNameServer` 残留项。
- **自动重启网卡与清缓存**：自动重启所选网卡、等待重连并执行 `ipconfig /flushdns` 刷新缓存后二次验证。
- **多网卡与静态 IP 提示**：多网卡同时在线时提示跃点数（Metric）优先级；若网卡为静态 IP，仅重置 DNS，不改动 IP 和默认网关。

## 使用方法

1. 下载本仓库文件（或打包下载 ZIP 后**完整解压**，切勿在压缩包预览窗口中直接双击运行）。
2. 双击运行 `一键修复DNS.bat`，在弹出的 UAC 窗口中点击「是」授予管理员权限。
3. 按菜单提示选择要排查的网卡（直接回车默认选 `[1]`），输入要排查的残留 DNS（直接回车默认 `192.168.31.2`）。
4. 核对扫描结果后，输入 `Y` 并回车执行备份、清理、重启网卡与验证（输入其他内容则退出，不做任何修改）。

### 命令行用法（进阶）

```powershell
# 跳过选单直接排查指定网卡
powershell -NoProfile -ExecutionPolicy Bypass -File .\fix-hotspot-dns.ps1 -AdapterName "WLAN"

# 同时指定要排查的残留 DNS
powershell -NoProfile -ExecutionPolicy Bypass -File .\fix-hotspot-dns.ps1 -AdapterName "WLAN" -BadDns "192.168.31.2"
```

## 文件说明

| 文件 | 说明 |
| --- | --- |
| `一键修复DNS.bat` | 双击启动器（检查解压完整性并调用 PowerShell 脚本） |
| `fix-hotspot-dns.ps1` | 核心交互选单、注册表扫描、备份、清理、重启网卡与验证脚本 |
| `使用说明.txt` | 离线使用说明与常见问题 |

## 常见问题

- **清理后仍然显示旧 DNS？**  
  重启一次电脑，让 Windows 重新读取 DHCP 下发的 DNS。
- **如何还原修改？**  
  双击桌面生成的 `dns-backup-*.reg` 备份文件并确认导入即可还原。
- **注册表无残留但热点仍上不了网？**  
  1. 检查是否同时插着网线（有线网卡默认跃点数更低，优先级高于 WLAN）；
  2. 检查电脑或手机是否开启了代理 / VPN（如 Clash Verge、Radmin VPN 等）；
  3. 尝试开关手机飞行模式，或将热点频段改为 `2.4 GHz`、安全性设为 `WPA2-Personal`。
