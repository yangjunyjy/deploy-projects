# 环境、部署与实例管理

[命令总览](README.md) · [Kubernetes 离线部署](../kubernetes-offline.md)

下文用 `deploy` 表示 Linux 版 `deploy_amd64_1.0.2`。如果程序就在当前目录，将命令开头的 `deploy` 换成 `./deploy_amd64_1.0.2`。示例从环境目录的上一级执行，按需要选用各节。

| 你要做的事 | 从哪里开始 | 会发生什么 |
| --- | --- | --- |
| 准备新环境 | `init` → 编辑两份 YAML → `run precheck` | 在本机生成文件，预检再通过 SSH 读取新节点状态 |
| 安装或调整节点 | 准备匹配的制品 → `plan` → `apply` | 先计算差异，确认后在目标节点执行 |
| 确认已部署的内容 | `instance show` → `status --plan` → `status` | 先读本机记录，再核实巡检范围和现场状态 |
| 变更产品版本 | `env upgrade` 或 `env downgrade` → `plan` → `apply` | 先准备目标配置，部署时才按项目规则迁移 |
| 处理操作中断 | `instance history` → 核实现场 → `resume --plan` | 查清中断位置，判断能否安全续跑 |

示例中，`prod` 是环境目录，`east` 是 `prod/config.yaml` 内的 `metadata.name`，也是本机的实例名。`prod/inventory.yaml` 定义节点、分组和连接方式。安装的项目、制品、实例修订和操作记录保存在控制机 `DEPLOY_HOME` 下，默认为 `~/.deploy`。更换控制机时要一并迁移这些记录。**已有集群的计划若显示首次创建，请先找回原实例与已应用修订，暂停执行。**

## 建立环境与执行动作

### `deploy init`

选择本地项目目录、项目名或完整离线包，在 `-o` 指定的新目录生成 `config.yaml` 和 `inventory.yaml`。省略 `--name` 时采用目录名。初始化会安装项目，但不会登记实例或连接目标节点。

已按[仓库首页](../../README.md#登记或更新仓库)登记 `team` 后，可从仓库初始化。`@2.2.1-cn` 选择部署项目版本，`--version` 选择 Kubernetes 版本，`--profile` 选择配置规格。下例选用 `v1.32.13`，方便说明后续升级。省略产品版本时该项目默认选用 `v1.33.13`。

```sh
deploy init kubernetes@2.2.1-cn --repo team --version v1.32.13 \
  --profile standard -o prod --name east
```

从仓库或项目目录初始化后，还要为安装准备匹配的制品和锁。如果已按[下载国内版制品](../../README.md#下载国内版制品)生成了完整包，可以**改用**下面的命令一次完成校验、导入和初始化。包内已经固定产品版本，不能再指定 `--version`。

```sh
deploy init kubernetes-v1.32.13-linux-amd64-cn.tar.gz -o prod --name east
```

### `deploy run`

执行项目声明的单个动作。先编辑环境文件，核对主机分组、地址、SSH 用户、主机密钥和免交互提权。下例要求控制机已安装 `kubernetes@2.2.1-cn`，通过 SSH 对所有新装节点进行[安装前检查](../../README.md#安装前检查)。该动作声明 `requires: []`，无需提前下载 Kubernetes 制品或登记实例。

```sh
deploy run precheck --project kubernetes@2.2.1-cn \
  -c prod/config.yaml -i prod/inventory.yaml --log-file precheck.jsonl
```

逐台处理 `FAIL`，评估 `WARN`。仅有 `PASS` 和 `WARN` 时退出码为 0，出现失败或连接错误时为非零。敏感输入可能使报告明细被隐藏。`precheck` 仅适用于新装，安装、扩容和升级不会自动调用它。

- `--plan` 只在本机预览，`--list-hosts`、`--list-tasks`、`--list-tags` 可查看选择范围。`--check` 可能连接主机，但会跳过预检脚本。要看实际报告，请使用上面的命令。`--diff` 单独使用仍可能执行变更。
- `--limit worker01` 可复查单台机器。其他动作可能将任务委派给控制面，限制主机时也应核对实际执行目标。`--tags` 和 `--skip-tags` 可按标签筛选任务。
- `--instance east` 改用当前登记修订，不能同时传 `--project`、`-c`、`-i` 或 `--lock`。可重复传入 `--set name=value`，按实例运行时只接受动作声明的参数。手动运行不会更新已应用修订。

[本项目](../../kubernetes/2.2.1-cn/deploy.yaml)的 `backup`、`upgrade`、`verify` 属于版本迁移流程，不能直接交给 `run`。单独备份用 `deploy backup create`，升级通过 `env upgrade`、`plan`、`apply` 完成。手动运行 `retire` 必须用 `--limit` 指定一个明确的工作节点，`scale-in` 则需要传入 `remove_worker` 和经核实的 `remove_uid`。两者都会移除节点，已用 `apply` 管理的环境建议先修改清单并预览差异。

### `deploy plan`

按项目生命周期规则比较目标和上次成功应用的修订。默认只在本机计算，无参数时读取当前目录。传目录、使用兼容写法 `-f prod` 或用 `-c`、`-i` 分别指定配置与清单，三种方式选一种。

```sh
deploy plan prod --json
```

检查 `applied_revision`、`lock_digest` 和 `changes`，尤其是每步的动作、主机、`destructive` 与 `completed`。顶层 `digest` 是本次计划摘要，供 `apply --expect-plan` 使用。`--forks` 控制动作内并发主机数，默认 5，提交时应与预览一致。

```sh
deploy plan --instance east
```

单独用 `--instance` 比较最新登记修订与已应用修订，忽略尚未登记的文件修改。已有部署还可以用 `deploy plan prod --refresh` 运行项目的 `status` 动作核实现场，可能连接主机，不能与 `--json` 同用。

### `deploy apply`

采用与 `plan` 相同的环境选择方式。将 `PLAN_DIGEST` 换成刚审阅的计划顶层 `digest`。命令会重新计算计划，摘要不同就停止。摘要相符后仍需确认。`--log-file` 会把运行事件追加到指定 JSONL 文件。

```sh
deploy apply prod --expect-plan PLAN_DIGEST --log-file apply.jsonl
```

首次确认并开始执行时会登记实例。此项目首次执行 `install`，以后在清单中增加或移除工作节点会分别规划 `scale-out` 或 `retire`。先核对移除对象和工作负载，尤其要防止误删清单行。整个批次成功后才推进已应用修订，失败时现场可能已部分改变。

`-y` 跳过常规确认，包含本次展示的关键或受限任务。破坏性动作还需单独确认，自动执行时使用 `--confirm-destructive` 明确批准。请在确认影响、备份及恢复条件后再授权。

### `deploy status`

调用项目声明的非破坏性 `status` 动作巡检已部署环境。先预览目标，确认后再连接主机。正式巡检会产生操作记录。

```sh
deploy status prod --plan
deploy status --instance east
```

可传环境目录或实例名，默认取当前目录。同名目录优先，`--instance` 可单独按名称选择。巡检要求最新登记修订已经应用，且没有部分完成的批次。仅需查看本机记录时用 `deploy instance show east`。`deploy run status --instance east --plan` 预览的是最新登记修订，可能包含尚未部署的内容。

### `deploy tui`

在交互终端打开部署控制台。可省略目录或指定现有环境。按 `1` 至 `4` 进入环境、项目、制品或历史页面。在控制台保存和执行会使用同一套本地文件、实例记录与目标主机，请照常核对计划。

```sh
deploy tui prod
```

按 `5` 打开独立剧本工作台，或直接运行 `deploy tui --playbook`。`--playbook` 不能与环境目录同用。

## 版本变更

### `deploy env`

用完整离线包为**已有环境**准备一个目标版本。先核对实例的已应用修订和[项目迁移规则](../../kubernetes/2.2.1-cn/deploy.yaml)，备份原环境目录。配置需要保留 `metadata.name` 和 `metadata.project`。每次只准备一段迁移，主机、连接信息和其他参数变更请分开处理。

```sh
deploy env --help
```

两个子命令的 `--plan` 都会校验并导入项目和制品到本机缓存，环境文件保持原样。去掉 `--plan` 后会写入 `config.yaml`，仍需另行执行 `plan` 和 `apply` 才会部署。`STAGE_DIGEST` 表示准备阶段预览返回的摘要，只用于 `--expect-stage`。

### `deploy env upgrade`

假设 `prod` 已成功部署 `v1.32.13`，目标包为同一项目支持的 `v1.33.13`。该项目要求单控制面 `master01`、本机单成员 etcd、至少两台工作节点，节点需有 Python 3.8 或更高版本。先核对可调度容量、驱逐预算、备份和维护窗口。升级时单控制面的 API 可能短暂中断。

```sh
deploy env upgrade prod --bundle kubernetes-v1.33.13-linux-amd64-cn.tar.gz --plan
```

确认方向和目标后，替换准备摘要再写入配置。检查后续部署计划中是否依次包含备份、升级和验证，再用这份计划的 `digest` 执行 `apply`。

```sh
deploy env upgrade prod --bundle kubernetes-v1.33.13-linux-amd64-cn.tar.gz \
  --expect-stage STAGE_DIGEST
deploy plan prod --json
```

### `deploy env downgrade`

用旧产品版本的完整包准备降级，要求项目明确允许该方向。**`kubernetes@2.2.1-cn` 禁止从 `v1.33.13` 直接降到 `v1.32.13`。** 以下用其他项目的环境目录 `orders-prod` 和旧版包 `older.tar.gz` 示范，请替换为实际路径。

```sh
deploy env downgrade orders-prod --bundle older.tar.gz --plan
```

允许原地降级时，核对后把 `--plan` 换成 `--expect-stage STAGE_DIGEST` 写入配置。采用 `restore` 策略时，从预览开始额外传 `--restore-point BACKUP_ID`，使用该实例目标版本的已核实备份编号。恢复点不会写进配置，准备写入、后续 `plan` 和 `apply` 均需传入同一编号。先保全恢复点之后产生的新数据。

## 备份与故障恢复

### `deploy backup`

通过项目定义的备份动作创建恢复点，或从本机记录中查找成功的备份。备份范围、文件位置和保留方式由具体项目决定。

```sh
deploy backup --help
```

`backup create`、`backup list`、`resume` 和 `rollback` 都接受一个环境目录或实例名，省略时使用当前目录。同名目录优先，也可单独用 `--instance east` 指定实例。

**`backup create`、`resume`、`rollback` 不加 `--plan` 会进入执行流程。** 仅预览时可加 `--json` 读取结构化计划，不同时使用 `-y`、`--confirm-destructive`、`--expect-plan` 或 `--log-file`。执行时用相应预览的顶层 `digest` 替换示例中的 `PLAN_DIGEST`，每次单独核对。

### `deploy backup create`

为已有部署单独执行备份。当前版本需要有可确定的备份动作。下例先在本机预览，再按已审核的摘要执行。备份会连接节点并写入文件，不会推进已应用修订。

```sh
deploy backup create prod --plan --json
deploy backup create prod --expect-plan PLAN_DIGEST
```

此 Kubernetes 项目的备份脚本要求源版本为 `v1.32.13`，并检查上述升级拓扑和 Python 条件。各节点将文件写入 `/var/backups/deploy-k8s/BACKUP_ID/`，控制面还保存 etcd 快照。证书、私钥及快照应逐机核验并转存到受控位置。持久卷和外部数据库需另行备份。正式升级仍会创建新的恢复点，独立备份后请重新生成部署计划。

### `deploy backup list`

从本机读取该实例成功完成的备份记录。JSON 中用 `backup_id` 定位备份目录，用 `revision`、`version`、`operation` 对照当时的修订、产品版本和操作历史。

```sh
deploy backup list --instance east
```

预览、失败或结果未知的操作不会产生成功记录。恢复前还须确认备份文件存在、完整且可恢复。

### `deploy resume`

在已有步骤确认成功的批次中，从第一个未成功的阶段继续。先查 `instance history` 和实际节点状态，处理结果未知的操作。保留同一项目、锁、主机清单、附属变量、配置及已有备份。

```sh
deploy resume prod --plan --json
deploy resume prod --expect-plan PLAN_DIGEST
```

预览中核对已成功的步骤会被跳过。若升级成功而验证失败，续跑应只剩验证。若升级中途失败，该动作可能从头执行，先确认重跑安全。尚无步骤确认成功时没有可续跑的批次，处理故障后重新用 `deploy plan prod` 检查。

### `deploy rollback`

通过项目支持的反向迁移回到同一实例的历史产品版本。`--revision` 必填，目标修订必须早于已应用修订，且其项目能处理当前版本和对应的反向迁移。主机或其他配置同时变化时会停止。此命令同样受 Kubernetes 禁止降级的规则约束。

以下假设其他项目的 `orders-prod` 要回到修订 3 的产品版本，且允许原地回退。请替换为实际环境、修订号和预览摘要。

```sh
deploy rollback orders-prod --revision 3 --plan --json
deploy rollback orders-prod --revision 3 --expect-plan PLAN_DIGEST
```

若采用 `restore`，预览和执行还须加 `--restore-point BACKUP_ID`，备份应属于该实例、目标修订和目标产品版本。成功后会记录新的已应用修订并保留历史。工作目录的 YAML 不会自动回写，下一次部署前先同步文件，以免再次升级。

## 实例记录与人工核实

### `deploy instance`

管理控制机上的实例、修订和操作历史。修订保存一组项目、配置和主机输入。登记后还要通过部署或核实接管才会有已应用基准。只用 `init` 创建目录时，列表里还没有该实例。

```sh
deploy instance --help
```

### `deploy instance list`

列出本机全部实例的 JSON 摘要。用 `last_action` 和 `status` 看最近一次操作。`pending` 为真时可能正在执行或等待核实，`completed` 表示未完成批次中已成功的步数。

```sh
deploy instance list
```

### `deploy instance show`

查看指定实例。省略 `--revision` 或传 0 表示最新登记修订，指定历史修订号只查询，不会切换版本。

```sh
deploy instance show east
deploy instance show east --revision 1
```

`revision` 是当前查看的修订。`applied_revision` 和 `completed_steps` 始终反映实例当前的已应用基准和部分成功步数，零值可能省略。还可对照 `project_digest`、`lock_digest` 与 `environment_digest` 核实项目、锁和环境输入。

### `deploy instance history`

按实例查看执行记录。先找最后一次动作的 `operation`、`revision` 和 `status`，再用 `run_id` 对照运行日志，用 `hosts` 查看逐机结果。`check_mode` 可区分检查与正式执行。

```sh
deploy instance history east
```

只有开始时间，或 `unknown` 为真且没有 `resolved_at` 时，先核实进程和远端实际状态。已结束且结果明确的普通失败无需 `resolve`。

### `deploy instance create`

手工登记一个全新的实例，适合仅提供手动动作的项目或准备接管既有部署。常规首次 `apply` 会自动登记，可跳过此步。实例名必须未占用，且与配置中的 `metadata.name` 一致。有业务制品的项目须先备好匹配的锁和已校验的缓存。用 `deploy artifact list` 查到的实际锁摘要替换 `LOCK_DIGEST`。

```sh
deploy instance create east --project kubernetes@2.2.1-cn \
  -c prod/config.yaml -i prod/inventory.yaml --lock LOCK_DIGEST
```

此操作保存初始修订，不会运行安装。即使下一步只运行无制品依赖的动作，登记时仍需满足项目制品要求。只做新装预检可直接使用前文 `run precheck` 的文件方式。

### `deploy instance update`

给已有实例登记新修订。至少提供 `-c`、`-i`、`--project`、`--lock` 之一，其他输入沿用上一修订。修改清单旁的 `host_vars/` 或 `group_vars/` 后也要重新提交清单。

```sh
deploy instance update east -i prod/inventory.yaml
deploy plan --instance east
```

`create` 和 `update` 都不接受 `--set`，长期参数请写入配置文件。更换项目版本时保持项目名一致，同步核对配置与制品锁。更新登记不会自动部署，也不会把显式传入的锁回写到环境文件。

### `deploy instance resolve`

仅在确认原执行进程已经停止、现场结果已逐项核实后，解除待核实操作的占用。用 `history` 的 `operation` 字段替换 `OPERATION_ID`，不要填 `run_id`。下例和 `adopt` 均要求先将环境变量 `EVIDENCE` 设为实际核实时间、证据编号和结论。备注必须为非空单行，最多 4096 字节，不要包含凭据。

```sh
deploy instance resolve east --operation OPERATION_ID \
  --note "${EVIDENCE:?请先填写本次核实依据}"
```

再查历史确认 `resolved_at` 和 `note`。原记录可能仍有 `unknown: true`。解除占用不会重试任务、改写原结果或推进已应用修订。

### `deploy instance adopt`

将人工核实过的既有修订标记为已应用。先排除运行中和待核实的操作，独立确认所有节点、项目、版本、锁及配置与目标修订完全一致。下例假设现场与修订 1 一致，执行前请替换为实际修订号和本次核实依据。

```sh
deploy instance adopt east --revision 1 \
  --note "${EVIDENCE:?请先填写本次核实依据}"
```

**此操作直接修改本机部署基准并清除部分完成的进度。** 它会记录接管依据，不会连接节点验证或补做部署。接管后用 `deploy instance show east` 和 `deploy plan prod` 再次核对，避免遗漏尚未执行的变更。
