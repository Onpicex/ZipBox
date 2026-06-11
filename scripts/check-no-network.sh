#!/bin/bash
# 无网络门禁:扫描编译产物引用的外部符号,出现任何网络 API 即构建失败。
# ZipBox 的硬性安全要求:零联网。
set -euo pipefail

BIN="${1:?用法: check-no-network.sh <二进制路径>}"

# 我们代码引用的未定义符号(来自系统框架的 API 调用)
SYMS=$(nm -u "$BIN" 2>/dev/null || true)

# 网络相关 API 黑名单:URLSession / NW框架 / CFNetwork / BSD socket
PATTERN='URLSession|NSURLConnection|NSURLRequest|NWConnection|NWListener|nw_connection|nw_listener|CFSocket|CFStreamCreatePairWithSocket|CFHTTP|CFNetService|_socket\b|_connect\b|_bind\b|_listen\b|_accept\b|_getaddrinfo|_gethostbyname|_sendto\b|_recvfrom\b|curl_easy'

HITS=$(echo "$SYMS" | grep -E "$PATTERN" || true)

if [[ -n "$HITS" ]]; then
    echo "❌ 无网络门禁失败!二进制引用了网络 API:"
    echo "$HITS"
    exit 1
fi
echo "✅ 无网络门禁通过:二进制未引用任何网络 API ($BIN)"
