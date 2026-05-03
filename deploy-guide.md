# 部署全流程文档

从裸机到验证通过的完整指南。适用于 macOS + Apple Silicon 环境。

---

## 目录

1. [环境准备](#1-环境准备)
2. [启动容器运行时](#2-启动容器运行时)
3. [创建 K8s 集群](#3-创建-k8s-集群)
4. [部署 Ingress Controller](#4-部署-ingress-controller)
5. [部署应用](#5-部署应用)
6. [配置 Ingress](#6-配置-ingress)
7. [验证测试](#7-验证测试)

---

## 1. 环境准备

### 1.1 安装依赖

```bash
# 容器运行时（Colima + Docker CLI）
brew install docker colima

# K8s 工具
brew install kind kubernetes-cli
```

### 1.2 配置国内镜像（可选，国内网络需要）

由于 `registry.k8s.io` 和 `docker.io` 在国内访问受限，需要配置镜像源。

编辑 `~/.colima/default/colima.yaml`，修改以下两处：

**Docker 镜像源**（用于拉取 Docker Hub 镜像）：

```yaml
docker:
  registry-mirrors:
    - https://docker.m.daocloud.io
    - https://docker.nju.edu.cn
```

**DNS 配置**（可选，部分网络需要）：

```yaml
network:
  dns:
    - 8.8.8.8
    - 1.1.1.1
```

### 1.3 网络弹窗处理

首次启动 Colima 时，macOS 可能弹出"是否允许 limactl 接受传入网络连接"的提示。这是正常现象，选择**允许**以启用端口转发。

---

## 2. 启动容器运行时

```bash
# 启动 Colima（首次需下载 VM 镜像，约 1-2 分钟）
colima start

# 验证
docker info
```

预期输出：显示 Docker Engine 版本信息。

---

## 3. 创建 K8s 集群

### 3.1 集群配置

创建 `kind-config.yaml`：

```yaml
kind: Cluster
apiVersion: kind.x-k8s.io/v1alpha4
nodes:
  - role: control-plane
    kubeadmConfigPatches:
      - |
        kind: InitConfiguration
        nodeRegistration:
          kubeletExtraArgs:
            node-labels: "ingress-ready=true"
    extraPortMappings:
      - containerPort: 80
        hostPort: 80
        protocol: TCP
      - containerPort: 443
        hostPort: 443
        protocol: TCP
```

**字段说明：**

| 字段 | 作用 |
|---|---|
| `ingress-ready=true` | 节点标签，Ingress Controller 通过此标签确定部署到哪个节点 |
| `extraPortMappings` | 将宿主机 80/443 端口映射到 K8s 节点，使外部可以访问 Ingress |

### 3.2 创建集群

```bash
kind create cluster --name ingress-demo --config kind-config.yaml

# 设置 kubectl context
kubectl cluster-info --context kind-ingress-demo
```

---

## 4. 部署 Ingress Controller

kind 集群默认没有 Ingress Controller，需要手动部署 nginx-ingress。

### 4.1 标准部署（网络正常时）

```bash
kubectl apply -f https://raw.githubusercontent.com/kubernetes/ingress-nginx/main/deploy/static/provider/kind/deploy.yaml
```

### 4.2 国内网络替代方案

当 `registry.k8s.io` 被屏蔽时，通过阿里云镜像拉取并导入集群：

```bash
# 1. 从阿里云镜像拉取
docker pull registry.aliyuncs.com/google_containers/nginx-ingress-controller:v1.15.1
docker pull registry.aliyuncs.com/google_containers/kube-webhook-certgen:v1.6.9

# 2. 下载官方 manifest，替换镜像地址
curl -sL https://raw.githubusercontent.com/kubernetes/ingress-nginx/main/deploy/static/provider/kind/deploy.yaml \
  | sed 's|registry.k8s.io/ingress-nginx/controller:v1.15.1@sha256:[^ ]*|registry.aliyuncs.com/google_containers/nginx-ingress-controller:v1.15.1|g' \
  | sed 's|registry.k8s.io/ingress-nginx/kube-webhook-certgen:v1.6.9@sha256:[^ ]*|registry.aliyuncs.com/google_containers/kube-webhook-certgen:v1.6.9|g' \
  | sed 's|imagePullPolicy: Always|imagePullPolicy: IfNotPresent|g' \
  | kubectl apply -f -
```

如果 GitHub raw 也无法访问，可以改用 `kubectl apply -f deploy.yaml` 本地文件方式，或用代理下载。

### 4.3 验证 Ingress Controller

```bash
kubectl wait --namespace ingress-nginx \
  --for=condition=ready pod \
  --selector=app.kubernetes.io/component=controller \
  --timeout=120s

# 查看状态
kubectl get pods -n ingress-nginx
```

**常见问题：**

> **Pod 一直 ContainerCreating，Events 显示 `secret "ingress-nginx-admission" not found`**

Admission webhook 的证书 secret 未创建。手动创建：

```bash
openssl req -x509 -newkey rsa:4096 \
  -keyout /tmp/tls.key -out /tmp/tls.crt \
  -days 365 -nodes \
  -subj "/CN=ingress-nginx-admission"

kubectl create secret tls -n ingress-nginx \
  ingress-nginx-admission \
  --key=/tmp/tls.key --cert=/tmp/tls.crt
```

> **Admission webhook 导致 Ingress 创建失败，报 TLS 错误**

临时禁用 admission webhook（仅用于演示环境）：

```bash
kubectl delete validatingwebhookconfiguration ingress-nginx-admission
```

---

## 5. 部署应用

### 5.1 导入应用镜像

如果 Docker Hub 不可用，先拉取镜像并导入 kind 集群：

```bash
# 拉取（通过国内镜像源）
docker pull python:3.12-alpine

# 导入到 kind 节点
docker save python:3.12-alpine -o /tmp/python.tar
docker cp /tmp/python.tar ingress-demo-control-plane:/python.tar
docker exec ingress-demo-control-plane \
  ctr --namespace=k8s.io images import /python.tar
```

### 5.2 创建 Deployment

`01-deployment.yaml`：

```yaml
apiVersion: apps/v1
kind: Deployment
metadata:
  name: hello-world
  labels:
    app: hello-world
spec:
  replicas: 2              # 2 个副本，保证可用性
  selector:
    matchLabels:
      app: hello-world
  template:
    metadata:
      labels:
        app: hello-world
    spec:
      containers:
        - name: hello-world
          image: python:3.12-alpine
          imagePullPolicy: IfNotPresent
          command: ["/bin/sh", "-c"]
          args:
            - |
              echo "<h1>Hello World from Kubernetes!</h1>" > /tmp/index.html &&
              python3 -m http.server 80 --directory /tmp
          ports:
            - containerPort: 80
```

```bash
kubectl apply -f 01-deployment.yaml
```

**字段说明：**

| 字段 | 作用 |
|---|---|
| `replicas: 2` | 运行 2 个 Pod 副本，保证高可用 |
| `selector.matchLabels` | Deployment 通过该标签找到并管理 Pod |
| `imagePullPolicy: IfNotPresent` | 避免在没有网络的环境下重复拉取镜像 |
| `containerPort: 80` | 声明容器监听 80 端口 |

### 5.3 创建 Service

`02-service.yaml`：

```yaml
apiVersion: v1
kind: Service
metadata:
  name: hello-world
spec:
  type: ClusterIP          # 仅在集群内部可达
  ports:
    - port: 80             # Service 端口
      targetPort: 80       # 转发到容器的端口
      protocol: TCP
  selector:
    app: hello-world       # 选择带有该标签的 Pod
```

```bash
kubectl apply -f 02-service.yaml
```

**字段说明：**

| 字段 | 作用 |
|---|---|
| `type: ClusterIP` | 仅在集群内分配虚拟 IP，外部不可达 |
| `port / targetPort` | `port` 是 Service 端口，`targetPort` 是容器端口 |
| `selector` | 标签选择器，决定哪些 Pod 接收流量 |

### 5.4 验证 Service 连通性

```bash
kubectl run test-curl --image=python:3.12-alpine \
  --image-pull-policy=IfNotPresent --restart=Never --command -- \
  python3 -c "import urllib.request; r = urllib.request.urlopen('http://hello-world'); print(r.status, r.read().decode())"

kubectl logs test-curl
kubectl delete pod test-curl
```

预期输出：`200 <h1>Hello World from Kubernetes!</h1>`

---

## 6. 配置 Ingress

`03-ingress.yaml`：

```yaml
apiVersion: networking.k8s.io/v1
kind: Ingress
metadata:
  name: hello-world-ingress
  annotations:
    nginx.ingress.kubernetes.io/rewrite-target: /
spec:
  ingressClassName: nginx
  rules:
    - host: hello.localdev.com
      http:
        paths:
          - path: /
            pathType: Prefix
            backend:
              service:
                name: hello-world
                port:
                  number: 80
```

```bash
kubectl apply -f 03-ingress.yaml
```

**字段说明：**

| 字段 | 作用 |
|---|---|
| `ingressClassName: nginx` | 指定使用哪个 Ingress Controller（集群中可能有多个） |
| `rules[].host` | 域名匹配，只有该 Host 头的请求才会命中 |
| `path: /` | URL 路径匹配 |
| `pathType: Prefix` | 前缀匹配（`/` 匹配所有路径）。另一种是 `Exact`（精确匹配） |
| `backend.service` | 流量最终转发到的 Service |

---

## 7. 验证测试

### 7.1 域名路由测试

```bash
# 正确的域名 → 应返回 hello world
curl -H "Host: hello.localdev.com" http://localhost

# 错误的域名 → 应返回 404
curl -H "Host: other.com" http://localhost

# 无 Host 头 → 应返回 404
curl http://localhost
```

### 7.2 验证 Ingress 规则

```bash
kubectl get ingress hello-world-ingress -o wide
```

预期输出：`ADDRESS` 列为 `localhost`，`HOSTS` 列为 `hello.localdev.com`。

---

## 8. 资源管理与恢复

### 8.1 关停释放资源（下次还要用）

学习结束后，关掉 VM 释放 CPU 和内存，下次可快速恢复：

```bash
colima stop
```

这会把整个 Linux VM 关掉，释放约 **2GB 内存 + 2 CPU**。kind 集群数据保留在 VM 磁盘中，不会丢失。

### 8.2 一键恢复

```bash
bash resume.sh
```

或者手动分步执行：

```bash
# 1. 启动 VM
colima start

# 2. 重启 kind 控制节点
docker start ingress-demo-control-plane

# 3. 等待集群就绪
kubectl wait --for=condition=ready node ingress-demo-control-plane --timeout=60s
sleep 20

# 4. 验证
curl -H "Host: hello.localdev.com" http://localhost
```

恢复后所有 Pod 会自动重建，约 **1 分钟** 即可回到可用状态。

### 8.3 彻底清理（不再需要时）

```bash
# 删除集群（所有 K8s 资源自动清理）
kind delete cluster --name ingress-demo

# 停止并删除 Colima VM
colima stop
colima delete
```

## 排错指南

| 问题 | 原因 | 解决 |
|---|---|---|
| 镜像拉取超时 | 国内网络无法访问 Docker Hub / registry.k8s.io | 配置镜像源，预拉取后导入 kind |
| Ingress 404 | 域名不匹配 / Ingress Controller 未就绪 | 检查 Host 头和 `kubectl get ingress` |
| Pod CrashLoopBackOff | 启动命令错误 | `kubectl logs <pod-name>` 查看日志 |
| Ingress Controller 不启动 | admission secret 缺失 | 手动创建 TLS Secret |
