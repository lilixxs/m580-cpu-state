# 用法：powershell.exe -NoProfile -File .\read-cpu-state-windows.ps1
# 可选参数：-BaseUrl 'http://192.168.2.210' -Format text|json
# 支持 Windows PowerShell 5.1 和 PowerShell 7。每次运行只发起一次 GET 请求。
# 退出码：0=读取成功且状态码已识别，1=请求或环境错误，2=响应格式错误，3=CPU 状态码未知。
# 输出：-Format text（默认）输出固定人类可读文本块；-Format json 只输出一个 JSON 对象，字段顺序固定为
#       REQUEST_TIME, CPU_STATE, CPU_STATE_CODE, SCAN_TIME, UNITY_PROGRAM, CPU_EXEC_VERSION,
#       MODULE_EXEC_VERSION, IP_ADDRESS, GATEWAY, SUBNET_MASK, MAC_ADDRESS。
#       REQUEST_TIME 为本机当地时间的请求发起时刻，不是 PLC 时间。
# 请求、字段校验与退出码行为与旧版本一致。

[CmdletBinding()]
param(
    [string]$BaseUrl = 'http://192.168.2.210',
    [string]$Format = 'text'
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$invariant = [cultureinfo]::InvariantCulture

# 转义反斜杠和控制字符，防止文本注入额外输出行。
function ConvertTo-EscapedText {
    param([string]$Value)
    $text = $Value
    if ($text.Length -eq 0) { return '' }
    $builder = [System.Text.StringBuilder]::new()
    foreach ($character in $text.ToCharArray()) {
        $codePoint = [int]$character
        if ($character -eq '\') {
            $null = $builder.Append('\\')
        } elseif ($codePoint -lt 32 -or $codePoint -eq 127) {
            $null = $builder.Append('\u00' + $codePoint.ToString('X2', $invariant))
        } else {
            $null = $builder.Append($character)
        }
    }
    return $builder.ToString()
}

# 空字符串在文本输出中显示为两个双引号；其余沿用控制字符转义。
function Get-DisplayText {
    param([string]$Value)
    $escaped = ConvertTo-EscapedText $Value
    if ($escaped.Length -eq 0) { return '""' }
    return $escaped
}

# 标签按显示宽度补齐到固定列：ASCII 计 1 列，其他字符计 2 列，等宽终端下对齐。
# 最长标签为「Unity程序」(9 列)，补足到 11 列后数值固定从第 12 列开始。
function Format-Label {
    param([string]$Label)
    $width = 0
    foreach ($character in $Label.ToCharArray()) {
        if ([int]$character -lt 128) { $width++ } else { $width += 2 }
    }
    $padding = 11 - $width
    if ($padding -lt 1) { $padding = 1 }
    return $Label + (' ' * $padding)
}

# 只接受 JSON 解析器返回的整数类型，拒绝布尔值、小数和字符串。
function Test-IntegerValue {
    param([object]$Value)
    if ($null -eq $Value) { return $false }
    return ($Value -is [int] -or $Value -is [long] -or $Value -is [int16] -or
        $Value -is [byte] -or $Value -is [System.Numerics.BigInteger])
}

# 检查数组长度，并逐项检查字节范围。
function Test-ByteArray {
    param([object]$Value, [int]$MinimumLength)
    if ($null -eq $Value -or $Value -isnot [System.Array]) { return $false }
    if ($Value.Count -lt $MinimumLength) { return $false }
    foreach ($item in $Value) {
        if (-not (Test-IntegerValue -Value $item)) { return $false }
        if ($item -lt 0 -or $item -gt 255) { return $false }
    }
    return $true
}

# 手动规范化并校验 Format。这里不用 ValidateSet，因为参数绑定失败会改变退出码。
$formatMode = ([string]$Format).ToLowerInvariant()
if ($formatMode -ne 'text' -and $formatMode -ne 'json') {
    [Console]::Error.WriteLine("ERROR: FORMAT must be 'text' or 'json'.")
    exit 1
}

# 颜色只在文本格式、标准输出未被重定向、TERM 不是 dumb 且 NO_COLOR 未设置时启用。
# 转义序列只用 [char]27 拼接，不依赖任何额外模块；禁用时所有颜色前缀为空字符串。
$useColor = $false
if ($formatMode -eq 'text') {
    $noColorValue = [Environment]::GetEnvironmentVariable('NO_COLOR')
    $termValue = [Environment]::GetEnvironmentVariable('TERM')
    if (-not [Console]::IsOutputRedirected -and
        $termValue -ne 'dumb' -and
        $null -eq $noColorValue) {
        $useColor = $true
    }
}
$colorCyan = ''
$colorGreen = ''
$colorYellow = ''
$colorRed = ''
$colorGray = ''
$colorReset = ''
if ($useColor) {
    $escape = ([string][char]27)
    $colorCyan = $escape + '[36m'
    $colorGreen = $escape + '[32m'
    $colorYellow = $escape + '[33m'
    $colorRed = $escape + '[31m'
    $colorGray = $escape + '[90m'
    $colorReset = $escape + '[0m'
}

$uri = $null
if (-not [uri]::TryCreate($BaseUrl, [UriKind]::Absolute, [ref]$uri) -or
    $uri.Scheme -notin @('http', 'https') -or
    $uri.Query -or $uri.Fragment) {
    [Console]::Error.WriteLine('ERROR: BASE_URL must be an HTTP(S) URL without a query or fragment.')
    exit 1
}

# REQUEST_TIME 取本机当地时间，在发起请求前记录，不是 PLC 时间。
$requestTime = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss', $invariant)

$useLegacyProxyWorkaround = $PSVersionTable.PSVersion.Major -lt 7
$previousProxy = $null
$proxyOverridden = $false

try {
    if ($useLegacyProxyWorkaround) {
        # Windows PowerShell 5.1 不支持 -NoProxy，临时禁用当前进程的默认代理并在脚本结束前恢复。
        $previousProxy = [System.Net.WebRequest]::DefaultWebProxy
        [System.Net.WebRequest]::DefaultWebProxy = $null
        $proxyOverridden = $true
    }
    $request = @{
        Method = 'Get'
        Uri = $BaseUrl.TrimEnd('/') + '/rest/diagnostic/getsummarydata'
        Headers = @{
            Accept = 'application/json'
            'Cache-Control' = 'no-cache'
        }
        TimeoutSec = 10
        MaximumRedirection = 0
        ErrorAction = 'Stop'
    }
    if (-not $useLegacyProxyWorkaround) {
        $request.NoProxy = $true
    }
    $data = Invoke-RestMethod @request
} catch {
    [Console]::Error.WriteLine('ERROR: HTTP request failed: ' + $_.Exception.Message)
    exit 1
} finally {
    if ($proxyOverridden) {
        [System.Net.WebRequest]::DefaultWebProxy = $previousProxy
    }
}

# 在输出前校验全部必需字段。
try {
    if ($null -eq $data -or $data -isnot [pscustomobject] -or
        $null -eq $data.PSObject.Properties['umas'] -or
        $data.umas -isnot [pscustomobject]) {
        throw 'Missing umas object.'
    }
    $umas = $data.umas

    foreach ($name in @('cpuState', 'scanTime', 'unityProgram', 'cpuExecVersion')) {
        if ($null -eq $umas.PSObject.Properties[$name]) {
            throw ('Missing umas.' + $name + '.')
        }
    }
    foreach ($name in @('stats', 'extStats', 'versions')) {
        if ($null -eq $data.PSObject.Properties[$name]) {
            throw ('Missing root property ' + $name + '.')
        }
    }

    if (-not (Test-IntegerValue -Value $umas.cpuState)) {
        throw 'umas.cpuState must be an integer.'
    }
    $stateCode = $umas.cpuState

    if ($umas.scanTime -isnot [string]) {
        throw 'umas.scanTime must be a string.'
    }
    $scanTime = $umas.scanTime

    # 接受空字符串，但不把 null 当作空字符串。
    if ($umas.unityProgram -isnot [string]) {
        throw 'umas.unityProgram must be a string.'
    }
    $unityProgram = $umas.unityProgram

    if (-not (Test-IntegerValue -Value $umas.cpuExecVersion) -or
        $umas.cpuExecVersion -lt 0 -or $umas.cpuExecVersion -gt 65535) {
        throw 'umas.cpuExecVersion must be an integer within 0..65535.'
    }

    if (-not (Test-ByteArray -Value $data.stats -MinimumLength 80)) {
        throw 'stats must be an array of at least 80 integers within 0..255.'
    }
    if (-not (Test-ByteArray -Value $data.extStats -MinimumLength 64)) {
        throw 'extStats must be an array of at least 64 integers within 0..255.'
    }
    if (-not (Test-ByteArray -Value $data.versions -MinimumLength 6)) {
        throw 'versions must be an array of at least 6 integers within 0..255.'
    }
    $stats = $data.stats
    $extStats = $data.extStats
    $versions = $data.versions

    # 按当前 BME H58 4040 的页面规则转换版本：1072 -> HEX 430 -> 430/100 -> 4.30。
    # 暂不支持安全 CPU 的补丁版本拼接规则。
    $hexText = ([int]$umas.cpuExecVersion).ToString('X', $invariant)
    if ($hexText -notmatch '^[0-9]+$') {
        throw ('umas.cpuExecVersion hex text is not all decimal digits: ' + $hexText + '.')
    }
    $cpuExecVersion = ([decimal]([int]$hexText) / [decimal]100).ToString('F2', $invariant)
} catch {
    [Console]::Error.WriteLine('ERROR: Invalid response: ' + $_.Exception.Message)
    exit 2
}

# 计算全部派生字段，然后按固定顺序输出。
$ipAddress = [string]::Join('.', @(
        $stats[79].ToString($invariant),
        $stats[78].ToString($invariant),
        $stats[77].ToString($invariant),
        $stats[76].ToString($invariant)
    ))

$gateway = [string]::Join('.', @(
        $extStats[60].ToString($invariant),
        $extStats[61].ToString($invariant),
        $extStats[62].ToString($invariant),
        $extStats[63].ToString($invariant)
    ))

$subnetMask = [string]::Join('.', @(
        $extStats[56].ToString($invariant),
        $extStats[57].ToString($invariant),
        $extStats[58].ToString($invariant),
        $extStats[59].ToString($invariant)
    ))

$macParts = foreach ($index in 4..9) {
    $stats[$index].ToString('X2', $invariant)
}
$macAddress = [string]::Join(' ', $macParts)

$moduleExecVersion = $versions[4].ToString($invariant) + '.' + $versions[5].ToString('X2', $invariant)

$states = @{
    '0' = 'NOCONF'
    '1' = 'IDLE'
    '2' = 'STOP'
    '3' = 'RUN'
    '4' = 'HALT'
    '5' = 'INIT'
    '6' = 'ERROR'
}
$stateCodeText = $stateCode.ToString($invariant)
$stateName = 'UNKNOWN'
$stateIsKnown = $states.ContainsKey($stateCodeText)
if ($stateIsKnown) {
    $stateName = $states[$stateCodeText]
}

$previousOutputEncoding = [Console]::OutputEncoding
try {
    # 统一标准输出为 UTF-8（无 BOM），避免子进程和重定向场景中的中文乱码。
    [Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
    if ($formatMode -eq 'json') {
        # 字段值为原始字符串，转义交给 ConvertTo-Json，不预先转义；CPU_STATE_CODE 保持 JSON 整数。
        $payload = [ordered]@{
            REQUEST_TIME = $requestTime
            CPU_STATE = $stateName
            CPU_STATE_CODE = $stateCode
            SCAN_TIME = $scanTime
            UNITY_PROGRAM = $unityProgram
            CPU_EXEC_VERSION = $cpuExecVersion
            MODULE_EXEC_VERSION = $moduleExecVersion
            IP_ADDRESS = $ipAddress
            GATEWAY = $gateway
            SUBNET_MASK = $subnetMask
            MAC_ADDRESS = $macAddress
        }
        Write-Output (ConvertTo-Json -InputObject $payload -Compress)
    } else {
        # 标题产品引用：取 extStats[6..21] 共 16 字节，按 ASCII 解码到首个 NUL 为止，最多 15 字节。
        # 该切片等价于前端 Utils.convertBytesToAscii(array, 2, 16) 去掉 4 字节头部后的行为，不硬编码型号名。
        $moduleRef = ''
        foreach ($byteValue in $extStats[6..21]) {
            if ($byteValue -eq 0) { break }
            if ($moduleRef.Length -ge 15) { break }
            $moduleRef += [char][int]$byteValue
        }

        $meanings = @{
            NOCONF = '未配置'
            IDLE = '空闲'
            STOP = '停止'
            RUN = '运行'
            HALT = '停机'
            INIT = '初始化'
            ERROR = '错误'
            UNKNOWN = '未知状态'
        }
        # 文本渲染（用户已确认的预览版式）：标题、状态行、52 字符分隔线、读取结果行、三个分节。
        $scanTimeDisplay = Get-DisplayText $scanTime
        $unityDisplay = Get-DisplayText $unityProgram
        $stateText = $stateName + ' (' + $meanings[$stateName] + ' · ' + $stateCodeText + ')'
        $resultText = '成功'
        if (-not $stateIsKnown) { $resultText = '状态码未知' }
        $separator = [string]::new([char]0x2500, 52)
        $titleText = 'M580'
        if ($moduleRef.Length -gt 0) {
            # 标题先转义再拼接，防止引用串注入额外行。
            $titleText = 'M580 / ' + (ConvertTo-EscapedText $moduleRef)
        }

        # 状态指示颜色：RUN 绿，HALT/ERROR 红，其余（含 UNKNOWN、STOP、IDLE、INIT、NOCONF）黄。
        $stateColor = $colorYellow
        if ($stateName -eq 'RUN') {
            $stateColor = $colorGreen
        } elseif ($stateName -eq 'HALT' -or $stateName -eq 'ERROR') {
            $stateColor = $colorRed
        }

        $textLines = @(
            ($colorCyan + $titleText + $colorReset)
            ($stateColor + '● ' + $stateName + $colorReset + $colorGray +
                ' · 扫描时间 ' + $scanTimeDisplay + ' · IP ' + $ipAddress + $colorReset)
            ($colorGray + $separator + $colorReset)
            ($colorGray + '读取结果 ' + $resultText + ' · 请求时间 ' + $requestTime + $colorReset)
            ($colorGray + $separator + $colorReset)
            ($colorCyan + 'CPU' + $colorReset)
            ((Format-Label '状态') + $stateText)
            ((Format-Label '扫描时间') + $scanTimeDisplay)
            ((Format-Label 'Unity程序') + $unityDisplay)
            ''
            ($colorCyan + '网络 NETWORK' + $colorReset)
            ((Format-Label 'IP') + $ipAddress)
            ((Format-Label '网关') + $gateway)
            ((Format-Label '子网掩码') + $subnetMask)
            ((Format-Label 'MAC') + $macAddress)
            ''
            ($colorCyan + '版本 VERSION' + $colorReset)
            ((Format-Label 'CPU') + $cpuExecVersion)
            ((Format-Label '模块') + $moduleExecVersion)
        )
        foreach ($line in $textLines) {
            Write-Output $line
        }
    }
} finally {
    [Console]::OutputEncoding = $previousOutputEncoding
}

if (-not $stateIsKnown) {
    [Console]::Error.WriteLine('ERROR: Unknown CPU state code.')
    exit 3
}
exit 0
