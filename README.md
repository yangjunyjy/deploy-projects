# Deploy 部署项目仓库

国内版 `kubernetes@2.2.1-cn` 新增独立的 `precheck` 动作，适用于 Linux amd64 的 Kubernetes `v1.33.13` 和 `v1.32.13` 新集群。沿用 `2.2.0-cn` 的组件、国内下载地址、文件校验值、镜像摘要及安装流程。原版本仍可按原引用使用。

两个 Kubernetes 分支都已结束上游维护。请在选型时核对 [1.32](https://kubernetes.io/releases/1.32/) 和 [1.33](https://kubernetes.io/releases/1.33/) 的维护状态。

## 使用手册

| 你手头的任务 | 从这里开始 |
| --- | --- |
| 联网机打包、交付到内网、预检、正式部署与验收 | **[Kubernetes 离线部署全流程](.docs/kubernetes-offline.md)** |
| 查命令用途、关键参数、示例及操作影响 | **[Deploy CLI 全部命令解读](.docs/cli/README.md)** |
| 内网查命令、参数与原始帮助 | **[单文件离线手册](.docs/deploy-1.0.2-handbook.html)**，在 GitHub 文件页选择 `Download raw file`，保存后用浏览器打开 |
| 只想先检查服务器，还没准备 Kubernetes 制品 | [单独执行安装前检查](#安装前检查) |

完整交付顺序如下。已有离线包时，从内网控制机一行开始。

```text
联网机器    repo update → artifact generate → artifact export → artifact verify
                            ↓ 拷贝 CLI、离线包和校验文件
内网控制机  验包 → init → 修改配置和清单 → run precheck → plan → apply → status
```

从完整包执行 `deploy init 包路径 -o lab` 会导入项目和制品，**无需再执行 `project install`、`project init` 或 `artifact import`**。

## 登记或更新仓库

以下命令使用 `deploy` 表示本机 CLI。首次使用时，登记提供 [index.yaml](index.yaml) 的根地址。

```sh
deploy repo add team https://raw.githubusercontent.com/yangjunyjy/deploy-projects/main
```

已经登记过该地址时，直接更新本机索引并查看项目。

```sh
deploy repo update team
deploy project search kubernetes --repo team
```

## 安装前检查

下面是**仅预检**的独立流程，适合还没有完整离线包、希望提前检查机器的场景。只需在能连接节点的控制机上获取项目定义。已从离线包初始化环境时，请直接用[环境目录执行预检](.docs/kubernetes-offline.md#8-先校验文件再执行节点预检)。

```sh
deploy project install kubernetes@2.2.1-cn --repo team
deploy project init kubernetes@2.2.1-cn --version v1.33.13 -o lab-precheck
```

运行前先编辑 [inventory.yaml](kubernetes/2.2.1-cn/inventory/example.yaml) 和 [config.yaml](kubernetes/2.2.1-cn/defaults/standard.yaml) 对应的本地文件。

1. 在 `lab-precheck/inventory.yaml` 中填写实际 SSH 用户、主机 IPv4 和分组，替换示例地址。单控制面与 etcd 都使用 `master01`，另设至少一台工作节点。每个别名应与目标机的 `hostname -s` 一致。
2. 在 `lab-precheck/config.yaml` 中核对版本、网段和运行时模式。默认托管仓库要求 `registry.address` 使用控制面实际 IPv4 加 `:5000/k8s`，并设置 `publish: true`。已有仓库按实际镜像前缀填写，地址中不要写协议或凭据。
3. 核实 SSH 主机密钥并将其登记到控制机的 `known_hosts`。部署账户需能免交互提权。推荐 SSH 密钥登录，使用密码等敏感输入时 CLI 会隐藏终端及日志中的报告明细。

```sh
deploy run precheck --project kubernetes@2.2.1-cn \
  -c lab-precheck/config.yaml -i lab-precheck/inventory.yaml
```

查看全部节点时不要加 `--limit`。只复查一台可追加 `--limit worker01`。可用 `--log-file precheck.jsonl` 保留执行记录。`--plan` 只显示计划，`--check` 会跳过命令执行，两者都无法取得真实检查结果。

### 如何读报告

每台可连接的节点会列出逐项结果与汇总。以下为节选。

```text
worker01 (192.0.2.11) · Kubernetes v1.33.13 · 新装预检
  [PASS] cgroup v2（cpu cpuset memory pids）
  [WARN] CPU 4 核，内存 1900 MiB，建议每台至少 2 GiB
  [FAIL] 内核 4.18.0 不满足 Calico 3.31 的 5.10+ 基线，请升级后重启或更换系统
  汇总  通过 16  警告 1  失败 1
```

仅有 `PASS` 和 `WARN` 时返回 0。任一节点出现 `FAIL`、连接或执行错误时返回非零状态。按提示修复后重新运行。该动作通过 SSH 在节点本机读取状态，不上传脚本、不安装软件、不修改配置、不启动服务。它只适用于新装前检查，安装、扩容和升级不会自动调用该动作。

### 系统依赖与检查范围

| 项目 | 要求与处理 |
| --- | --- |
| 主机 | Linux x86_64、glibc、systemd、Bash、关闭 Swap。内核按 [Calico 3.31](https://docs.tigera.io/calico/3.31/getting-started/kubernetes/requirements) 要求至少 5.10，推荐 cgroup v2。 |
| 资源 | 控制面至少 2 核、1700 MiB，建议每台至少 2 GiB。检查临时目录、组件与仓库分区，剩余不足 20 GiB 时提示评估容量。该值是提醒阈值。 |
| 内核与网络 | 检查 overlay、br_netfilter、vxlan、nf_conntrack、ip_set、BPF 目录及 cgroup。检查 Pod、Service 和本机全局 IPv4 网段是否重叠、所需 TCP 端口是否占用。 |
| 基础命令 | Bash、GNU coreutils、hostname、grep、awk、sed、cmp、tar、gzip、systemctl、mount、nsenter、modprobe、sysctl、curl、openssl。Kubernetes 1.33 还检查 losetup、cp。 |
| 网络命令 | ip、tc、iptables、conntrack。ss 用于检查本机监听端口。缺少命令时核对发行版软件包及提权后的 PATH。 |
| 自建仓库 | 控制面需有 useradd、id、chgrp。检查 OpenSSL 的 req -addext、verify -verify_ip 及 [curl 的 --retry-connrefused](https://curl.se/docs/optionsall.html)（7.52.0 起）。 |
| 运行时 | 托管模式检查已有 containerd、ctr、runc 和配置冲突。复用模式核对服务、标准 socket、ctr 1.7.x、runc、CRI 插件、systemd cgroup、证书目录和 pause 镜像配置。 |
| 旧数据 | 检测到已有集群、etcd 或网络配置时请核实节点用途，不要直接删除。 |

查找缺失命令时可参考下表，具体包名以目标发行版为准。操作系统依赖需要另行准备。

| 命令 | Ubuntu / Debian 常用包 | Rocky Linux / AlmaLinux 常用包 |
| --- | --- | --- |
| ip、ss、tc | iproute2 | iproute、iproute-tc |
| conntrack、iptables | conntrack、iptables | conntrack-tools、iptables 或 iptables-nft |
| losetup、nsenter、mount | mount、util-linux | util-linux、util-linux-core |
| modprobe、sysctl | kmod、procps | kmod、procps-ng |
| useradd、cmp | passwd、diffutils | shadow-utils、diffutils |

预检不探测跨机网络，也不会实际加载模块或拉取镜像。还需核实节点时间同步、SSH 与防火墙规则，允许所有节点访问控制面的 TCP 6443 和自建仓库 TCP 5000、控制面访问各节点 TCP 10250、节点间双向 UDP 4789。自建仓库写入端仅监听 `127.0.0.1:5001`。部署前另行确认外部仓库的 TLS、认证与镜像权限。

## 下载国内版制品

选择目标版本并生成完整离线包。需要 Kubernetes 1.32 时，将第一行改成 `version=v1.32.13`。

```sh
version=v1.33.13
bundle="kubernetes-${version}-linux-amd64-cn.tar.gz"
deploy artifact export kubernetes@2.2.1-cn --repo team \
  --version "$version" --platform linux/amd64 -o "$bundle" &&
  deploy artifact verify "$bundle" --list
```

每个版本包含 8 个文件和 10 个容器镜像。若需先查看下载地址，可改用下面的流程。旧清单与旧离线包仍绑定原项目。需要将新动作一起打入离线包时，请用新版本生成清单并选择未占用的输出路径。

```sh
deploy artifact generate kubernetes@2.2.1-cn --repo team \
  --version v1.33.13 --platform linux/amd64 -o manifest-cn.yaml
deploy artifact export -f manifest-cn.yaml -o kubernetes-v1.33.13-linux-amd64-cn.tar.gz
deploy artifact verify kubernetes-v1.33.13-linux-amd64-cn.tar.gz --list
```

## 国内版下载来源

| 制品 | 来源 |
| --- | --- |
| kubeadm、kubectl、kubelet | KubeKey 青云镜像 |
| containerd、runc、Distribution、CNI plugins | [DaoCloud 文件镜像](https://github.com/DaoCloud/public-binary-files-mirror) |
| Calico 清单 | [Gitee 镜像](https://gitee.com/mirrors/calico/raw/v3.31.7/manifests/calico.yaml) |
| Calico 的三个镜像 | [DaoCloud 容器镜像](https://github.com/DaoCloud/public-image-mirror) |
| Kubernetes 核心镜像、etcd、CoreDNS、pause | 阿里云 |

公共下载服务可能限流或跳转到其他域名。项目索引与项目文件仍由 GitHub Raw 提供。若联网机无法访问 GitHub Raw，可将本仓库复制到该机器，用 `deploy repo add localteam /opt/deploy-projects` 登记实际目录，并在上面的命令中使用 `--repo localteam`。
