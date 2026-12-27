# M580 诊断接口解析规则

本文件集中说明 `/rest/diagnostic/getsummarydata` 的接口事实与解析规则。调用方式、依赖与退出码见 [README.md](README.md)。两份文档共用同一套解析约束。

## 适用范围

- 仅描述当前设备、当前固件版本下的该接口。
- 当前该接口匿名可读，依据 2026-10-18 读取快照。不泛化到其他设备型号、其他固件版本或开启认证的部署。
- 字段语义只陈述已确认事实。未确认的语义明确标注。

## 接口

- 请求方法：GET。
- 固定路径：`/rest/diagnostic/getsummarydata`。
- 无必需参数。脚本设置 `Accept: application/json` 与 `Cache-Control: no-cache` 请求头，不需要业务参数。
- 响应为 JSON 对象。
- 解析来源：`app.min.js` 前端模块 `Router`、`MDiagnostic`、`OPageParsers`、`GetEthernetStats`、`GetExtEthernetStats`、`GetFwVersion`、`Utils`。
- 从前端脚本静态检查可知，页面默认每 5 秒轮询该接口，未抓包计时。本目录脚本为单次请求，不轮询。

## JSON 结构

- 根对象下 `umas` 为对象，含 4 个必需标量：

| 字段 | 类型 | 约束 |
|---|---|---|
| `umas.cpuState` | 整数 | 状态码 0..6 见映射表 |
| `umas.scanTime` | 字符串 | 允许空字符串 `""`，拒绝 JSON `null`（遇到 `null` 返回退出码 2）。原样含单位 |
| `umas.unityProgram` | 字符串 | 允许空字符串 `""`，拒绝 JSON `null`（遇到 `null` 返回退出码 2）。当前已知返回空字符串 |
| `umas.cpuExecVersion` | 整数 | 0..65535。十六进制文本只允许 0..9 |

- `stats`、`extStats`、`versions` 是根对象的顶层键，与 `umas` 同级。三者不是 `umas` 的子字段。
- 三者为字节数组，最少长度依次为 80、64、6 项。
- 三个数组的前 4 字节为头部。所有偏移按含头部的原始 0 基偏移计数。偏移 0..3 不参与下述引用。

## 字段提取规则

| 输出字段 | 来源 | 规则 |
|---|---|---|
| `CPU_STATE` / `CPU_STATE_CODE` | `umas.cpuState` | 查状态码映射表 |
| `SCAN_TIME` | `umas.scanTime` | 原字符串，含单位，例 `3 ms`。脚本不改写、不换算 |
| `UNITY_PROGRAM` | `umas.unityProgram` | 原字符串，允许空字符串 `""`，拒绝 JSON `null`（遇到 `null` 返回退出码 2）。只对应页面 Unity Program 字段的文本。不是程序执行版本。语义未进一步证明 |
| `CPU_EXEC_VERSION` | `umas.cpuExecVersion` | 整数转十六进制文本，再按十进制解析，再除以 100，保留两位小数 |
| `MODULE_EXEC_VERSION` | `versions[4]`、`versions[5]` | `versions[4]` 十进制值 + `.` + `versions[5]` 两位大写十六进制 |
| `IP_ADDRESS` | `stats[79]`、`stats[78]`、`stats[77]`、`stats[76]` | 反序，以点分隔 |
| `MAC_ADDRESS` | `stats[4]` 到 `stats[9]` | 6 字节，两位大写十六进制，空格分隔 |
| `GATEWAY` | `extStats[60]` 到 `extStats[63]` | 正序，以点分隔 |
| `SUBNET_MASK` | `extStats[56]` 到 `extStats[59]` | 正序，以点分隔 |

### CPU 状态码映射

| cpuState | CPU_STATE | 括号含义 |
|---|---|---|
| 0 | NOCONF | 未配置 |
| 1 | IDLE | 空闲 |
| 2 | STOP | 停止 |
| 3 | RUN | 运行 |
| 4 | HALT | 停机 |
| 5 | INIT | 初始化 |
| 6 | ERROR | 错误 |
| 其他 | UNKNOWN | 未知状态 |

### CPU 执行版本换算

- 换算链：整数值 → 十六进制文本 → 按十进制解析 → 除以 100 → 两位小数。
- 例：`1072` → HEX 文本 `430` → 十进制 `430` → `430 / 100` → `4.30`。
- 脚本限制：值域 0..65535。十六进制文本只允许字符 0..9。
- 未实现安全 CPU 补丁版本的拼接显示。

### 模块执行版本换算

- 例：`versions[4] = 2`，`versions[5] = 32`。32 的大写两位十六进制为 `20`。输出 `2.20`。

## raw 切片示例

以下数据用于说明解析规则，不是实时读数。网络地址使用文档示例值，MAC 使用示例值，不发布设备的实际网络标识。

| 项目 | 原始值 | 输出值 |
|---|---|---|
| `umas.cpuState` | `3` | `RUN (运行 · 3)` |
| `umas.scanTime` | `3 ms` | `3 ms` |
| `umas.unityProgram` | 空字符串 | `""` |
| `umas.cpuExecVersion` | `1072` | `4.30` |
| `stats[79]`、`stats[78]`、`stats[77]`、`stats[76]` | `192`、`0`、`2`、`210` | `192.0.2.210` |
| `stats[4]`..`stats[9]` | `2`、`0`、`0`、`0`、`0`、`1`（十进制） | `02 00 00 00 00 01` |
| `extStats[60]`..`extStats[63]` | `192`、`0`、`2`、`1` | `192.0.2.1` |
| `extStats[56]`..`extStats[59]` | `255`、`255`、`255`、`0` | `255.255.255.0` |
| `versions[4]`、`versions[5]` | `2`、`32` | `2.20` |

## 平台差异

- HTTP 200：只有 sh 脚本（共享核心 `read-cpu-state.sh` 及其兼容转发入口）显式要求状态码 200。PowerShell 脚本依据 `Invoke-RestMethod` 是否抛异常判断 HTTP 请求成功，未显式校验 200。
- 重复 JSON 键：sh 脚本的 `awk` 解析拒绝重复键并失败。PowerShell 内置 JSON 解析按后出现的值覆盖，last wins。
- 解析限制：sh 脚本解析阶段限制响应体 1 MiB、JSON 嵌套 64 层。Windows 使用内置 JSON 解析，无这两项脚本级限制。
- Windows 输出编码：父进程按 UTF-8 解码 stdout 时，PowerShell 5.1 与 7 曾输出乱码中文。脚本已在输出块临时设置 `[Console]::OutputEncoding` 为 UTF-8（无 BOM），并在 `finally` 恢复原设置。`read-cpu-state-windows.ps1` 文件本身仍须保留 UTF-8 BOM。
- 终端配色与环境变量：Linux/macOS 的 sh 脚本对标题（加粗）、节标题（加粗青色）、状态指示与状态明细、读取结果、分隔线以及 `IP`、`网关` 和 `子网掩码` 施加加粗或彩色 ANSI 着色；当 `TERM` 未设置或为空时回退为 `dumb` 禁用颜色，`NO_COLOR` 只要存在（即使为空字符串）即禁用颜色。Windows PowerShell 脚本仅对标题与节标题使用普通青色（不加粗），状态指示按状态着色，摘要其余部分、分隔线与读取结果行使用灰色，各分组明细值不着色；`TERM` 未设置时仍启用颜色（仅 `TERM=dumb` 禁用），且 Windows 下将 `NO_COLOR` 置空会删除该环境变量导致无法禁用颜色（需设为任意非空值）。

## 当前输出格式

解析规则不随输出格式变化。默认 `text` 面向终端，`json` 面向程序。旧十行对齐格式已移除。

### 选择方式

- Linux/macOS：共享核心实现为 `sh read-cpu-state.sh [BASE_URL] --format json`；`read-cpu-state-linux.sh` 与 `read-cpu-state-macos.sh` 保留为兼容转发入口（将全部参数与退出码透明转发至同目录下的 `read-cpu-state.sh`）。支持 `--format=json`。省略参数或指定 `text` 时输出分组界面。
- Windows：`powershell.exe -NoProfile -File .\read-cpu-state-windows.ps1 -Format json`。默认 `-Format text`。
- 不新增安装依赖。shell 使用既有 `curl`、`awk`、`mktemp` 和系统 `date`。Windows 使用内置 `Get-Date`、`Invoke-RestMethod`、`ConvertTo-Json`。

### text

- 标题产品引用取 `extStats[6..20]`，按 ASCII 解码，遇 NUL 截断，最多 15 字节。前端删除 4 字节头后的 `convertBytesToAscii(array, 2, 16)` 与此等价。脚本不硬编码 `BMENOC0301`。
- 摘要行显示状态、扫描时间和 IP。`读取结果` 与 `请求时间` 放在两条 52 字符分隔线之间，位于 CPU 明细之前。
- 明细按 `CPU`、`网络 NETWORK`、`版本 VERSION` 分组。状态行保留英文状态、中文含义和原始状态码。
- 空字符串显示为 `""`。ASCII 控制字符 0..31 与 127 显示为 `\uXXXX`，反斜杠显示为 `\\`，防止注入额外行或终端控制序列。
- 颜色仅在交互标准输出、`TERM` 非 `dumb` 且未通过 `NO_COLOR` 禁用时启用；重定向输出不含 ANSI。Linux/macOS sh 脚本中 `NO_COLOR` 存在但为空字符串时也禁用颜色，且 `TERM` 未设置或为空时会回退为 `dumb` 禁用颜色；Windows PowerShell 脚本中需设置任意非空 `NO_COLOR` 才会禁用颜色（置空会删除该环境变量），且 `TERM` 未设置时仍启用颜色（详见上方「平台差异」）。

### json 契约

stdout 只输出一个 JSON 对象。不包含标题、说明文字或 ANSI。JSON 的缩进、换行和 Unicode 转义形式不属于契约。调用方应使用 JSON 解析器，不应逐行拆分。

| 字段 | JSON 类型 | 规则 |
|---|---|---|
| `REQUEST_TIME` | string | 本机当地请求发起时间，`YYYY-MM-DD HH:mm:ss`，不含时区后缀，不是 PLC 时间或请求完成时间 |
| `CPU_STATE` | string | 映射后的英文状态，未识别时为 `UNKNOWN` |
| `CPU_STATE_CODE` | integer | 接口原始整数状态码，不转成字符串 |
| `SCAN_TIME` | string | 保留原始字符串和单位 |
| `UNITY_PROGRAM` | string | 保留原始字符串，空值仍为真正的空字符串 |
| `CPU_EXEC_VERSION` | string | 换算后的 CPU 版本，如 `4.30` |
| `MODULE_EXEC_VERSION` | string | 换算后的模块版本，如 `2.20` |
| `IP_ADDRESS` | string | 点分十进制 IPv4 |
| `GATEWAY` | string | 点分十进制 IPv4 |
| `SUBNET_MASK` | string | 点分十进制掩码 |
| `MAC_ADDRESS` | string | 两位大写十六进制，空格分隔 |

JSON 序列化直接使用原始字符串，不使用 text 的显示转义值。调用方解析 JSON 后可恢复引号、反斜杠、换行、中文和 emoji。版本保留为字符串，避免 `4.30` 被转为 `4.3`。

### 退出行为与验证

- 格式参数非法时退出码为 1，不发请求。请求失败退出码为 1。必需字段校验失败退出码为 2。两类失败均不输出部分数据。
- 未识别状态仍输出完整 text 或 JSON，`CPU_STATE` 为 `UNKNOWN`，退出码为 3。告警写入 stderr，不混入 JSON。
- 调用方应检查退出码。是否接受退出码 3 的完整结果，由调用方决定。
- 当前双模式已通过真实读取与 32 项 mock 回归。Linux 验证环境为 Ubuntu 24.04（WSL2），两份 shell mock 使用 Git Bash。Windows 验证包含 PowerShell 5.1、7。macOS 原生环境未实测。逐项结果见 [README.md](README.md) 的「验证范围」节。
