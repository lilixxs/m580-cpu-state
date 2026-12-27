# M580 CPU State

中文 | [English](README.en.md)

跨平台读取 Schneider Electric M580 设备的 CPU 状态和网络摘要。每次运行只发送一次 HTTP GET 请求，不修改设备配置，不执行 CPU 控制操作。

Linux 与 macOS 共用核心脚本 `read-cpu-state.sh`，并保留 `read-cpu-state-linux.sh` 与 `read-cpu-state-macos.sh` 作为兼容转发入口；Windows 使用 `read-cpu-state-windows.ps1`。默认输出终端分组界面，也可输出 JSON，供其他程序调用。

## 运行要求

| 平台 | 脚本 | 说明与运行环境 |
|---|---|---|
| Linux / macOS | `read-cpu-state.sh` | 共享核心实现；POSIX `sh`、`curl`、`awk`、`mktemp`、`date` |
| Linux | `read-cpu-state-linux.sh` | 兼容转发入口（通过 `dirname` 调用同目录 `read-cpu-state.sh`） |
| macOS | `read-cpu-state-macos.sh` | 兼容转发入口（通过 `dirname` 调用同目录 `read-cpu-state.sh`） |
| Windows | `read-cpu-state-windows.ps1` | Windows PowerShell 5.1 或 PowerShell 7 |

不依赖 `jq`、Python、Node.js 或 PowerShell 第三方模块。Linux 发行版若未安装 `curl`，需先安装。shell 脚本会在 `${TMPDIR:-/tmp}` 下创建临时目录保存响应体，并在退出时通过系统 `rm`、`rmdir` 自动清理。

设备必须可访问，并提供 `/rest/diagnostic/getsummarydata` 接口。脚本不携带登录凭据，不绕过认证。不同型号、固件或认证配置需要重新核查接口。

## 快速开始

```sh
git clone https://github.com/lilixxs/m580-cpu-state.git
cd m580-cpu-state
```

### Linux / macOS（共享核心脚本）

```sh
# 默认终端界面
sh read-cpu-state.sh http://192.0.2.210

# JSON
sh read-cpu-state.sh http://192.0.2.210 --format json
```

### Linux（兼容入口）

```sh
# 默认终端界面
sh read-cpu-state-linux.sh http://192.0.2.210

# JSON
sh read-cpu-state-linux.sh http://192.0.2.210 --format json
```

### macOS（兼容入口）

```sh
sh read-cpu-state-macos.sh http://192.0.2.210
sh read-cpu-state-macos.sh --format=json http://192.0.2.210
```

### Windows

```powershell
powershell.exe -NoProfile -File .\read-cpu-state-windows.ps1 -BaseUrl http://192.0.2.210
powershell.exe -NoProfile -File .\read-cpu-state-windows.ps1 -BaseUrl http://192.0.2.210 -Format json

# PowerShell 7
pwsh -NoProfile -File .\read-cpu-state-windows.ps1 -BaseUrl http://192.0.2.210 -Format json
```

`192.0.2.210` 为文档示例地址，请替换成设备地址。为兼容已有用法，省略地址时仍使用 `http://192.168.2.210`。

shell 参数格式为 `[BASE_URL] [--format text|json]`，最多传入一个 `BASE_URL`。`--format` 可放在地址之前或之后，也支持 `--format=json`，格式值必须为小写。`--help` 与 `-h` 均显示用法。Windows 使用 `-BaseUrl`、`-Format`，格式值大小写不敏感。各脚本均校验 `BASE_URL` 必须以 `http://` 或 `https://` 开头，且不得包含 `?` 查询字符串或 `#` 片段。

## 终端输出

默认样式为 `text`。以下为示例数据，不是实时读数：

```text
M580 / BMENOC0301
● RUN · 扫描时间 3 ms · IP 192.0.2.210
────────────────────────────────────────────────────
读取结果 成功 · 请求时间 2026-10-18 12:34:56
────────────────────────────────────────────────────
CPU
状态       RUN (运行 · 3)
扫描时间   3 ms
Unity程序  ""

网络 NETWORK
IP         192.0.2.210
网关       192.0.2.1
子网掩码   255.255.255.0
MAC        02 00 00 00 00 01

版本 VERSION
CPU        4.30
模块       2.20
```

- 请求时间为运行脚本的本机当地时间，在发起 GET 前记录，不是 PLC 时间，也不是请求完成时间。格式为 `YYYY-MM-DD HH:mm:ss`，不含时区后缀。
- 标题中的产品型号从接口读取，不硬编码。
- 交互终端支持颜色，重定向 stdout 时不输出 ANSI，设置 `TERM=dumb` 可禁用颜色。Linux/macOS shell 脚本在 `NO_COLOR` 存在（即使为空值）或 `TERM` 未设置/为空（回退为 `dumb`）时禁用颜色，并对标题、节标题、状态、分隔线及 `IP`/`网关`/`子网掩码` 施加加粗或彩色着色；Windows PowerShell 脚本中将 `NO_COLOR` 置空会删除该环境变量导致无法禁用颜色（需设为任意非空值），`TERM` 未设置时仍启用颜色，且仅对标题与节标题使用普通青色，明细值不着色。
- text 模式将空字符串显示为 `""`，并转义反斜杠、ASCII 控制字符和 DEL，避免注入终端控制序列或额外行。
- `Unity Program` 是独立字段，不是执行版本。CPU 版本和通信模块版本分别输出。

## JSON 输出

`json` 模式的 stdout 只有一个 JSON 对象，不含标题、颜色或说明文字。缩进和换行不属于接口契约。示例：

```json
{
  "REQUEST_TIME": "2026-10-18 12:34:56",
  "CPU_STATE": "RUN",
  "CPU_STATE_CODE": 3,
  "SCAN_TIME": "3 ms",
  "UNITY_PROGRAM": "",
  "CPU_EXEC_VERSION": "4.30",
  "MODULE_EXEC_VERSION": "2.20",
  "IP_ADDRESS": "192.0.2.210",
  "GATEWAY": "192.0.2.1",
  "SUBNET_MASK": "255.255.255.0",
  "MAC_ADDRESS": "02 00 00 00 00 01"
}
```

`CPU_STATE_CODE` 为整数，其余字段为字符串。版本使用字符串，避免 `4.30` 丢失末尾的 `0`。JSON 序列化使用原始字符串，解析后可恢复引号、反斜杠、换行、中文和 emoji。空 Unity 字段保持为空字符串。

PowerShell 调用示例：

```powershell
$output = powershell.exe -NoProfile -File .\read-cpu-state-windows.ps1 -BaseUrl http://192.0.2.210 -Format json
$code = $LASTEXITCODE
if ($code -ne 0) { throw "Device read failed: exit code $code" }
$result = ($output -join "`n") | ConvertFrom-Json
$result.CPU_STATE
$result.IP_ADDRESS
```

## 状态码与退出码

| CPU 状态码 | 状态 | 中文显示 |
|---|---|---|
| 0 | NOCONF | 未配置 |
| 1 | IDLE | 空闲 |
| 2 | STOP | 停止 |
| 3 | RUN | 运行 |
| 4 | HALT | 停机 |
| 5 | INIT | 初始化 |
| 6 | ERROR | 错误 |
| 其他 | UNKNOWN | 未知状态 |

| 退出码 | 含义 |
|---|---|
| 0 | 请求成功，必需字段通过校验，状态码已识别。不代表 CPU 一定处于 RUN。 |
| 1 | 参数、环境或 HTTP 请求错误。 |
| 2 | 响应字段或格式校验失败。不输出部分结果。 |
| 3 | 状态码未知。仍输出完整 text 或 JSON，并向 stderr 写入告警。 |

调用方应检查退出码。是否接受退出码 3 的完整结果，由调用方决定。其他错误的 stdout 为空，错误信息写入 stderr。Windows 内置 HTTP/JSON 解析器抛出的异常可能归入退出码 1。

## 接口规则与边界

详细字段结构、原始字节偏移、版本换算与平台差异见 [API-PARSING.md](API-PARSING.md)。

- 每次运行只请求一次，不轮询、不重试。
- 禁用代理，不跟随 HTTP 重定向。
- Linux/macOS 连接超时为 3 秒，总超时为 10 秒。Windows 使用 `TimeoutSec=10`，未单独设置连接超时。
- shell 显式要求 HTTP 200。Windows 依据 `Invoke-RestMethod` 是否抛异常判断请求成功。
- shell 在下载后的解析阶段限制响应为 1 MiB、JSON 嵌套为 64 层，并拒绝重复属性名。Windows 使用内置 JSON 解析规则。
- CPU 版本换算针对已验证的设备编码，未实现安全 CPU 的补丁版本拼接。
- `.sh` 文件使用 UTF-8 无 BOM 和 LF。`.ps1` 文件保留 UTF-8 BOM，以兼容 PowerShell 5.1；脚本 stdout 使用 UTF-8。

## 验证范围

2026-10-18 完成的验证：

- 真实设备：Ubuntu 24.04（WSL2）、Windows PowerShell 5.1、PowerShell 7 的 text/json 读取通过。macOS 脚本在 Git Bash 下读取通过。
- 32 项本机 mock 回归通过：覆盖两份 shell（Git Bash）、PowerShell 5.1、PowerShell 7，每种环境各 8 项。检查默认 text、JSON、未知状态、超出 Int32 的状态码、字符串往返转义、空值类型错误、HTTP 500、非法样式和请求次数。
- Ubuntu 伪终端验证了 ANSI 颜色、空值 `NO_COLOR`、`TERM=dumb` 和 JSON 无 ANSI。
- 两份 shell 通过 `sh -n`。Windows 脚本通过 PowerShell 语法解析。

上述回归工具位于开发环境，不包含在本仓库中，尚未配置 CI。未声称已验证 macOS 原生环境、全部 Linux 发行版、全部 CPU 状态、Windows 交互终端颜色、302 与超时分支。

## 许可

[MIT](LICENSE) © 2026 lilixxs。
