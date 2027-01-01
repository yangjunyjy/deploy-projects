# Deploy CLI 全部命令解读

[仓库首页](../../README.md) · [从联网打包到内网部署 Kubernetes](../kubernetes-offline.md)

按 Linux amd64 精简版文件 `deploy_amd64_1.0.2` 的实际帮助整理，共 **24 个顶层命令**。连同各级子命令共 129 个公开入口，含只用于分组的父命令。下方每个命令都可以点进对应的用途、参数、示例和注意事项。

示例里的 `deploy` 代表你的程序。若它位于当前目录，将命令开头的 `deploy` 替换为 `./deploy_amd64_1.0.2`。尖括号中的说明、大写占位符和演示路径需替换成现场值。示例按用途选用，尤其不要把升级、缩容、接管、恢复等章节当成连续执行的脚本。

```sh
./deploy_amd64_1.0.2 version
./deploy_amd64_1.0.2 --help
./deploy_amd64_1.0.2 artifact export --help
```

本次核对的文件自报 `v0.1.0-dev`，具体构建提供哪些命令以所在机器的 `--help` 为准。这里覆盖 CLI 和 TUI 精简版的公开入口。完整版专有的后台服务和内部调度入口不属于这份清单。

## 按任务选入口

| 我想做什么 | 建议顺序 |
| --- | --- |
| 交付一个 K8s 离线包 | [仓库与制品](delivery.md) · `repo update` → `artifact generate` → `artifact export` → `artifact verify` |
| 刚收到完整包，准备正式安装 | [离线部署](../kubernetes-offline.md) · `init` → 修改 YAML → `project validate` → `run precheck` → `plan` → `apply` → `status` |
| 只检查机器，不下载镜像 | [独立预检](../../README.md#安装前检查) · `project install` → `project init` → 修改 YAML → `run precheck` |
| 核对部署、备份和升级记录 | [环境与实例](environment.md) · `instance show`、`instance history`、`backup list` |
| 执行我的 YAML 剧本 | [独立剧本](extensions.md#deploy-playbook-run) · `playbook run -f site.yaml -i inventory.yaml --plan` |
| 通过长期运行的控制节点管理 Agent | [控制端与远程任务](cluster.md) · `cluster controller`、`cluster agent`、`cluster jobs` |
| 查版本、生成补全、保护服务配置 | [工具与帮助](tools.md) · `version`、`help`、`completion`、`config` |

## 容易混淆的命令

| 选择 | 区别 |
| --- | --- |
| `project install`、`artifact import`、`apply` | 分别把项目装到控制机、把完整包导入控制机、根据环境差异修改目标节点。 |
| `project init`、`init 包名 -o lab` | 前者生成项目模板，后者导入包、记录制品锁并生成完整环境。两种配置的顶层结构不同。 |
| `project validate`、`run precheck`、`plan` | 分别校验本地文件、通过 SSH 检查新装节点、预览部署差异。普通 `plan` 不执行节点检查。 |
| `run precheck`、`cluster agent precheck` | 前者由 Kubernetes 项目提供，后者检查 Agent 接入条件。直接用 SSH 部署 Kubernetes 无需安装 Agent。 |
| `artifact verify`、`artifact verify-cache` | 前者查指定归档，后者查已导入控制机的锁和缓存。 |
| `-f` | 在 `artifact export` 中指下载清单，在 `playbook run` 中指剧本，在 `plan` 或 `apply` 中兼容环境目录。`run` 使用 `-c` 和 `-i`。 |

## 完整命令索引

每行按功能分组。右侧命令使用对应的完整路径。例如点击 `artifact export` 即可查看 `deploy artifact export` 的示例。

### [仓库、项目与制品](delivery.md)

| 用途 | 命令 |
| --- | --- |
| 管理项目来源 | [`repo`](delivery.md#deploy-repo) · [`repo add`](delivery.md#deploy-repo-add) · [`repo list`](delivery.md#deploy-repo-list) · [`repo use`](delivery.md#deploy-repo-use) · [`repo update`](delivery.md#deploy-repo-update) |
| ↳ | [`repo remove`](delivery.md#deploy-repo-remove) · [`repo index`](delivery.md#deploy-repo-index) |
| 选择并校验项目 | [`project`](delivery.md#deploy-project) · [`project search`](delivery.md#deploy-project-search) · [`project inspect`](delivery.md#deploy-project-inspect) · [`project install`](delivery.md#deploy-project-install) · [`project list`](delivery.md#deploy-project-list) |
| ↳ | [`project init`](delivery.md#deploy-project-init) · [`project validate`](delivery.md#deploy-project-validate) · [`project path`](delivery.md#deploy-project-path) |
| 从清单到离线包 | [`artifact`](delivery.md#deploy-artifact) · [`artifact generate`](delivery.md#deploy-artifact-generate) · [`artifact fetch`](delivery.md#deploy-artifact-fetch) · [`artifact export`](delivery.md#deploy-artifact-export) · [`artifact verify`](delivery.md#deploy-artifact-verify) |
| ↳ | [`artifact import`](delivery.md#deploy-artifact-import) · [`artifact list`](delivery.md#deploy-artifact-list) · [`artifact verify-cache`](delivery.md#deploy-artifact-verify-cache) · [`artifact export-path`](delivery.md#deploy-artifact-export-path) |

### [环境、部署与实例](environment.md)

| 用途 | 命令 |
| --- | --- |
| 建立环境与执行动作 | [`init`](environment.md#deploy-init) · [`run`](environment.md#deploy-run) · [`plan`](environment.md#deploy-plan) · [`apply`](environment.md#deploy-apply) · [`status`](environment.md#deploy-status) |
| ↳ | [`tui`](environment.md#deploy-tui) |
| 版本变更 | [`env`](environment.md#deploy-env) · [`env upgrade`](environment.md#deploy-env-upgrade) · [`env downgrade`](environment.md#deploy-env-downgrade) |
| 备份与故障恢复 | [`backup`](environment.md#deploy-backup) · [`backup create`](environment.md#deploy-backup-create) · [`backup list`](environment.md#deploy-backup-list) · [`resume`](environment.md#deploy-resume) · [`rollback`](environment.md#deploy-rollback) |
| 实例记录与人工核实 | [`instance`](environment.md#deploy-instance) · [`instance list`](environment.md#deploy-instance-list) · [`instance show`](environment.md#deploy-instance-show) · [`instance history`](environment.md#deploy-instance-history) · [`instance create`](environment.md#deploy-instance-create) |
| ↳ | [`instance update`](environment.md#deploy-instance-update) · [`instance resolve`](environment.md#deploy-instance-resolve) · [`instance adopt`](environment.md#deploy-instance-adopt) |

### [集合、Kubernetes 回执与剧本](extensions.md)

| 用途 | 命令 |
| --- | --- |
| 集合的本地打包与离线安装 | [`collection`](extensions.md#deploy-collection) · [`collection init`](extensions.md#deploy-collection-init) · [`collection build`](extensions.md#deploy-collection-build) · [`collection download`](extensions.md#deploy-collection-download) · [`collection install`](extensions.md#deploy-collection-install) |
| ↳ | [`collection list`](extensions.md#deploy-collection-list) · [`collection verify`](extensions.md#deploy-collection-verify) · [`collection publish`](extensions.md#deploy-collection-publish) |
| Galaxy 兼容命令与联网取包 | [`galaxy`](extensions.md#deploy-galaxy) · [`galaxy collection`](extensions.md#deploy-galaxy-collection) · [`galaxy collection init`](extensions.md#deploy-galaxy-collection-init) · [`galaxy collection build`](extensions.md#deploy-galaxy-collection-build) · [`galaxy collection download`](extensions.md#deploy-galaxy-collection-download) |
| ↳ | [`galaxy collection install`](extensions.md#deploy-galaxy-collection-install) · [`galaxy collection list`](extensions.md#deploy-galaxy-collection-list) · [`galaxy collection verify`](extensions.md#deploy-galaxy-collection-verify) · [`galaxy collection publish`](extensions.md#deploy-galaxy-collection-publish) |
| Kubernetes 操作回执和受限结果 | [`kube`](extensions.md#deploy-kube) · [`kube operation`](extensions.md#deploy-kube-operation) · [`kube result`](extensions.md#deploy-kube-result) |
| 直接运行独立剧本 | [`playbook`](extensions.md#deploy-playbook) · [`playbook run`](extensions.md#deploy-playbook-run) |

### [控制端、Agent 与远程任务](cluster.md)

| 用途 | 命令 |
| --- | --- |
| 先确定在哪台机器运行 | [`cluster`](cluster.md#deploy-cluster) |
| 初始化与维护控制节点 | [`cluster controller`](cluster.md#deploy-cluster-controller) · [`cluster controller init`](cluster.md#deploy-cluster-controller-init) · [`cluster controller serve`](cluster.md#deploy-cluster-controller-serve) · [`cluster controller configure`](cluster.md#deploy-cluster-controller-configure) · [`cluster controller migrate-data`](cluster.md#deploy-cluster-controller-migrate-data) |
| ↳ | [`cluster controller enroll`](cluster.md#deploy-cluster-controller-enroll) |
| 连接控制端与核对本机配置 | [`cluster login`](cluster.md#deploy-cluster-login) · [`cluster config`](cluster.md#deploy-cluster-config) · [`cluster config path`](cluster.md#deploy-cluster-config-path) · [`cluster config show`](cluster.md#deploy-cluster-config-show) · [`cluster context`](cluster.md#deploy-cluster-context) |
| ↳ | [`cluster context list`](cluster.md#deploy-cluster-context-list) · [`cluster context use`](cluster.md#deploy-cluster-context-use) |
| 在管理机签发加入命令、维护节点 | [`cluster agents`](cluster.md#deploy-cluster-agents) · [`cluster agents add`](cluster.md#deploy-cluster-agents-add) · [`cluster agents list`](cluster.md#deploy-cluster-agents-list) · [`cluster agents update`](cluster.md#deploy-cluster-agents-update) · [`cluster agents revoke`](cluster.md#deploy-cluster-agents-revoke) |
| ↳ | [`cluster agents restore`](cluster.md#deploy-cluster-agents-restore) · [`cluster agents remove`](cluster.md#deploy-cluster-agents-remove) |
| 在 Linux 目标机接入控制端 | [`cluster agent precheck`](cluster.md#deploy-cluster-agent-precheck) · [`cluster agent join`](cluster.md#deploy-cluster-agent-join) · [`cluster agent configure`](cluster.md#deploy-cluster-agent-configure) · [`cluster agent`](cluster.md#deploy-cluster-agent) |
| 在管理机提交剧本 | [`cluster playbook`](cluster.md#deploy-cluster-playbook) |
| 查询进度与处理异常 | [`cluster jobs`](cluster.md#deploy-cluster-jobs) · [`cluster jobs list`](cluster.md#deploy-cluster-jobs-list) · [`cluster jobs status`](cluster.md#deploy-cluster-jobs-status) · [`cluster jobs logs`](cluster.md#deploy-cluster-jobs-logs) · [`cluster jobs diagnostics`](cluster.md#deploy-cluster-jobs-diagnostics) |
| ↳ | [`cluster jobs commands`](cluster.md#deploy-cluster-jobs-commands) · [`cluster jobs cancel`](cluster.md#deploy-cluster-jobs-cancel) · [`cluster jobs acknowledge`](cluster.md#deploy-cluster-jobs-acknowledge) |
| 登记与管理已安装的组件 | [`cluster components`](cluster.md#deploy-cluster-components) · [`cluster components plugins`](cluster.md#deploy-cluster-components-plugins) · [`cluster components list`](cluster.md#deploy-cluster-components-list) · [`cluster components register`](cluster.md#deploy-cluster-components-register) · [`cluster components detail`](cluster.md#deploy-cluster-components-detail) |
| ↳ | [`cluster components enable`](cluster.md#deploy-cluster-components-enable) · [`cluster components recover`](cluster.md#deploy-cluster-components-recover) · [`cluster components disable`](cluster.md#deploy-cluster-components-disable) · [`cluster components start`](cluster.md#deploy-cluster-components-start) · [`cluster components restart`](cluster.md#deploy-cluster-components-restart) |
| ↳ | [`cluster components stop`](cluster.md#deploy-cluster-components-stop) · [`cluster components operation`](cluster.md#deploy-cluster-components-operation) · [`cluster components acknowledge`](cluster.md#deploy-cluster-components-acknowledge) · [`cluster components unregister`](cluster.md#deploy-cluster-components-unregister) |

### [版本、帮助、补全与服务配置](tools.md)

| 用途 | 命令 |
| --- | --- |
| 先辨认程序 | [`version`](tools.md#deploy-version) · [`help`](tools.md#deploy-help) · [`api`](tools.md#deploy-api) |
| 按终端启用命令补全 | [`completion`](tools.md#deploy-completion) · [`completion bash`](tools.md#deploy-completion-bash) · [`completion zsh`](tools.md#deploy-completion-zsh) · [`completion fish`](tools.md#deploy-completion-fish) · [`completion powershell`](tools.md#deploy-completion-powershell) |
| 服务配置 | [`config`](tools.md#deploy-config) · [`config keygen`](tools.md#deploy-config-keygen) · [`config encrypt`](tools.md#deploy-config-encrypt) · [`config encrypt-value`](tools.md#deploy-config-encrypt-value) · [`config check`](tools.md#deploy-config-check) |

## 项目动作与 CLI 命令的关系

`precheck`、`install` 等名称来自所选项目的 [`deploy.yaml`](../../kubernetes/2.2.1-cn/deploy.yaml)。它们作为 `run` 的动作参数或由生命周期流程调用。更换项目后，动作集合也可能变化。先用 `deploy project inspect kubernetes@2.2.1-cn` 核实本机项目。

| `kubernetes@2.2.1-cn` 动作 | 使用时机与影响 |
| --- | --- |
| `precheck` | 新装前单独通过 SSH 检查节点。命令为 `deploy run precheck --project kubernetes@2.2.1-cn -c lab/config.yaml -i lab/inventory.yaml`。 |
| `registry` | 可提前在控制面准备运行时、仓库和镜像。会写入节点，初装已包含相关步骤。 |
| `install` | 首次 `apply` 按 `create -> install` 安装集群。日常部署优先使用 `plan` 与 `apply` 以记录已应用修订。 |
| `status` | 读取 API、节点及网络组件状态，已部署环境可用 `deploy status lab`。 |
| `scale-out` | 已部署实例在清单中增加工作节点后，由生命周期计划选择。 |
| `retire` | 已部署实例从清单移除工作节点后，对原节点执行排空及退场。有业务中断风险。 |
| `scale-in` | 手动指定 `remove_worker` 与 `remove_uid` 的破坏性缩容动作。完成 `retire` 后不要再次执行。 |
| `backup`、`upgrade`、`verify` | 对应迁移前备份、版本升级和升级后验收。项目声明的升级方向为 `v1.32.13` 到 `v1.33.13`。升级流程负责传递迁移上下文，详见[版本变更](environment.md#版本变更)。 |
