#!/bin/bash
# 一键恢复 Kubernetes Ingress Demo 环境
# 使用方式: bash resume.sh

set -e

echo "=== 启动 Colima（容器运行时）==="
colima start 2>/dev/null

echo "=== 恢复 kind 集群 ==="
docker start ingress-demo-control-plane 2>/dev/null

echo "=== 等待集群就绪（约 30 秒）==="
kubectl wait --for=condition=ready node ingress-demo-control-plane --timeout=60s >/dev/null 2>&1

echo "=== 等待所有 Pod 恢复 ==="
sleep 20

echo "=== 验证 Ingress ==="
echo "curl -H \"Host: hello.localdev.com\" http://localhost"
echo "----------------------------------------"
curl -s -H "Host: hello.localdev.com" http://localhost
echo ""
echo "=== 恢复完成 ==="
