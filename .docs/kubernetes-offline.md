# 从联网打包到内网部署 Kubernetes

[仓库首页](../README.md) · [全部 CLI 命令](cli/README.md) · [节点依赖表](../README.md#系统依赖与检查范围)

这份手册面向**新建集群**。用联网机器生成一个完整离线包，在内网控制机上通过 SSH 部署到一台控制面和两台工作节点。默认在控制面自建内网镜像仓库。已有集群请先查 [实例和版本变更](cli/environment.md#版本变更)，不要重复初始化。

| 在哪里操作 | 要做什么 | 完成后应该看到 |
| --- | --- | --- |
| [联网机器](#一联网机器) | 更新仓库 → 生成清单 → 导出 → 验包 | 18 项制品，完整的 `.tar.gz` 和整包校验值 |
| [交付介质](#二拷贝到内网) | 传送 CLI、离线包与校验文件 | 内网机器可独立核对文件 |
| [内网控制机](#三内网控制机) | 验包 → 初始化 → 修改两份 YAML → 预检 | 所有新装节点均无失败项 |
| [内网控制机](#四部署与验收) | 核对计划 → 执行部署 → 巡检 | 节点 Ready、组件就绪、再次规划无待执行变更 |

**全程无需单独执行 `project install`。** `artifact export` 会将项目一并打包，`deploy init 离线包 -o lab` 会校验、导入并生成环境。只想检查机器、暂时不打包时，才需要考虑[单独获取项目的短流程](../README.md#安装前检查)。

本文使用 Linux amd64 程序 `./deploy_amd64_1.0.2`，部署项目 `kubernetes@2.2.1-cn` 和产品 `v1.33.13`。另一个可用产品版本为 `v1.32.13`。两条 Kubernetes 分支已结束上游维护，请在选型时查阅 [1.32](https://kubernetes.io/releases/1.32/) 和 [1.33](https://kubernetes.io/releases/1.33/) 的维护状态。单控制面及同机仓库都存在单点故障风险。

## 一、联网机器

在一个空的交付目录中放好可执行的 CLI。下面各步在同一目录操作，任何一步报错都先停下排查。命令中的 `team` 是本机的仓库别名。

### 1. 查看并更新仓库

```sh
./deploy_amd64_1.0.2 version
./deploy_amd64_1.0.2 repo list
```

第一次使用且还没有 `team` 时，执行一次登记。同名别名已经指向该地址时直接跳到更新。

```sh
./deploy_amd64_1.0.2 repo add team https://raw.githubusercontent.com/yangjunyjy/deploy-projects/main
```

```sh
./deploy_amd64_1.0.2 repo update team
./deploy_amd64_1.0.2 project search kubernetes --repo team
./deploy_amd64_1.0.2 project inspect kubernetes@2.2.1-cn --repo team
```

确认能找到 `2.2.1-cn` 和动作 `precheck`。国内版的制品使用国内镜像源，项目索引和脚本仍由 GitHub Raw 提供。联网机已有仓库副本时可用 `repo add localteam /opt/deploy-projects` 登记本地根目录，并将上面及下一步的 `team` 换成 `localteam`。

### 2. 生成并核对清单

```sh
./deploy_amd64_1.0.2 artifact generate kubernetes@2.2.1-cn \
  --repo team --version v1.33.13 \
  --platform linux/amd64 -o manifest.yaml
```

检查 `manifest.yaml` 中的 `spec.project`、`spec.projectDigest`、`spec.version`、`spec.platforms` 和各制品来源。这里的 `@2.2.1-cn` 决定安装脚本和动作，`--version v1.33.13` 决定 Kubernetes 版本。需要 `v1.32.13` 时，在本步选择它，并相应替换后文的包名与配置版本。

已有 `2.2.0-cn` 的清单仍然绑定旧项目。请保留原文件，另起交付目录或指定新的清单名，并在导出时使用同名文件。

### 3. 导出完整离线包

```sh
./deploy_amd64_1.0.2 artifact export \
  -f manifest.yaml \
  -o kubernetes-v1.33.13-linux-amd64-cn.tar.gz
```

`-f` 已经确定项目和平台，不再传项目名、`--repo` 或 `--version`。原版程序在下载或压缩期间可能长时间没有输出。等命令正常退出并返回 `project`、`project_digest`、`lock_digest` 等信息后再验包。全程无需本机启动 Docker，也无需提前连接内网节点。

### 4. 校验并记录交付文件

```sh
./deploy_amd64_1.0.2 artifact verify kubernetes-v1.33.13-linux-amd64-cn.tar.gz --list
```

核对返回的项目 `name: kubernetes` 和 `version: 2.2.1-cn`、锁摘要、Kubernetes 二进制版本及 `linux/amd64` 平台。`artifacts` 应有 **8 个文件类制品和 10 个镜像**。`files` 还包括剧本等项目文件，不能用它的行数代替制品数。

在验包成功后生成整包及 CLI 的校验记录。

```sh
sha256sum deploy_amd64_1.0.2 kubernetes-v1.33.13-linux-amd64-cn.tar.gz > SHA256SUMS
```

## 二、拷贝到内网

用认可的传输方式将以下文件放进内网控制机同一目录，例如 `/opt/deploy-offline`。内网控制机运行 Deploy，`master01` 运行 Kubernetes 控制面，两者职责不同。

```text
/opt/deploy-offline/
├── deploy_amd64_1.0.2
├── kubernetes-v1.33.13-linux-amd64-cn.tar.gz
└── SHA256SUMS
```

通过可信渠道核对原始摘要，避免包和校验文件一起被替换。`manifest.yaml` 可留在联网机归档。无需把联网机的仓库配置、令牌、缓存目录带进内网，也不用在每台工作节点上解压离线包。

**操作系统依赖要另行准备。** 本包带 Kubernetes、containerd、runc、CNI 和相关镜像。内核、SSH、sudo、conntrack 等系统组件需通过系统镜像或内网软件源提供。见[命令与软件包对照表](../README.md#系统依赖与检查范围)。

## 三、内网控制机

### 5. 核对文件并初始化环境

后续都在内网控制机执行。使用同一账户和同一 `DEPLOY_HOME`，确保生成的环境、制品缓存和操作记录能互相对应。

```sh
cd /opt/deploy-offline
sha256sum -c SHA256SUMS
```

确认两个文件均为 `OK` 后继续。传输过程中丢失执行权限时先执行 `chmod u+x ./deploy_amd64_1.0.2`。

```sh
./deploy_amd64_1.0.2 artifact verify kubernetes-v1.33.13-linux-amd64-cn.tar.gz --list
./deploy_amd64_1.0.2 init kubernetes-v1.33.13-linux-amd64-cn.tar.gz -o lab
```

`lab` 必须是新目录。包已固定项目和产品版本，初始化时省略 `--repo`、`--version`。看到“已初始化环境 lab”和制品锁后，应得到 `lab/config.yaml` 和 `lab/inventory.yaml`。无需再执行 `artifact import` 或 `project init`。

### 6. 修改主机清单

在 `lab/inventory.yaml` 中填写真实地址、SSH 登录用户及控制机私钥路径。示例地址必须替换。每台机器的 `hostname -s` 要等于对应别名，控制面和 etcd 都只使用 `master01`。如果只有一个工作节点，同时删除 `hosts` 和 `workers` 里的 `worker02`。

```yaml
defaults:
  connection: ssh
  user: deployer
  port: 22
  key_file: /home/deployer/.ssh/id_ed25519

hosts:
  master01: 192.0.2.10
  worker01: 192.0.2.11
  worker02: 192.0.2.12

groups:
  control_plane: [master01]
  workers: [worker01, worker02]
  etcd: [master01]
```

控制机应已通过可信渠道核实各节点的 SSH 主机密钥，并登记在运行账户的 `known_hosts` 中。登录账户要能免交互提权。建议用 SSH 密钥，CLI 遇到密码等敏感输入时会隐藏报告明细。

### 7. 修改环境配置

打开 `lab/config.yaml`。**保留生成的 `apiVersion`、`kind` 和整个 `metadata`，尤其是 `name`、`project` 和 `lock`。** 以下只展示需要调整的 `spec` 部分。不要用 `project init` 生成的平铺配置覆盖这里的环境文件。

```yaml
spec:
  cluster:
    name: lab
    version: v1.33.13
  network:
    plugin: calico
    podCIDR: 10.244.0.0/16
    serviceCIDR: 10.96.0.0/12
  runtime:
    mode: managed
  registry:
    mode: managed
    address: "192.0.2.10:5000/k8s"
    publish: true
```

- `cluster.version` 与离线包保持一致。Pod、Service、节点及现有业务网段要互相避开。
- `runtime.mode: managed` 适用于干净的新节点。已有 containerd、ctr、runc 或数据目录可能阻止托管安装，先确认用途与兼容性，勿直接删除。
- 自建仓库的 `address` 必须是清单中 `master01` 的实际 IPv4 加 `:5000/k8s`。不写 `https://`。若改用已有仓库，需另行确认镜像命名空间、TLS 信任与推拉权限。
- 核对节点时间同步和[网络要求](../README.md#系统依赖与检查范围)。控制机需能通过 SSH 访问节点，节点需能访问控制面 TCP 6443 和自建仓库 TCP 5000，控制面需能访问节点 TCP 10250，节点之间需允许双向 UDP 4789。

### 8. 先校验文件，再执行节点预检

```sh
./deploy_amd64_1.0.2 project validate kubernetes@2.2.1-cn \
  -c lab/config.yaml -i lab/inventory.yaml
```

文件校验通过后，执行下面的命令连接清单内的控制面及工作节点。

```sh
./deploy_amd64_1.0.2 run precheck \
  --project kubernetes@2.2.1-cn \
  -c lab/config.yaml -i lab/inventory.yaml
```

**本步不要追加 `--check` 或 `--plan`。** 它们都不会运行节点检查脚本。每台节点会输出内核、工具、资源、端口占用和安装冲突等检查结果。系统依赖、阈值及修复方向见[预检说明](../README.md#如何读报告)。

| 结果 | 下一步 |
| --- | --- |
| `PASS` | 本项通过 |
| `WARN` | 评估容量等风险，只有警告时命令仍返回 0 |
| `FAIL`、SSH 失败、提权失败或没有完整报告 | 停止部署。修复后重新检查全部节点，确认退出码为 0 |

预检针对新装环境，不修改节点配置。它不会实际加载模块、拉取镜像或验证跨机通信。**当前版本的 `apply` 不会自动运行这项独立预检**，请在本步确认全部目标都有结果。

## 四、部署与验收

### 9. 预览部署计划

```sh
./deploy_amd64_1.0.2 plan lab
```

新环境应看到 `实例 lab`、`项目 kubernetes@2.2.1-cn`、`create -> install`。核对目标主机、制品锁和计划摘要。若已有集群却出现首次创建，或计划中出现意外的增删节点，先找回正确的实例与环境目录，不要提交。

### 10. 正式部署

**从这里开始会实际修改目标节点。** 按终端提示确认范围。保留当前目录和控制机的部署数据，避免部署过程中切换账户或重复提交。

```sh
./deploy_amd64_1.0.2 apply lab
```

如果希望严格锁定审核过的计划，可把上面的命令换成 `./deploy_amd64_1.0.2 apply lab --expect-plan PLAN_DIGEST`，将占位符替换为刚才的完整计划摘要。两种方式只执行一种。计划变化时先复核差异。

默认流程准备运行时与自建仓库，发布并拉取镜像，初始化控制面并应用 Calico，随后逐台加入工作节点。命令失败时现场可能已部分改变，先查[中断处理](#出现问题时)。

### 11. 巡检与交接

```sh
./deploy_amd64_1.0.2 status lab
./deploy_amd64_1.0.2 plan lab
./deploy_amd64_1.0.2 instance history lab
```

确认 API 可用、节点数量正确、所有节点 `Ready`、内网 IP 和版本与清单一致、Calico 正常，安装过程中的 CoreDNS 检查通过。再次规划应没有待执行变更。交接时保留环境目录、控制机部署记录与缓存、原始离线包及可信摘要。已有环境不要用新装预检代替巡检。

## 出现问题时

| 现象 | 优先检查 |
| --- | --- |
| `PROJECT_REPOSITORY_UNAVAILABLE` | 在联网机确认 `https://raw.githubusercontent.com/yangjunyjy/deploy-projects/main/index.yaml` 可读取，检查 CLI 进程的代理、DNS、CA 与仓库根地址。网页能打开不代表该进程能读 Raw。 |
| `OUTPUT_EXISTS` 或环境目录已存在 | 使用新文件名或目录，保留旧包与已有部署记录。 |
| 导出长时间没有输出 | 确认进程是否仍在运行，检查下载来源与可用磁盘空间。退出后以返回结果和验包结果为准。 |
| 找不到 `precheck` | 核对 `config.yaml` 的 `metadata.project` 和包内项目版本。旧包不会随 `repo update` 自动改变。 |
| 找不到制品或出现多把锁 | 核对控制机账户、`DEPLOY_HOME` 和 `metadata.lock`。用 `artifact list` 查锁，用 `artifact verify-cache kubernetes@2.2.1-cn --lock LOCK_DIGEST` 验证对应缓存。 |
| 安装中断 | 先运行 `instance show lab` 和 `instance history lab`，核对具体失败节点与已完成的动作。确认存在可恢复批次后按 [resume 的适用条件](cli/environment.md#deploy-resume) 预览。不要直接清空 etcd 或容器数据。 |

**三个摘要各有用途。** `SHA256SUMS` 用于核对传输文件，`metadata.lock` 选择项目的制品集合，`plan` 输出的摘要用于核对部署计划。它们不能互换。
