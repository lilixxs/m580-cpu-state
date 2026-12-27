#!/bin/sh
# 用法：sh read-cpu-state-macos.sh [BASE_URL] [--format text|json]
# 依赖：系统 curl、POSIX awk、mktemp、date。兼容 macOS 自带的 /bin/sh。
# 退出码：0=读取成功，1=请求或环境错误，2=响应格式错误，3=未知状态码。
# 输出：默认分组界面，可用 --format json 输出供程序读取的 JSON。

set -u
LC_ALL=C
export LC_ALL

base_url=http://192.168.2.210
output_format=text
url_seen=0
while [ "$#" -gt 0 ]; do
    case "$1" in
        --format)
            if [ "$#" -lt 2 ]; then
                printf '%s\n' 'ERROR: --format requires text or json.' >&2
                exit 1
            fi
            output_format=$2
            shift 2
            ;;
        --format=*) output_format=${1#--format=}; shift ;;
        --help|-h)
            printf '%s\n' 'Usage: sh read-cpu-state-macos.sh [BASE_URL] [--format text|json]'
            exit 0
            ;;
        http://*|https://*)
            if [ "$url_seen" -ne 0 ]; then
                printf '%s\n' 'ERROR: Only one BASE_URL is allowed.' >&2
                exit 1
            fi
            base_url=$1; url_seen=1; shift
            ;;
        *) printf 'ERROR: Unknown argument: %s\n' "$1" >&2; exit 1 ;;
    esac
done
case "$output_format" in
    text|json) ;;
    *) printf '%s\n' 'ERROR: Output format must be text or json.' >&2; exit 1 ;;
esac
case "$base_url" in
    http://*|https://*) ;;
    *) printf '%s\n' 'ERROR: BASE_URL must use http:// or https://.' >&2; exit 1 ;;
esac
case "$base_url" in
    *\?*|*\#*) printf '%s\n' 'ERROR: BASE_URL must not contain a query or fragment.' >&2; exit 1 ;;
esac
for tool in curl awk mktemp date; do
    command -v "$tool" >/dev/null 2>&1 || {
        printf 'ERROR: Required command is missing: %s\n' "$tool" >&2
        exit 1
    }
done

temp_dir=$(mktemp -d "${TMPDIR:-/tmp}/m580-cpu.XXXXXXXX") || exit 1
body=$temp_dir/response.json
trap 'rm -f "$body"; rmdir "$temp_dir"' 0
trap 'exit 130' INT
trap 'exit 143' TERM
trap 'exit 129' HUP

# 禁用代理和重定向，避免把内网请求转发到其他主机。
request_time=$(date '+%Y-%m-%d %H:%M:%S') || exit 1
use_color=0
if [ "$output_format" = text ] && [ -t 1 ] && [ "${TERM:-dumb}" != dumb ] && [ "${NO_COLOR+x}" != x ]; then
    use_color=1
fi
if http_code=$(curl --silent --show-error --fail --noproxy '*' \
    --proto '=http,https' --connect-timeout 3 --max-time 10 \
    --header 'Accept: application/json' --header 'Cache-Control: no-cache' \
    --output "$body" --write-out '%{http_code}' \
    "${base_url%/}/rest/diagnostic/getsummarydata"); then
    if [ "$http_code" != 200 ]; then
        printf 'ERROR: Expected HTTP 200, received %s.\n' "$http_code" >&2
        exit 1
    fi
else
    printf '%s\n' 'ERROR: HTTP request failed.' >&2
    exit 1
fi

# 校验完整 JSON，按页面后台协议读取 CPU 与网络摘要。
awk -v output_format="$output_format" -v request_time="$request_time" -v use_color="$use_color" '
BEGIN { for (i = 0; i < 128; i++) ord[sprintf("%c", i)] = i }
function fail(message) {
    invalid = 1
    print "ERROR: " message > "/dev/stderr"
    exit 2
}
function space() { while (substr(source, position, 1) ~ /^[ \t\r\n]$/) position++ }
function peek() { space(); return substr(source, position, 1) }
function hex4(    digits, code, i, digit) {
    digits = substr(source, position, 4)
    if (length(digits) != 4 || digits ~ /[^0-9a-fA-F]/) fail("Invalid Unicode escape.")
    position += 4
    code = 0
    for (i = 1; i <= 4; i++) {
        digit = index("0123456789abcdef", tolower(substr(digits, i, 1))) - 1
        code = code * 16 + digit
    }
    return code
}
function utf8(code) {
    if (code < 128) return sprintf("%c", code)
    if (code < 2048) return sprintf("%c%c", 192 + int(code / 64), 128 + code % 64)
    if (code < 65536) return sprintf("%c%c%c", 224 + int(code / 4096), 128 + int(code / 64) % 64, 128 + code % 64)
    return sprintf("%c%c%c%c", 240 + int(code / 262144), 128 + int(code / 4096) % 64, 128 + int(code / 64) % 64, 128 + code % 64)
}
function string(    result, c, escape, code, low) {
    if (substr(source, position++, 1) != "\"") fail("Expected a JSON string.")
    result = ""
    while (position <= length(source)) {
        c = substr(source, position++, 1)
        if (c == "\"") return result
        if (c ~ /^[\001-\037]$/) fail("Control character in a JSON string.")
        if (c != "\\") { result = result c; continue }
        escape = substr(source, position++, 1)
        if (escape == "u") {
            code = hex4()
            if (code >= 55296 && code <= 56319) {
                if (substr(source, position, 2) != "\\u") fail("Missing low Unicode surrogate.")
                position += 2
                low = hex4()
                if (low < 56320 || low > 57343) fail("Invalid low Unicode surrogate.")
                code = 65536 + (code - 55296) * 1024 + low - 56320
            } else if (code >= 56320 && code <= 57343) {
                fail("Unexpected low Unicode surrogate.")
            }
            result = result utf8(code)
        } else if (escape == "\"" || escape == "\\" || escape == "/") result = result escape
        else if (escape == "b") result = result "\b"
        else if (escape == "f") result = result "\f"
        else if (escape == "n") result = result "\n"
        else if (escape == "r") result = result "\r"
        else if (escape == "t") result = result "\t"
        else fail("Invalid JSON escape.")
    }
    fail("Unterminated JSON string.")
}
function number(    win, len, slice, token) {
    len = length(source)
    win = 64
    while (position + win <= len && substr(source, position + win, 1) ~ /^[0-9eE.+-]$/)
        win *= 2
    slice = substr(source, position, win)
    if (!match(slice, /^-?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][+-]?[0-9]+)?/))
        fail("Invalid JSON number.")
    token = substr(slice, 1, RLENGTH)
    position += RLENGTH
    return token
}
function byteArray(name, depth,    count, c, token) {
    if (depth > 64) fail("JSON nesting exceeds 64 levels.")
    position++
    count = 0
    if (peek() == "]") { position++; sizes[name] = 0; return }
    while (1) {
        c = peek()
        if (c !~ /^[0-9]$/) fail(name " must contain integer bytes.")
        token = number()
        if (token !~ /^(0|[1-9][0-9]*)$/ || length(token) > 3 || token + 0 > 255)
            fail(name " must contain bytes between 0 and 255.")
        bytes[name, count++] = token
        c = peek(); position++
        if (c == "]") { sizes[name] = count; return }
        if (c != ",") fail("Expected a comma or closing bracket.")
    }
}
function escaped(text,    result, i, c) {
    result = ""
    for (i = 1; i <= length(text); i++) {
        c = substr(text, i, 1)
        if (c == "\\") result = result "\\\\"
        else if ((c in ord) && (ord[c] < 32 || ord[c] == 127)) result = result sprintf("\\u%04X", ord[c])
        else result = result c
    }
    return result
}
# JSON 文本仅在序列化时转义，保留原始空字符串和 Unicode。
function jsonString(text,    result, i, c) {
    result = "\""
    for (i = 1; i <= length(text); i++) {
        c = substr(text, i, 1)
        if (c == "\"") result = result "\\\""
        else if (c == "\\") result = result "\\\\"
        else if ((c in ord) && (ord[c] < 32 || ord[c] == 127)) result = result sprintf("\\u%04X", ord[c])
        else result = result c
    }
    return result "\""
}
function paint(text, code) {
    return use_color ? sprintf("%c[%sm%s%c[0m", 27, code, text, 27) : text
}
function display(text) {
    return length(text) == 0 ? "\"\"" : escaped(text)
}
function value(depth,    c, token) {
    if (depth > 64) fail("JSON nesting exceeds 64 levels.")
    c = peek()
    if (c == "{") object(depth, 2)
    else if (c == "[") {
        position++
        if (peek() == "]") { position++; return }
        while (1) {
            value(depth + 1)
            c = peek(); position++
            if (c == "]") return
            if (c != ",") fail("Expected a comma or closing bracket.")
        }
    } else if (c == "\"") token = string()
    else if (c ~ /^[-0-9]$/) token = number()
    else if (substr(source, position, 4) == "true" || substr(source, position, 4) == "null") position += 4
    else if (substr(source, position, 5) == "false") position += 5
    else fail("Invalid JSON value.")
}
function object(depth, scope,    id, key, c, token) {
    if (depth > 64) fail("JSON nesting exceeds 64 levels.")
    id = ++object_count
    position++
    if (peek() == "}") { position++; return }
    while (1) {
        space(); key = string()
        if ((id SUBSEP key) in seen) fail("Duplicate JSON property.")
        seen[id SUBSEP key] = 1
        if (peek() != ":") fail("Expected a colon.")
        position++
        c = peek()
        if (scope == 0 && key == "umas") {
            if (c != "{") fail("umas must be an object.")
            object(depth + 1, 1)
        } else if (scope == 0 && (key == "stats" || key == "extStats" || key == "versions")) {
            if (c != "[") fail(key " must be an array.")
            byteArray(key, depth + 1)
        } else if (scope == 1 && (key == "cpuState" || key == "cpuExecVersion")) {
            if (c !~ /^[-0-9]$/) fail("umas." key " must be an integer.")
            token = number()
            if (token !~ /^-?(0|[1-9][0-9]*)$/) fail("umas." key " must be an integer.")
            scalars[key] = token
        } else if (scope == 1 && (key == "scanTime" || key == "unityProgram")) {
            if (c != "\"") fail("umas." key " must be a string.")
            scalars[key] = string()
        } else value(depth + 1)
        c = peek(); position++
        if (c == "}") return
        if (c != ",") fail("Expected a comma or closing brace.")
    }
}
{
    total_len += length($0) + 1
    if (total_len > 1048576) fail("JSON response exceeds 1 MiB.")
    chunk = chunk $0 "\n"
    if (++chunk_lines == 64) {
        chunks[++chunk_count] = chunk
        chunk = ""
        chunk_lines = 0
    }
}
END {
    if (invalid) exit 2
    if (chunk_lines > 0) chunks[++chunk_count] = chunk
    while (chunk_count > 1) {
        next_count = 0
        for (i = 1; i <= chunk_count; i += 2) {
            if (i + 1 <= chunk_count)
                chunks[++next_count] = chunks[i] chunks[i + 1]
            else
                chunks[++next_count] = chunks[i]
        }
        chunk_count = next_count
    }
    source = (chunk_count == 1) ? chunks[1] : ""
    position = 1
    if (peek() != "{") fail("Response must be a JSON object.")
    object(0, 0)
    space()
    if (position <= length(source)) fail("Unexpected data after the JSON object.")
    if (!("cpuState" in scalars) || !("scanTime" in scalars) ||
        !("unityProgram" in scalars) || !("cpuExecVersion" in scalars))
        fail("Missing a required umas field.")
    if (sizes["stats"] < 80 || sizes["extStats"] < 64 || sizes["versions"] < 6)
        fail("Missing or truncated stats, extStats, or versions array.")
    cpu = scalars["cpuExecVersion"]
    if (cpu !~ /^(0|[1-9][0-9]*)$/ || length(cpu) > 5 || cpu + 0 > 65535)
        fail("umas.cpuExecVersion must be between 0 and 65535.")
    cpu_hex = sprintf("%X", cpu + 0)
    if (cpu_hex ~ /[^0-9]/) fail("Unsupported CPU execution version encoding.")
    cpu_version = sprintf("%.2f", (cpu_hex + 0) / 100)
    module_version = sprintf("%d.%02X", bytes["versions", 4], bytes["versions", 5])
    ip = sprintf("%d.%d.%d.%d", bytes["stats", 79], bytes["stats", 78], bytes["stats", 77], bytes["stats", 76])
    gateway = sprintf("%d.%d.%d.%d", bytes["extStats", 60], bytes["extStats", 61], bytes["extStats", 62], bytes["extStats", 63])
    subnet = sprintf("%d.%d.%d.%d", bytes["extStats", 56], bytes["extStats", 57], bytes["extStats", 58], bytes["extStats", 59])
    mac = ""
    for (i = 4; i <= 9; i++) mac = mac (i == 4 ? "" : " ") sprintf("%02X", bytes["stats", i])
    state_code = scalars["cpuState"]
    states["0"] = "NOCONF"; states["1"] = "IDLE"; states["2"] = "STOP"
    states["3"] = "RUN"; states["4"] = "HALT"; states["5"] = "INIT"; states["6"] = "ERROR"
    state = (state_code in states) ? states[state_code] : "UNKNOWN"
    meanings["NOCONF"] = "未配置"; meanings["IDLE"] = "空闲"; meanings["STOP"] = "停止"
    meanings["RUN"] = "运行"; meanings["HALT"] = "停机"; meanings["INIT"] = "初始化"
    meanings["ERROR"] = "错误"; meanings["UNKNOWN"] = "未知状态"
    if (output_format == "json") {
        print "{"
        printf "  \"REQUEST_TIME\": %s,\n", jsonString(request_time)
        printf "  \"CPU_STATE\": %s,\n", jsonString(state)
        printf "  \"CPU_STATE_CODE\": %s,\n", state_code
        printf "  \"SCAN_TIME\": %s,\n", jsonString(scalars["scanTime"])
        printf "  \"UNITY_PROGRAM\": %s,\n", jsonString(scalars["unityProgram"])
        printf "  \"CPU_EXEC_VERSION\": %s,\n", jsonString(cpu_version)
        printf "  \"MODULE_EXEC_VERSION\": %s,\n", jsonString(module_version)
        printf "  \"IP_ADDRESS\": %s,\n", jsonString(ip)
        printf "  \"GATEWAY\": %s,\n", jsonString(gateway)
        printf "  \"SUBNET_MASK\": %s,\n", jsonString(subnet)
        printf "  \"MAC_ADDRESS\": %s\n", jsonString(mac)
        print "}"
    } else {
        product_ref = ""
        for (i = 6; i < 21 && bytes["extStats", i] > 0; i++)
            product_ref = product_ref sprintf("%c", bytes["extStats", i] + 0)
        title = "M580" (length(product_ref) ? " / " escaped(product_ref) : "")
        divider = "────────────────────────────────────────────────────"
        status_color = state == "RUN" ? "32" : ((state == "HALT" || state == "ERROR") ? "31" : "33")
        print paint(title, "1")
        printf "%s · 扫描时间 %s · IP %s\n", paint("● " state, status_color), display(scalars["scanTime"]), paint(ip, "36")
        print paint(divider, "90")
        printf "读取结果 %s · 请求时间 %s\n", paint(state == "UNKNOWN" ? "状态码未知" : "成功", state == "UNKNOWN" ? "33" : "32"), request_time
        print paint(divider, "90")
        print paint("CPU", "1;36")
        printf "状态       %s (%s · %s)\n", paint(state, status_color), meanings[state], state_code
        printf "扫描时间   %s\n", display(scalars["scanTime"])
        printf "Unity程序  %s\n\n", display(scalars["unityProgram"])
        print paint("网络 NETWORK", "1;36")
        printf "IP         %s\n网关       %s\n子网掩码   %s\nMAC        %s\n\n", paint(ip, "36"), paint(gateway, "36"), paint(subnet, "36"), mac
        print paint("版本 VERSION", "1;36")
        printf "CPU        %s\n模块       %s\n", cpu_version, module_version
    }
    if (state == "UNKNOWN") {
        print "ERROR: Unknown CPU state code." > "/dev/stderr"
        exit 3
    }
}
' "$body"
exit "$?"
