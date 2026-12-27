# M580 CPU State

[中文](README.md) | English

Read CPU status and network information from a Schneider Electric M580 device on Linux, macOS, or Windows. Each invocation sends one HTTP GET request. The scripts do not change device configuration or issue CPU control commands.

Linux and macOS share the core script `read-cpu-state.sh`, with `read-cpu-state-linux.sh` and `read-cpu-state-macos.sh` preserved as compatible forwarding entrypoints; Windows uses `read-cpu-state-windows.ps1`. They provide a terminal view by default and JSON output for other programs. The terminal labels remain in Chinese; JSON uses stable English keys.

## Requirements

| Platform | Script | Role & Runtime |
|---|---|---|
| Linux / macOS | `read-cpu-state.sh` | Shared core implementation; POSIX `sh`, `curl`, `awk`, `mktemp`, `date` |
| Linux | `read-cpu-state-linux.sh` | Compatible forwarding entrypoint (uses `dirname` to invoke `read-cpu-state.sh`) |
| macOS | `read-cpu-state-macos.sh` | Compatible forwarding entrypoint (uses `dirname` to invoke `read-cpu-state.sh`) |
| Windows | `read-cpu-state-windows.ps1` | Windows PowerShell 5.1 or PowerShell 7 |

No `jq`, Python, Node.js, or third-party PowerShell module is required. Install `curl` if your Linux distribution does not include it. The shell scripts create a temporary directory under `${TMPDIR:-/tmp}` for the response body and automatically remove it on exit using system `rm` and `rmdir`.

The device must expose `/rest/diagnostic/getsummarydata`. The scripts do not send login credentials or bypass authentication. Check the endpoint before using another device model, firmware version, or authentication configuration.

## Quick start

```sh
git clone https://github.com/lilixxs/m580-cpu-state.git
cd m580-cpu-state
```

### Linux / macOS (shared core script)

```sh
# Default terminal view
sh read-cpu-state.sh http://192.0.2.210

# JSON
sh read-cpu-state.sh http://192.0.2.210 --format json
```

### Linux (compatible entrypoint)

```sh
# Default terminal view
sh read-cpu-state-linux.sh http://192.0.2.210

# JSON
sh read-cpu-state-linux.sh http://192.0.2.210 --format json
```

### macOS (compatible entrypoint)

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

`192.0.2.210` is a documentation address. Replace it with your device address. Omitting the address preserves the existing default, `http://192.168.2.210`.

The shell syntax is `[BASE_URL] [--format text|json]`, with at most one `BASE_URL`. The format option can precede or follow the address, `--format=json` is also supported, and format values must be lowercase. Both `--help` and `-h` print usage. Windows accepts `-BaseUrl` and `-Format`; its format values are case-insensitive. All scripts validate that `BASE_URL` starts with `http://` or `https://` and does not contain a `?` query string or `#` fragment.

## Terminal output

The default format is `text`. This example uses sample network data, not live readings:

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

- Request time is the local time on the computer that runs the script, recorded before the GET request. It is not PLC time or completion time. The format is `YYYY-MM-DD HH:mm:ss`, without a timezone suffix.
- The title reads the product reference from the response. It does not hard-code a module model.
- Interactive terminals can use color; redirected stdout has no ANSI sequences, and `TERM=dumb` disables color. On Linux/macOS, the shell scripts disable color when `NO_COLOR` is set (even if empty) or when `TERM` is unset or empty (falling back to `dumb`), and apply bold or colored ANSI styling to the title, section headings, status, dividers, and `IP`/`网关`/`子网掩码` values. On Windows PowerShell, setting `NO_COLOR` to an empty value removes the environment variable and does not disable color (set any non-empty value instead), unset `TERM` still enables color, only the title and section headings use plain cyan, and detail values are uncolored.
- Text output displays empty strings as `""`. It escapes backslashes, ASCII control characters, and DEL to prevent extra lines or terminal control sequences.
- `Unity Program` is a separate field, not an execution version. CPU and communication-module versions are separate values.

## JSON output

In `json` mode, stdout contains one JSON object without headings, color, or explanatory text. Whitespace is not part of the contract. Example:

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

`CPU_STATE_CODE` is an integer. All other fields are strings. Version strings preserve trailing zeros, such as `4.30`. JSON serializes the original strings. Parsing restores quotes, backslashes, newlines, Chinese text, and emoji. An empty Unity field remains an empty string.

Example consumer in PowerShell:

```powershell
$output = powershell.exe -NoProfile -File .\read-cpu-state-windows.ps1 -BaseUrl http://192.0.2.210 -Format json
$code = $LASTEXITCODE
if ($code -ne 0) { throw "Device read failed: exit code $code" }
$result = ($output -join "`n") | ConvertFrom-Json
$result.CPU_STATE
$result.IP_ADDRESS
```

## CPU states and exit codes

| CPU state code | State | Displayed meaning |
|---|---|---|
| 0 | NOCONF | 未配置 (not configured) |
| 1 | IDLE | 空闲 (idle) |
| 2 | STOP | 停止 (stopped) |
| 3 | RUN | 运行 (running) |
| 4 | HALT | 停机 (halted) |
| 5 | INIT | 初始化 (initializing) |
| 6 | ERROR | 错误 (error) |
| Other | UNKNOWN | 未知状态 (unknown state) |

| Exit code | Meaning |
|---|---|
| 0 | The request succeeded, required fields passed validation, and the state code is recognized. This does not mean the CPU is in RUN. |
| 1 | Invalid arguments, an environment error, or an HTTP request error. |
| 2 | Response validation failed. No partial result is written. |
| 3 | Unknown state code. A complete text or JSON result is still written, with a warning on stderr. |

Check the exit code before consuming output. The caller decides whether to accept complete results with exit code 3. Other failures leave stdout empty. Errors go to stderr. Exceptions from the Windows HTTP/JSON parser can produce exit code 1.

## Protocol and boundaries

See [API-PARSING.md](API-PARSING.md) for the detailed JSON structure, raw byte offsets, version decoding, and platform differences. That document is currently in Chinese.

- Each invocation makes one request, without polling or retries.
- Proxies are disabled. HTTP redirects are not followed.
- Linux/macOS use a 3-second connection timeout and a 10-second total timeout. Windows uses `TimeoutSec=10` without a separate connection timeout.
- The shell scripts explicitly require HTTP 200. Windows relies on `Invoke-RestMethod` error handling.
- After download, shell parsing limits the response to 1 MiB and nesting to 64 levels. It rejects duplicate property names. Windows uses its built-in JSON parser rules.
- CPU version decoding targets the verified device encoding. Safety-CPU patch-version formatting is not implemented.
- Keep `.sh` files as UTF-8 without BOM and with LF endings. Keep the UTF-8 BOM in `.ps1` for PowerShell 5.1 compatibility. Script stdout uses UTF-8.

## Verification scope

Verification completed on 2026-10-18:

- Live device reads passed in text and JSON modes on Ubuntu 24.04 (WSL2), Windows PowerShell 5.1, and PowerShell 7. The macOS script also passed under Git Bash.
- 32 local mock checks passed: eight checks per environment across the two shell scripts under Git Bash, PowerShell 5.1, and PowerShell 7. They covered default text, JSON, unknown states, a state code beyond Int32, string round trips, invalid null fields, HTTP 500, invalid format options, and request counts.
- An Ubuntu pseudo-terminal verified ANSI color, empty `NO_COLOR`, `TERM=dumb`, and JSON without ANSI.
- Both shell scripts passed `sh -n`. The Windows script passed PowerShell parsing.

The regression helpers remain in the development environment and are not included in this repository. CI is not configured. Native macOS, all Linux distributions, all CPU states, Windows interactive color, redirects, and timeout branches were not fully verified.

## License

[MIT](LICENSE) © 2026 lilixxs.
