# Kubernetes Ingress Demo

一个从零开始的 Kubernetes Ingress 入门演示，包含完整的应用部署、Ingress 配置和逐字段解析。

## 目录结构

```
k8s-ingress-demo/
├── README.md                  # 本文件
├── 01-deployment.yaml         # hello-world 应用 Deployment
├── 02-service.yaml            # 内部 Service
├── 03-ingress.yaml            # Ingress 规则（核心）
├── deploy-guide.md            # 完整部署流程文档
└── resume.sh                  # 一键恢复脚本（关停后快速恢复环境）
```

## 架构概览

```
客户端
  │  curl -H "Host: hello.localdev.com" http://<IP>
  ▼
Ingress Controller (nginx)   ← 七层路由：按域名 + 路径分发
  │
  ▼
Service (ClusterIP)          ← 四层转发，负载均衡
  │
  ▼
Pod (hello-world x2)         ← 实际运行应用
```

## 核心概念

| 概念 | 作用 |
|---|---|
| **Ingress** | 七层（HTTP/HTTPS）入口网关，按域名/路径路由流量 |
| **Ingress Controller** | 真正处理流量的组件（如 nginx），Ingress 只是规则声明 |
| **Service** | 四层（TCP）负载均衡，将流量转发到 Pod |
| **Deployment** | 声明 Pod 的期望状态（副本数、镜像等） |

## 快速部署

前提：Kubernetes 集群 + Ingress Controller。参见 [deploy-guide.md](deploy-guide.md) 获取完整流程。

```bash
kubectl apply -f 01-deployment.yaml
kubectl apply -f 02-service.yaml
kubectl apply -f 03-ingress.yaml
```

## 验证

```bash
# 正确的域名
curl -H "Host: hello.localdev.com" http://localhost

# 错误的域名（应返回 404）
curl -H "Host: other.com" http://localhost
```
