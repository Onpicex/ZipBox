#!/bin/bash
# 无网络门禁:扫描编译产物引用的外部符号。
# 出现真正的网络 API → 构建失败(硬要求:零联网)。
# 出现 dlopen/dlsym → 仅警告(Swift 运行时合法使用,但它能绕过静态扫描,留痕供人工复核)。
set -euo pipefail

BIN="${1:?用法: check-no-network.sh <二进制路径>}"

# 引用的未定义符号(来自系统框架的 API 调用)
SYMS=$(nm -u "$BIN" 2>/dev/null || true)

# 硬失败黑名单:真正的网络 API。
# 覆盖高层 URL/NW框架/CFNetwork、BSD socket、SecureTransport、
# Network.framework、CFStream、DNS 解析、可达性。
FAIL_PATTERN='URLSession|NSURLConnection|NSURLRequest|NWConnection|NWListener|nw_connection|nw_listener|nw_path|nw_endpoint|nw_resolver|nw_socket|CFSocket|CFStream|CFReadStream|CFWriteStream|CFHTTP|CFNetService|CFNetwork|_socket\b|_socketpair\b|_connect\b|_bind\b|_listen\b|_accept\b|_getaddrinfo|_gethostbyname|_getnameinfo|_sendto\b|_recvfrom\b|_send\b|_recv\b|_sendmsg\b|_recvmsg\b|_res_query|_res_search|res_9_|SSLCreateContext|SSLHandshake|SSLWrite|SSLRead|SCNetworkReachability|curl_easy'

# 警告黑名单:动态加载(静态扫描盲区)。
WARN_PATTERN='_dlopen\b|_dlsym\b'

HITS=$(echo "$SYMS" | grep -E "$FAIL_PATTERN" || true)
if [[ -n "$HITS" ]]; then
    echo "❌ 无网络门禁失败!二进制引用了网络 API:"
    echo "$HITS"
    exit 1
fi

WARN=$(echo "$SYMS" | grep -E "$WARN_PATTERN" || true)
if [[ -n "$WARN" ]]; then
    echo "⚠️  注意:$BIN 引用了动态加载符号(静态扫描无法跟踪其后续调用),已知 Swift 运行时合法使用;运行时由禁网沙箱兜底外挂进程:"
    echo "$WARN" | sed 's/^/    /'
fi
echo "✅ 无网络门禁通过:未引用任何网络 API ($BIN)"
