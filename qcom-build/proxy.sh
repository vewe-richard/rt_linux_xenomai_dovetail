#!/bin/bash

# 代理端口
PROXY_PORT="${PROXY_PORT:-12334}"

# 自动检测代理地址：Docker 容器中用宿主机 IP，宿主机用 127.0.0.1
if [ -f /.dockerenv ] || grep -q docker /proc/1/cgroup 2>/dev/null; then
    # 容器内：取 Docker 网关或通过路由找宿主机 IP
    PROXY_HOST=$(ip route | awk '/^default/ {print $3}')
    [ -z "$PROXY_HOST" ] && PROXY_HOST="host.docker.internal"
else
    PROXY_HOST="${PROXY_HOST:-127.0.0.1}"
fi

export http_proxy="http://${PROXY_HOST}:${PROXY_PORT}"
export https_proxy="http://${PROXY_HOST}:${PROXY_PORT}"
export HTTP_PROXY="http://${PROXY_HOST}:${PROXY_PORT}"
export HTTPS_PROXY="http://${PROXY_HOST}:${PROXY_PORT}"

