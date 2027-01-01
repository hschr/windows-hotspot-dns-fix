# Windows 网卡 DNS 残留排查与修复脚本（支持手动选择 WLAN / 以太网 / 其他网卡）
# 适用：Windows 10/11 切换网络后，DNS 仍被残留的旁路由地址（默认 192.168.31.2）覆盖

param(
    [string]$AdapterName = "",
    [string]$BadDns = ""
)

# 1. 自动请求管理员权限（否则 Set-DnsClientServerAddress 会报 PermissionDenied）
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
    [Security.Principal.WindowsBuiltInRole]::Administrator
)
if (-not $isAdmin) {
    $psExe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    if (-not (Test-Path -LiteralPath $psExe)) { $psExe = 'powershell.exe' }

    $argList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$PSCommandPath`"")
    if (-not [string]::IsNullOrWhiteSpace($AdapterName)) { $argList += @('-AdapterName', "`"$AdapterName`"") }
    if (-not [string]::IsNullOrWhiteSpace($BadDns)) { $argList += @('-BadDns', "`"$BadDns`"") }

    try {
        Start-Process -FilePath $psExe -Verb RunAs -ArgumentList $argList | Out-Null
    } catch {
        Write-Host "已取消管理员授权，脚本未执行。" -ForegroundColor Yellow
        Read-Host "按回车键退出"
        exit 1
    }
    exit 0
}

function Pause-Exit {
    param([int]$Code = 0)
    Write-Host ""
    Read-Host "按回车键退出"
    exit $Code
}

function Test-DnsTokenMatch {
    param(
        [string]$RawValue,
        [string]$TargetDns
    )
    if ([string]::IsNullOrWhiteSpace($RawValue)) { return $false }
    $tokens = @($RawValue -split '[,;\s]+' | Where-Object { $_ })
    return ($tokens -contains $TargetDns)
}

function Get-AdapterTypeInfo {
    param($Adapter)
    $pmt = [string]$Adapter.PhysicalMediaType
    $name = [string]$Adapter.Name
    $desc = [string]$Adapter.InterfaceDescription
    $isHw = ($Adapter.HardwareInterface -eq $true)

    if ($pmt -eq 'Native 802.11' -or $name -match '^(WLAN|Wi-Fi)') {
        return @{ Label = '无线'; Priority = 0; IsPrimary = $true }
    }
    if ($pmt -match 'Bluetooth' -or $desc -match 'Bluetooth') {
        return @{ Label = '蓝牙'; Priority = 4; IsPrimary = $false }
    }
    if ($desc -match 'TAP-Windows|Radmin|Wintun|TUN|VPN|Hyper-V|VMware|VirtualBox|Loopback') {
        return @{ Label = '虚拟/VPN'; Priority = 3; IsPrimary = $false }
    }
    if (($isHw -and $pmt -eq '802.3') -or ($isHw -and $name -match '以太网|Ethernet')) {
        return @{ Label = '有线'; Priority = 1; IsPrimary = $true }
    }
    if ($name -match '以太网|Ethernet' -and $isHw -ne $false) {
        return @{ Label = '有线'; Priority = 1; IsPrimary = $true }
    }
    if ($isHw) {
        return @{ Label = '硬件其他'; Priority = 2; IsPrimary = $true }
    }
    return @{ Label = '虚拟/其他'; Priority = 3; IsPrimary = $false }
}

function Get-StatusLabel {
    param([string]$Status)
    switch ($Status) {
        'Up'           { return '已连接' }
        'Disconnected' { return '未连接' }
        'Disabled'     { return '已禁用' }
        default        { return $Status }
    }
}

Write-Host "=====================================================" -ForegroundColor Cyan
Write-Host "  Windows 网卡 DNS 残留排查与修复工具（v2）" -ForegroundColor Cyan
Write-Host "  支持手动选择 WLAN、以太网或其他网卡" -ForegroundColor Cyan
Write-Host "=====================================================" -ForegroundColor Cyan

# 2. 选择要排查的网卡
$allAdapters = @(Get-NetAdapter -ErrorAction SilentlyContinue)
if ($allAdapters.Count -eq 0) {
    Write-Host "`n未检测到任何网络网卡，已退出。" -ForegroundColor Red
    Pause-Exit 1
}

$nic = $null
if (-not [string]::IsNullOrWhiteSpace($AdapterName)) {
    $nic = $allAdapters | Where-Object { $_.Name -eq $AdapterName } | Select-Object -First 1
    if (-not $nic) {
        Write-Host "`n未找到指定网卡 `"$AdapterName`"，转为手动选择菜单。" -ForegroundColor Yellow
    }
}

if (-not $nic) {
    $showAll = $false
    while (-not $nic) {
        $enriched = foreach ($a in $allAdapters) {
            $tInfo = Get-AdapterTypeInfo -Adapter $a
            $dnsList = (Get-DnsClientServerAddress -InterfaceIndex $a.InterfaceIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue).ServerAddresses
            $dnsText = if ($dnsList) { ($dnsList -join ', ') } else { '无/未分配' }
            $ipIf = Get-NetIPInterface -InterfaceIndex $a.InterfaceIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue
            $dhcpText = '—'
            $metricText = '—'
            if ($ipIf) {
                if ($ipIf.Dhcp -eq 'Enabled') { $dhcpText = '自动(DHCP)' }
                elseif ($ipIf.Dhcp -eq 'Disabled') { $dhcpText = '手动' }
                else { $dhcpText = [string]$ipIf.Dhcp }
                $metricText = [string]$ipIf.InterfaceMetric
            }
            $statusSort = if ($a.Status -eq 'Up') { 0 } elseif ($a.Status -eq 'Disconnected') { 1 } else { 2 }

            [PSCustomObject]@{
                Adapter    = $a
                Name       = $a.Name
                Desc       = $a.InterfaceDescription
                TypeLabel  = $tInfo.Label
                Priority   = $tInfo.Priority
                IsPrimary  = $tInfo.IsPrimary
                Status     = $a.Status
                StatusText = (Get-StatusLabel -Status ([string]$a.Status))
                StatusSort = $statusSort
                DnsText    = $dnsText
                DhcpText   = $dhcpText
                MetricText = $metricText
            }
        }

        $displayList = if ($showAll) {
            @($enriched | Sort-Object Priority, StatusSort, Name)
        } else {
            @($enriched | Where-Object { $_.IsPrimary } | Sort-Object Priority, StatusSort, Name)
        }

        if ($displayList.Count -eq 0) {
            $showAll = $true
            $displayList = @($enriched | Sort-Object Priority, StatusSort, Name)
        }

        Write-Host ""
        if ($showAll) {
            Write-Host "请选择要排查的网卡（当前显示：全部网卡）：" -ForegroundColor Yellow
        } else {
            Write-Host "请选择要排查的网卡（默认显示：WLAN / 以太网等硬件网卡）：" -ForegroundColor Yellow
        }
        Write-Host "-----------------------------------------------------" -ForegroundColor DarkGray

        for ($i = 0; $i -lt $displayList.Count; $i++) {
            $item = $displayList[$i]
            $num = $i + 1
            $color = if ($item.Status -eq 'Up') { 'Green' } else { 'Gray' }
            Write-Host ("  [{0}] {1}  | {2} | {3} | IP: {4} | 跃点数: {5}" -f $num, $item.Name, $item.TypeLabel, $item.StatusText, $item.DhcpText, $item.MetricText) -ForegroundColor $color
            Write-Host ("      当前 IPv4 DNS: {0}  |  {1}" -f $item.DnsText, $item.Desc) -ForegroundColor DarkGray
        }

        Write-Host "-----------------------------------------------------" -ForegroundColor DarkGray
        if ($showAll) {
            Write-Host "  [0] 仅显示主要硬件网卡（WLAN / 以太网）" -ForegroundColor Cyan
        } else {
            Write-Host "  [0] 显示全部网卡（含 VPN / 虚拟网卡 / 蓝牙）" -ForegroundColor Cyan
        }
        Write-Host "  [Q] 退出" -ForegroundColor Cyan

        $defaultItem = $displayList[0]
        $choice = Read-Host "`n输入编号（直接回车默认 [1] $($defaultItem.Name)，也可直接输入网卡名）"
        if ([string]::IsNullOrWhiteSpace($choice)) {
            $nic = $defaultItem.Adapter
            break
        }

        $choice = $choice.Trim()
        if ($choice -in @('Q', 'q')) {
            Write-Host "已退出，未做任何修改。" -ForegroundColor Yellow
            exit 0
        }
        if ($choice -eq '0') {
            $showAll = -not $showAll
            continue
        }

        $parsedNum = 0
        if ([int]::TryParse($choice, [ref]$parsedNum)) {
            if ($parsedNum -ge 1 -and $parsedNum -le $displayList.Count) {
                $nic = $displayList[$parsedNum - 1].Adapter
                break
            } else {
                Write-Host "编号超出范围，请输入 1 到 $($displayList.Count) 之间的数字。" -ForegroundColor Yellow
                continue
            }
        }

        $byName = $allAdapters | Where-Object { $_.Name -eq $choice } | Select-Object -First 1
        if ($byName) {
            $nic = $byName
            break
        }

        Write-Host "未识别的输入 `"$choice`"，请重新选择。" -ForegroundColor Yellow
    }
}

$AdapterName = $nic.Name
$originalStatus = [string]$nic.Status
$selectedTypeInfo = Get-AdapterTypeInfo -Adapter $nic

# 3. 确认残留 DNS 地址
if ([string]::IsNullOrWhiteSpace($BadDns)) {
    $inputDns = Read-Host "`n请输入要排查的残留 DNS（直接回车默认 192.168.31.2）"
    if ([string]::IsNullOrWhiteSpace($inputDns)) {
        $BadDns = "192.168.31.2"
    } else {
        $BadDns = $inputDns.Trim()
    }
}

$parsedIp = $null
if ($BadDns -notmatch '^\d{1,3}(\.\d{1,3}){3}$' -or
    -not [System.Net.IPAddress]::TryParse($BadDns, [ref]$parsedIp) -or
    $parsedIp.AddressFamily -ne [System.Net.Sockets.AddressFamily]::InterNetwork) {
    Write-Host "输入的 IPv4 地址格式不正确：$BadDns" -ForegroundColor Red
    Pause-Exit 1
}

$guid = [string]$nic.InterfaceGuid
if ([string]::IsNullOrWhiteSpace($guid)) {
    Write-Host "无法获取网卡 `"$AdapterName`" 的 InterfaceGuid，已退出。" -ForegroundColor Red
    Pause-Exit 1
}
$regKey = "HKLM\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\Interfaces\$guid"
$basePath = "HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\Interfaces\$guid"

Write-Host "`n已选择网卡：$AdapterName（$($selectedTypeInfo.Label) | $(Get-StatusLabel -Status $originalStatus)）" -ForegroundColor Cyan

# 检查是否存在多网卡同时在线的情况
$upAdapters = @($allAdapters | Where-Object { $_.Status -eq 'Up' })
if ($upAdapters.Count -gt 1) {
    $upMetrics = foreach ($u in $upAdapters) {
        $uIpIf = Get-NetIPInterface -InterfaceIndex $u.InterfaceIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue
        if ($uIpIf) { "$($u.Name)(跃点数=$($uIpIf.InterfaceMetric))" } else { "$($u.Name)" }
    }
    Write-Host ("提示：当前有多个网卡同时在线：{0}" -f ($upMetrics -join ', ')) -ForegroundColor DarkYellow
    Write-Host "      Windows 通常优先走跃点数更小的网卡（默认有线低于无线）；使用手机热点时建议拔网线或临时禁用有线网卡。" -ForegroundColor DarkYellow
}

Write-Host "`n[1/5] 检查当前网络与 DNS 连通性（网卡: $AdapterName）" -ForegroundColor Yellow
$ipCfg = Get-NetIPConfiguration -InterfaceIndex $nic.InterfaceIndex -ErrorAction SilentlyContinue
$curDnsObj = Get-DnsClientServerAddress -InterfaceIndex $nic.InterfaceIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue
$curIpIf = Get-NetIPInterface -InterfaceIndex $nic.InterfaceIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue
Write-Host ("IPv4 地址    : {0}" -f (($ipCfg.IPv4Address.IPAddress) -join ", "))
Write-Host ("默认网关     : {0}" -f (($ipCfg.IPv4DefaultGateway.NextHop) -join ", "))
Write-Host ("当前 IPv4 DNS: {0}" -f (($curDnsObj.ServerAddresses) -join ", "))
if ($curIpIf -and $curIpIf.Dhcp -eq 'Disabled') {
    Write-Host "提示：检测到该网卡 IPv4 当前为手动静态配置；本脚本仅清理 DNS，不会改动 IP 地址和默认网关。" -ForegroundColor DarkYellow
}

if ($originalStatus -eq 'Up') {
    Write-Host "`n正在测试 ping 223.5.5.5 ..."
    & ping.exe -n 2 223.5.5.5
    Write-Host "`n正在测试 ping baidu.com ..."
    & ping.exe -n 2 baidu.com
} else {
    Write-Host "`n该网卡当前状态为 $(Get-StatusLabel -Status $originalStatus)，跳过在线 ping 测试，直接检查注册表残留。" -ForegroundColor DarkYellow
}

Write-Host "`n[2/5] 扫描注册表中的 NameServer / ProfileNameServer / DhcpNameServer" -ForegroundColor Yellow
$parentProps = Get-ItemProperty -LiteralPath $basePath -ErrorAction SilentlyContinue
$parentProps | Select-Object NameServer, ProfileNameServer, DhcpNameServer | Format-List

Write-Host "正在扫描 $regKey 下匹配 `"$BadDns`" 的所有项..."
& reg.exe query $regKey /s /f $BadDns

# 精确扫描父键与所有子键
$keys = @(Get-Item -LiteralPath $basePath) + @(Get-ChildItem -LiteralPath $basePath -Recurse -ErrorAction SilentlyContinue)
$nameServerMatches = @()
$profileMatches = @()
foreach ($k in $keys) {
    $nsVal = $k.GetValue("NameServer")
    if ($null -ne $nsVal -and (Test-DnsTokenMatch -RawValue ($nsVal -join ',') -TargetDns $BadDns)) {
        $nameServerMatches += $k
    }
    $pVal = $k.GetValue("ProfileNameServer")
    if ($null -ne $pVal -and (Test-DnsTokenMatch -RawValue ($pVal -join ',') -TargetDns $BadDns)) {
        $profileMatches += $k
    }
}

Write-Host ("`n检测结果：NameServer 匹配数={0}，ProfileNameServer 匹配数={1}" -f $nameServerMatches.Count, $profileMatches.Count) -ForegroundColor Cyan

if ($nameServerMatches.Count -eq 0 -and $profileMatches.Count -eq 0) {
    Write-Host "未在 $AdapterName 的 NameServer 或 ProfileNameServer 中检测到 $BadDns，未修改注册表。" -ForegroundColor Green
    Write-Host "如果仍无法上网，请检查："
    Write-Host "  1) 电脑/手机是否开启了代理或 VPN 软件（如 Clash Verge、Radmin VPN 等）"
    Write-Host "  2) 是否同时插着网线和连着热点（有线默认优先级高于 WLAN）"
    Write-Host "  3) 若是手机热点，可开关飞行模式、将热点频段改为 2.4 GHz、安全性选 WPA2-Personal"
    Write-Host "  4) 若上方 reg query 命中了其他字段名，可截图进一步排查"
    Pause-Exit 0
}

Write-Host "`n即将对网卡 [$AdapterName] 执行："
Write-Host "  1) 备份该网卡注册表到桌面；"
Write-Host "  2) 将该网卡 DNS 重置为自动获取；"
Write-Host "  3) 删除以上匹配的残留项；"
if ($originalStatus -eq 'Disabled') {
    Write-Host "  4)（当前已禁用，不会强行重启启用该网卡。）"
} else {
    Write-Host "  4) 重启 [$AdapterName] 网卡使设置生效。"
}
$confirm = Read-Host "输入 Y 并回车确认执行（其他键取消，不做任何修改）"
if ($confirm -notin @('Y', 'y')) {
    Write-Host "已取消，未做任何修改。" -ForegroundColor Yellow
    Pause-Exit 0
}

# 4. 备份注册表（备份失败则直接中止）
Write-Host "`n[3/5] 备份注册表到桌面并清理残留 DNS" -ForegroundColor Yellow
$timestamp = Get-Date -Format "yyyyMMdd-HHmmss"
$safeName = $AdapterName -replace '[\\/:*?"<>|\s]+', '_'
$desktopDir = [Environment]::GetFolderPath('Desktop')
$backupFile = Join-Path $desktopDir "dns-backup-$safeName-$timestamp.reg"
& reg.exe export $regKey $backupFile /y
if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $backupFile)) {
    Write-Host "注册表备份失败，为安全起见已中止清理。" -ForegroundColor Red
    Pause-Exit 1
}
Write-Host "已备份到：$backupFile" -ForegroundColor Green

# 清除常规静态 DNS（重置为 DHCP 自动获取）
try {
    Set-DnsClientServerAddress -InterfaceIndex $nic.InterfaceIndex -ResetServerAddresses -ErrorAction Stop
    Write-Host "已重置 $AdapterName 常规 DNS 为自动获取。" -ForegroundColor Green
} catch {
    Write-Host "重置常规 DNS 失败：$($_.Exception.Message)" -ForegroundColor Red
    Pause-Exit 1
}

$cleanupErrors = 0

# 若父键或子键中仍有匹配的 NameServer，也一并清理
foreach ($k in $nameServerMatches) {
    $curVal = $k.GetValue("NameServer")
    if ($null -ne $curVal -and (Test-DnsTokenMatch -RawValue ($curVal -join ',') -TargetDns $BadDns)) {
        try {
            Remove-ItemProperty -LiteralPath $k.PSPath -Name "NameServer" -Force -ErrorAction Stop
            Write-Host "已清理 NameServer: $($k.Name) (原值: $($curVal -join ','))" -ForegroundColor Green
        } catch {
            Write-Host "清理 NameServer 失败: $($k.Name) - $($_.Exception.Message)" -ForegroundColor Red
            $cleanupErrors++
        }
    }
}

# 递归删除父键及所有子键里匹配 BadDns 的 ProfileNameServer
foreach ($k in $profileMatches) {
    $curVal = $k.GetValue("ProfileNameServer")
    try {
        Remove-ItemProperty -LiteralPath $k.PSPath -Name "ProfileNameServer" -Force -ErrorAction Stop
        Write-Host "已清理 ProfileNameServer: $($k.Name) (原值: $($curVal -join ','))" -ForegroundColor Green
    } catch {
        Write-Host "清理 ProfileNameServer 失败: $($k.Name) - $($_.Exception.Message)" -ForegroundColor Red
        $cleanupErrors++
    }
}

if ($cleanupErrors -gt 0) {
    Write-Host "`n警告：有 $cleanupErrors 项清理失败，请查看上方红字报错。" -ForegroundColor Red
}

# 5. 重启所选网卡并等待重连
Write-Host "`n[4/5] 刷新网卡状态" -ForegroundColor Yellow
if ($originalStatus -eq 'Disabled') {
    Write-Host "网卡 [$AdapterName] 原本处于已禁用状态，跳过重启；以后启用后生效。" -ForegroundColor DarkYellow
} else {
    try {
        Restart-NetAdapter -Name $AdapterName -ErrorAction Stop
        Write-Host "已重启网卡 [$AdapterName]。" -ForegroundColor Green
    } catch {
        Write-Host "重启网卡失败：$($_.Exception.Message)，请手动禁用再启用该网卡。" -ForegroundColor Red
    }

    if ($originalStatus -eq 'Up') {
        Write-Host "正在等待 [$AdapterName] 重新连接..."
        $reconnected = $false
        for ($i = 1; $i -le 25; $i++) {
            Start-Sleep -Seconds 1
            $state = Get-NetAdapter -Name $AdapterName -ErrorAction SilentlyContinue
            $ipCfgAfter = Get-NetIPConfiguration -InterfaceIndex $nic.InterfaceIndex -ErrorAction SilentlyContinue
            if ($state -and $state.Status -eq 'Up' -and $ipCfgAfter.IPv4DefaultGateway) {
                Start-Sleep -Seconds 2
                $reconnected = $true
                break
            }
        }
        if (-not $reconnected) {
            Write-Host "尚未检测到自动重连成功，请确认网线已插稳或手动连回 Wi-Fi 后按回车继续验证。" -ForegroundColor Yellow
            Read-Host "连上后按回车"
        }
    } else {
        Write-Host "网卡 [$AdapterName] 原本未连接，跳过重连等待；以后插上网线或连上 Wi-Fi 后即生效。" -ForegroundColor DarkYellow
    }
}

# 6. 刷新 DNS 缓存并验证结果
Write-Host "`n[5/5] 刷新缓存并验证结果" -ForegroundColor Yellow
& ipconfig.exe /flushdns

Write-Host "`n再次扫描 $regKey 下是否仍有 `"$BadDns`":"
& reg.exe query $regKey /s /f $BadDns

Write-Host "`n当前 $AdapterName IPv4 DNS:"
$dnsAfter = Get-DnsClientServerAddress -InterfaceIndex $nic.InterfaceIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue
$dnsAfter | Format-Table InterfaceAlias, AddressFamily, ServerAddresses -AutoSize

if ($originalStatus -eq 'Up') {
    Write-Host "验证域名解析 ping baidu.com:"
    & ping.exe -n 2 baidu.com
}

if ($dnsAfter -and ($dnsAfter.ServerAddresses -contains $BadDns)) {
    Write-Host "`n提醒：当前仍读到 $BadDns，请重启一次电脑让系统重新读取 DHCP DNS。" -ForegroundColor Yellow
} else {
    Write-Host "`n处理完成！如果网页能正常打开，桌面的备份文件确认无误后可按需保留或删除。" -ForegroundColor Green
    Write-Host "备份文件位置：$backupFile"
}

if ($curIpIf -and $curIpIf.Dhcp -eq 'Disabled') {
    Write-Host "`n提醒：[$AdapterName] IPv4 原本是手动静态 IP；如要完全改回自动获取，请在 ncpa.cpl 网卡属性 → TCP/IPv4 中勾选「自动获得 IP 地址」。" -ForegroundColor DarkYellow
}

Pause-Exit 0
