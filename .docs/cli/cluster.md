# Deploy 控制节点、Agent 与远程任务

[命令总览](README.md) · [Kubernetes 离线部署](../kubernetes-offline.md)

适用于 Deploy 1.0.2。示例用 `deploy` 表示可执行文件。在下载目录直接运行时，把命令开头的 `deploy` 换成 `./deploy_amd64_1.0.2`。域名、节点名、路径和 `"$变量名"` 都要替换为现场的值。下文按使用场景分组，停服、移除和人工确认等操作按需选用。

如果只想获取本仓库的 Kubernetes 离线包，请看[下载国内版制品](../../README.md#下载国内版制品)。执行项目的 `precheck` 动作请看[安装前检查](../../README.md#安装前检查)。这两项都可以直接使用 CLI，无需先搭建 Deploy 控制服务。

## 先确定在哪台机器运行

### `deploy cluster`

用控制节点集中管理已注册主机、服务端包库、剧本任务和历史记录。第一次使用时，按下表准备各台机器。控制节点也可以兼任管理机。

```sh
deploy cluster --help
```

| 执行位置 | 要做的事 | 何时继续 |
| --- | --- | --- |
| 控制节点 | `controller init` 生成身份，`controller serve` 启动服务 | 管理机和目标机能访问控制端 HTTPS 地址 |
| 管理机 | `login` 保存连接，`agents add web01` 生成加入命令 | 拿到只交给 `web01` 的加入链接 |
| 目标机 | `agent join` 注册并启动服务 | 回到管理机执行 `agents list`，确认节点在线 |
| 管理机 | `playbook --plan` 核对目标，再提交任务 | 记录任务 ID，用 `jobs` 跟踪进度 |

**选用连接参数时注意大小写。**

| 参数 | 使用场景 |
| --- | --- |
| `-C / --config` | 指向本机配置文件。初始化、调参和启动服务时应使用同一份配置 |
| `-x / --context` | 查询或提交时临时选择已保存的控制端环境。`login` 用它指定保存的名称。此处的环境名与 Kubernetes 上下文相互独立 |
| `-c / --controller`、`--ca`、`--token-file` | 支持这三个选项的管理命令可直接指定 HTTPS 地址、CA 证书与管理员令牌文件。临时换到其他地址时，CLI 不会自动转用原地址的凭据 |

## 初始化与维护控制节点

### `deploy cluster controller`

在控制节点管理证书、数据目录和服务进程。已初始化的机器先查看 `cluster config show`，再选择调整配置或直接启动。`enroll` 是例外，它通过控制端 API 签发凭据，可以在已登录的管理机执行。

```sh
deploy cluster controller --help
```

### `deploy cluster controller init`

仅在首次搭建时运行。填写管理机和 Agent 都能访问的域名或 IP，省略协议和端口时默认使用 HTTPS 和 8443 端口。需要其他证书名称可加 `--hosts`。按提示确认数据目录和 Agent 证书有效期。

```sh
deploy cluster controller init control.example.com
```

命令生成 CA、证书和管理员令牌，默认将连接保存为 `local` 并设为当前环境。`--identity` 指定身份目录，`--root` 默认是程序目录下的 `data/controller`。请保护签发私钥，后续单独执行 `serve` 启动服务。

### `deploy cluster controller serve`

在控制节点前台启动服务，保持进程运行，另开终端执行管理命令。默认读取保存的配置。`--listen`、`--max-jobs` 和 `--package-dir` 等选项只覆盖本次启动。需要额外的声明式插件时，可用 `--component-plugin-dir` 指向已核实的插件 JSON 目录。

```sh
deploy cluster controller serve
```

`--standby` 让备用进程等到取得共享数据的独占锁后才对外服务。主备需共用身份和持久化状态，独立目录之间不会自动复制数据。

### `deploy cluster controller configure`

复用已有身份和数据，保存下次启动参数。`--controller` 是客户端访问地址，必须在现有证书覆盖范围内。`--listen` 是本机监听地址。改路径只会更新设置，原文件留在原处。改完先查配置，安排重启后再验证。

```sh
deploy cluster controller configure --max-jobs 6 --agent-cert-days 180
deploy cluster config show
```

任务并发数默认 4，可设 1 至 64，涉及同一目标时仍需独占。Agent 证书有效期默认 365 天，可设 1 至 3650 天，只影响新签发或续签的证书。`--package-dir` 指向控制节点包库，传空字符串可恢复到数据目录下的 `pkg`。

### `deploy cluster controller migrate-data`

迁移已配置的运行数据。先停止接收新任务，等待在途任务结束，停掉所有使用该目录的主备服务和自动拉起机制，备份配置、身份及数据。`--root` 指向**尚不存在**的新目录，新旧目录不能相互包含，磁盘要能容纳完整副本。原数据目录内不能有仍在使用的配置、身份或 Agent 目录。

```sh
deploy cluster controller migrate-data --root /srv/deploy/controller
deploy cluster config show
```

复制校验成功后切换配置，保留原目录。原目录内的包库随数据迁移，外部包库保留原路径。核对主备配置后再启动服务，并检查历史任务、节点和包库。

### `deploy cluster controller enroll`

在管理机给一台机器签发文件形式的加入凭据，适用于自行管理 Agent 进程的场景。`--out` 必须指向新文件。`--ttl` 默认 15 分钟，可设 1 分钟至 24 小时。可重复使用 `--label` 设置节点标签。

```sh
deploy cluster controller enroll --label node=web02 --label env=lab --ttl 15m --out web02.join
```

将 `web02.join` 和 CA 证书通过受保护的渠道交付给 `web02`，再执行 `agent configure` 和 `agent`。管理员令牌留在管理端。

## 连接控制端与核对本机配置

### `deploy cluster login`

在另一台管理机上连接已启动的控制节点。`CONTROLLER_URL` 为完整地址，例如 `https://control.example.com:8443`。地址可以用位置参数或 `-c` 指定，二选一。已有包含 `ca.pem` 和 `admin.token` 的目录时，可用 `--identity` 指定目录。

```sh
deploy cluster login "$CONTROLLER_URL" --context lab --ca /secure/ca.pem --token-file /secure/admin.token
```

CLI 查询节点列表以验证访问权限，成功后保存地址和凭据文件路径，并把 `lab` 设为当前环境。请保留这些文件。验证失败时，CLI 不会修改已保存的环境。

### `deploy cluster config`

在要排查的机器上，使用实际运行 CLI 或服务的账户查看本机设置。配置按用户和文件区分，换账户时路径可能不同。

```sh
deploy cluster config --help
```

### `deploy cluster config path`

打印本次命令选用的配置路径。显式传入 `-C` 优先，其次是环境变量 `DEPLOY_REMOTE_CONFIG`，默认在用户配置目录下的 `deploy/remote.yaml`。显示路径不代表文件已经创建。

```sh
deploy cluster config path
```

### `deploy cluster config show`

以 YAML 显示本机保存的设置。排查时检查控制端地址、当前环境、证书及数据目录。命令不读取令牌正文，分享输出前也应遮盖内部地址和敏感路径。

```sh
deploy cluster config show
```

### `deploy cluster context`

管理同一份本机配置中保存的多套控制端连接。先用 `login --context` 保存环境，再选择默认连接。

```sh
deploy cluster context --help
```

### `deploy cluster context list`

列出已保存的名称和地址，星号标出当前环境。该清单来自本机，实际连通性可用 `agents list` 验证。

```sh
deploy cluster context list
```

### `deploy cluster context use`

传入一个已有名称，切换这份配置后续使用的默认环境。临时查看其他环境时，可以单独给查询命令加 `-x`，避免改变后续操作的目标。

```sh
deploy cluster context use lab
```

## 在管理机签发加入命令、维护节点

### `deploy cluster agents`

复数 `agents` 在控制端管理登记记录，单数 `agent` 在目标机上运行进程。管理现有节点可用完整 UUID、至少 8 个字符的唯一 UUID 前缀、主机名或 `node` 标签值。示例中的 `AGENT_ID` 取自节点列表的完整 UUID。

```sh
deploy cluster agents --help
```

### `deploy cluster agents add`

为新节点生成一条加入命令。需要可用的管理员连接和控制端 CA 文件。节点名自动成为 `node` 标签，`--label` 可重复添加其他标签。凭据默认有效 1 小时，`--ttl` 范围为 1 分钟至 24 小时。

```sh
deploy cluster agents add web01 --label env=lab --ttl 15m
```

输出含有单机加入凭据，请只交给对应主机，避免贴入工单或共享日志。等目标机执行 `agent join` 后再检查上线情况。已注册的同名节点临时离线时，优先检查原进程和身份。

### `deploy cluster agents list`

显示节点名称、主机名、地址、短 ID 和在线状态。用 `--json` 取得完整 UUID 与标签。部署前核对身份、标签和在线状态，表格中的 `revoked` 表示已撤销访问。

```sh
deploy cluster agents list --json
```

### `deploy cluster agents update`

通过 `--id` 指定节点。**传入 `--label` 会替换整组标签**，应一次列出全部需保留的键值，尤其是用于清单匹配的 `node`。变更后复查列表和受影响剧本的计划。仅改变访问权限可用 `--revoked=true` 或 `--revoked=false`。

```sh
deploy cluster agents update --id "$AGENT_ID" --label node=web01 --label env=lab
```

### `deploy cluster agents revoke`

暂停指定身份连接控制端，保留节点记录。执行前确认对正在运行的任务和组件监督的影响，执行后查列表核实撤销状态。

```sh
deploy cluster agents revoke "$AGENT_ID"
```

### `deploy cluster agents restore`

确认原身份仍可信后，重新允许已撤销的节点连接。目标机上原 Agent 进程需要继续运行，恢复权限后再查列表确认已上线。

```sh
deploy cluster agents restore "$AGENT_ID"
```

### `deploy cluster agents remove`

永久删除节点注册记录并断开连接。别名为 `rm` 和 `delete`。机器退役或替换前，先处理关联任务和受监督组件，移除清单绑定，停止原 Agent，最后复核 UUID。

```sh
deploy cluster agents remove "$AGENT_ID"
```

历史任务和日志会保留，节点名可以重新注册。原机器上的服务、软件和数据需要另行处置。删除记录后无法用 `restore` 找回。

## 在 Linux 目标机接入控制端

选择一种接入方式即可。使用 systemd 时可直接运行 `agent join`。自行管理进程时，先从管理机获取 `controller enroll` 生成的凭据文件，再运行 `agent configure` 和 `agent`。

### `deploy cluster agent precheck`

在目标机上验证控制端 TLS 1.3、CA 指纹、证书有效期和主机名。两个参数都必填。`CA_SHA256` 是从可信渠道取得的 CA 证书 DER 数据的 SHA-256 小写十六进制值。检查会访问控制端，不会注册节点或安装服务。

```sh
deploy cluster agent precheck --controller "$CONTROLLER_URL" --ca-pin "$CA_SHA256"
```

### `deploy cluster agent join`

将同版本 Deploy 放到目标机。在使用 systemd 的 Linux 上以 root 运行，`JOIN_LINK` 为 `agents add` 输出里引号内的完整链接。如果输出的程序名为 `./deploy`，只需按本地文件名调整可执行路径。

```sh
deploy cluster agent join "$JOIN_LINK" --timeout 90s
```

命令注册节点、安装并启动 `deploy-agent` 服务、设置开机自启，然后等待上线。默认超时 90 秒。`--root` 可指定首次加入的数据目录。超时时身份或服务可能已创建，先查 `systemctl status deploy-agent` 和管理机的节点列表。

**用户级安装**可在 Linux 上用自动化请求启动当前用户的后台进程。`--user-mode` 仅适用于 `--request-stdin --output json`。使用以下格式准备私有的 `join.json`，替换占位值。每次新安装使用新的非零 UUID，安装目录须为该用户可管理且不含符号链接的绝对路径，超时范围为 1 至 600 秒。

```json
{
  "protocolVersion": 1,
  "installRequestId": "本次安装的 UUID",
  "controllerUrl": "https://control.example.com:8443",
  "caPin": "可信 CA 的 SHA-256",
  "enrollmentToken": "单机加入令牌",
  "installDirectory": "/home/operator/deploy-agent",
  "timeoutSeconds": 90
}
```

```sh
deploy cluster agent join --request-stdin --output json --user-mode < join.json
```

请求不超过 64 KiB，不能同时传入加入链接、`--config`、`--context`、`--root` 或 `--timeout`。检查回执中的 `agentId` 和 `onlineVerified`，并在管理机复核。

### `deploy cluster agent configure`

在目标机保存控制端地址、CA 和首次加入凭据路径。示例使用前文为 `web02` 签发的文件。可用 `--identity` 指定持久身份目录，`--root` 指定数据及制品缓存目录。多个 `-c` 地址会按顺序尝试，应共享同一身份和状态。

```sh
deploy cluster agent configure -c "$CONTROLLER_URL" --ca /secure/ca.pem --join-token-file /secure/web02.join
```

### `deploy cluster agent`

**直接运行会启动前台进程。** 首次按已保存配置注册，之后复用本机身份。保持进程运行，再从管理机查询 `agents list`。已安装后台服务时请避免再启动同一身份的第二个进程。

```sh
deploy cluster agent
```

`--allow-module-runner` 默认关闭。开启后，已注册的控制端可借助此 Agent 账户的权限执行受支持的单任务模块，仅在明确授权时启用。

## 在管理机提交剧本

### `deploy cluster playbook`

上传项目所需的文件，让控制端按清单匹配 Agent 并调度任务。下面用一个读取 `/etc/os-release` 文件状态的剧本演示。先确认 `web01` 已上线且有 `node=web01` 标签。

将清单保存为 `lab/inventory.ini`，把示例地址换成现场地址。

```ini
[web]
web01 ansible_host=192.0.2.11
```

默认按主机别名匹配 `node` 标签。也可以在清单中指定 `agent_id` 完整 UUID，或用 `agent_selector` 指定标签组合，两者互斥。`ansible_host` 可供任务取值，绑定 Agent 还要看别名或选择条件。每个实际目标（含委派主机）都应唯一匹配一个未撤销的 Agent。可用传统 INI 或 `all.children` 格式的 YAML，简洁的 `hosts/groups` 清单只适用于 SSH。

把剧本保存为 `lab/inspect.yaml`。

```yaml
name: agent-inspection
plays:
  - name: 检查已注册节点
    hosts: web
    connection: agent
    gather_facts: false
    tasks:
      - name: 查看系统版本文件状态
        module: system.core.stat
        args:
          path: /etc/os-release
        tags: [audit]
```

在 `lab/` 的上级目录运行。**`--plan` 会连接控制端并上传剧本、清单、变量及角色定义**，请先核对其中的数据。控制端检查计划和节点绑定，跳过 `--asset` 与运行资源，不向目标机下发业务任务。

```sh
deploy cluster playbook -r lab -f lab/inspect.yaml -i lab/inventory.ini --limit web01 --plan
```

若要让目标机参与检查，把 `--plan` 换成 `--check --wait`，具体效果受模块检查模式支持情况影响。`--plan` 不能和 `--check` 或 `--wait` 同用。确认范围后，正式执行带 `audit` 标签的任务并保存本地 JSONL 日志。

```sh
deploy cluster playbook -r lab -f lab/inspect.yaml -i lab/inventory.ini \
  --limit web01 --tags audit --wait --log-file audit.jsonl
```

| 目标 | 参数和实际影响 |
| --- | --- |
| 指定输入 | `-f` 指定 YAML 文件，也可以用位置参数指定剧本名。`-i` 接受清单文件或目录。`-v` 指定变量文件，`-s` 传入逗号分隔的键值对 |
| 控制上传范围 | `-r / --project-root` 限定项目根目录，输入路径仍从当前目录计算。实际执行会收集根目录下的 `templates/`、`files/`、`scripts/` 和 `roles/`。`--roles` 可选角色目录。文件应在项目根内，避免符号链接 |
| 提供安装包 | `pkg/` 默认取控制节点包库。重复指定 `-a / --asset` 可上传本地文件或目录，同名文件只覆盖本次任务。请先检查目录内是否混有凭据 |
| 限定执行 | `--limit` 选主机或组，`--tags` 选任务，`-S / --skip-tags` 跳过标签。`--forks` 默认并行 5 台，`-t / --timeout` 默认 1 小时，最长 24 小时。`-y` 跳过提交确认 |
| 获取结果 | 默认后台提交，显式 `--detach` 也会立即返回。用 `-w / --wait` 或 `--detach=false` 等待结束，不能混用。`-l / --log-file` 需要等待执行。`--json` 输出结构化结果，等待时进度写到标准错误 |

后台提交成功表示控制端已接收任务，最终结果还要查 `jobs status`。担心网络中断时，可在提交前用 `--job-id` 指定新的 UUID。响应丢失后先按原 ID 查状态，确认任务请求尚未发出、仅上传中断时，可修复后用同一 ID 重试原任务。

## 查询进度与处理异常

### `deploy cluster jobs`

用已登录的管理机查询控制端保存的剧本任务。除 `list` 外，本组命令都用 `-j / --id` 指定任务 UUID。示例用 `JOB_ID` 表示该值，执行取消或确认前先核对环境、任务名和目标机。

```sh
deploy cluster jobs --help
```

### `deploy cluster jobs list`

按创建时间从新到旧列出任务。`-n / --limit` 默认 20，设为 0 列出全部。用 `--json` 便于按名称、状态或时间查找任务 ID。

```sh
deploy cluster jobs list -n 20 --json
```

### `deploy cluster jobs status`

查看单个任务的状态、目标主机、最近活动与失败原因。`--details` 展开阶段、任务和 handler 计划，脚本可用 `--json` 读取完整记录。

```sh
deploy cluster jobs status --id "$JOB_ID" --details
```

### `deploy cluster jobs logs`

默认读取现有日志快照。`-n / --tail` 从最近若干条事件开始，`-f / --follow` 持续跟踪到任务结束。按 Ctrl+C 只退出查看，后台任务继续运行。

```sh
deploy cluster jobs logs --id "$JOB_ID" --tail 50 --follow
```

断线时用最后收到的事件序号 `OFFSET` 续读，去掉 `--tail`。需要 JSON 快照时使用 `--json`，不能同时指定 `--follow`。

```sh
deploy cluster jobs logs --id "$JOB_ID" --offset "$OFFSET" --json
```

### `deploy cluster jobs diagnostics`

按任务 ID 取回控制端保存的诊断信息，结合任务日志排查异常主机。`runtime` 记录运行时信息，`configuration_and_probes` 包含配置与探测记录。诊断数据可能含内部地址、进程和执行信息，转发前请检查并脱敏。

```sh
deploy cluster jobs diagnostics --id "$JOB_ID"
```

### `deploy cluster jobs commands`

按任务查询各节点上的命令记录。第一页有 `next` 时将其作为 `CURSOR` 翻页。需要单条命令捕获的输出时，用记录中的 `id` 设置 `COMMAND_ID`。输出可能含敏感信息。

```sh
deploy cluster jobs commands --id "$JOB_ID"
deploy cluster jobs commands --id "$JOB_ID" --after "$CURSOR"
deploy cluster jobs commands --id "$JOB_ID" --command-id "$COMMAND_ID"
```

### `deploy cluster jobs cancel`

对指定任务发出取消请求。运行中的任务可能先进入 `cancelling`，请继续查询状态，核实各节点是否停止。已经写入的文件和发生的服务变更不会自动回滚。

```sh
deploy cluster jobs cancel --id "$JOB_ID"
```

### `deploy cluster jobs acknowledge`

仅用于 `interrupted` 状态的任务。先核查命令记录，确认所有相关 Agent 均已报告命令停止，逐台检查实际变更，再以 `--effects-inspected` 提交人工确认。成功后任务标为 `acknowledged` 并释放目标机的独占权，原有变更仍会保留。

```sh
deploy cluster jobs acknowledge --id "$JOB_ID" --effects-inspected
```

## 登记与管理已安装的组件

### `deploy cluster components`

在管理机通过控制端插件登记已安装的软件，监督进程或执行启停操作。软件安装、备份和卸载由各自的剧本或运维流程负责。本组命令使用控制端的组件实例 ID，与本地 `deploy instance` 的记录分开。

```sh
deploy cluster components --help
```

每次变更前先核对目标、当前状态和版本。以下几个值分别来自不同的返回字段。

| 示例变量 | 从哪里取值 | 用途 |
| --- | --- | --- |
| `INSTANCE_ID`、`EDIT_VERSION` | 实例详情的 `id`、`version` | 启停、设置监督和注销实例 |
| `OPERATION_ID` | 启停回执的 `operationId`，也可查实例的 `lastOperationId` | 查询某次操作、确认结果不明的操作 |
| `OPERATION_VERSION` | 操作详情的 `version` | 人工确认时校验本次操作版本 |
| `REQUEST_ID` | 每次新请求单独生成的 UUID | 响应丢失时识别同一次请求 |

启停、监督、注销和人工确认都支持 `--request-id "$REQUEST_ID"`。省略时 CLI 自动生成并打印到标准错误。响应丢失后先查状态，需要重试同一次请求时保留原 UUID、版本及参数。出现版本冲突时，重新查询详情并核对前一次变更的结果，再决定下一步。

### `deploy cluster components plugins`

查询当前控制端加载的组件插件。登记前核实插件 ID、拓扑、角色和进程路径要求。若缺少所需插件，先检查控制服务加载的插件目录。

```sh
deploy cluster components plugins
```

### `deploy cluster components list`

按创建时间从新到旧查看已登记的实例。默认响应中的 `items` 只含第一页，最多 20 项。核对 `total`，此版 CLI 没有翻页参数，已知 UUID 时可用 `detail` 定位。

```sh
deploy cluster components list
```

### `deploy cluster components register`

提交 JSON 登记已有组件。以单机 Redis 为例，先核对目标机上的 `/opt/redis/control.sh`、`/opt/redis/bin/redis-server` 和 `/run/redis/redis_6379.pid`，并确认该进程尚未被管理。把以下内容保存为 `component.json`。给 `requestId` 和 `instanceId` 分别生成新的非零 UUID，`agentId` 使用已注册且未撤销的节点 UUID，均采用带连字符的小写标准格式。

```json
{
  "name": "lab-redis",
  "requestId": "本次登记请求的 UUID",
  "instanceId": "新组件实例的 UUID",
  "componentKey": "redis",
  "topologyKey": "standalone",
  "roles": [
    {"roleKey": "redis", "ordinal": 1, "agentId": "目标 Agent 的完整 UUID"}
  ],
  "configuration": {
    "redis_install_dir": "/opt/redis",
    "redis_run_dir": "/run/redis",
    "redis_port": 6379
  }
}
```

```sh
deploy cluster components register -f component.json
```

省略 `-f` 或传 `-f -` 时从标准输入读取 JSON。登记成功后实例状态为 `INSTALLED`，监督默认关闭。实际服务状态仍需在目标机核实。

### `deploy cluster components detail`

用实例 UUID 获取生命周期状态 `lifecycleState`、最新编辑版本 `version`、监督状态和最近操作。每次变更前都要刷新 `EDIT_VERSION`，避免沿用前一次的版本。

```sh
deploy cluster components detail --id "$INSTANCE_ID"
```

### `deploy cluster components enable`

启用进程监督。确认插件与 Agent 支持此能力，且允许 Agent 自动恢复进程后再执行。状态为 `STOPPED` 的实例会保持停止。

```sh
deploy cluster components enable --id "$INSTANCE_ID" --version "$EDIT_VERSION"
```

`PENDING` 表示请求已受理。查询 `detail`，等 `supervisionAppliedVersion` 追上 `supervisionVersion`，再检查 `supervisionProcesses` 和 `supervisionError`，核实各进程情况。

### `deploy cluster components recover`

进程反复失败时，先查清并修复原因。该命令重新启用监督并要求重置失败记录，随后按启用监督的步骤检查版本是否同步。处于 `STOPPED` 的实例仍需单独启动。

```sh
deploy cluster components recover --id "$INSTANCE_ID" --version "$EDIT_VERSION"
```

### `deploy cluster components disable`

关闭进程监督，适用于转交维护或准备注销。服务会保持当前运行状态。等待详情中的监督版本同步后，确认 `supervisionEnabled` 为 `false`。

```sh
deploy cluster components disable --id "$INSTANCE_ID" --version "$EDIT_VERSION"
```

### `deploy cluster components start`

通过插件在目标机上启动服务。先确认服务需要启动、涉及的 Agent 可用且没有其他操作占用。拿到回执后记录 `operationId`，再查询实际执行结果。

```sh
deploy cluster components start --id "$INSTANCE_ID" --version "$EDIT_VERSION"
```

### `deploy cluster components restart`

重启会中断服务。先核对实例状态，安排维护窗口并完成必要的流量切换。`STOPPED` 状态需用 `start`。重启受理后，查询操作结果并验证业务可用性。

```sh
deploy cluster components restart --id "$INSTANCE_ID" --version "$EDIT_VERSION"
```

### `deploy cluster components stop`

在允许中断业务时提交停服操作。先确认目标实例和最新版本，等待操作完成，并复查 `lifecycleState` 是否为 `STOPPED`。

```sh
deploy cluster components stop --id "$INSTANCE_ID" --version "$EDIT_VERSION"
```

### `deploy cluster components operation`

这里的 `--id` 填入操作 UUID。通过 `state`、`completedSteps` 和 `errorCode` 判断启停进度和异常原因。操作还在执行时，等待结果后再发起下一次变更。

```sh
deploy cluster components operation --id "$OPERATION_ID"
```

### `deploy cluster components acknowledge`

仅在实例最近一次操作为 `NEEDS_ATTENTION`，并且已逐台核实进程、端口、日志及实际影响后执行。使用**操作的 UUID 和版本**。`--effects-inspected` 表明确已检查，`--note` 填写真实核查结论，示例用 `INSPECTION_NOTE` 表示。

```sh
deploy cluster components acknowledge --id "$OPERATION_ID" --version "$OPERATION_VERSION" \
  --effects-inspected --note "$INSPECTION_NOTE"
```

操作变为 `ACKNOWLEDGED`，只记录人工核查结果。控制端不会重放命令或自动判定服务已恢复。请重新查询实例详情再决定后续动作。

### `deploy cluster components unregister`

解除控制端对组件的管理。实例必须已停止且无进行中的操作，监督已关闭且版本已同步。先查询 `detail`，核对 `STOPPED` 和最新实例版本。

```sh
deploy cluster components unregister --id "$INSTANCE_ID" --version "$EDIT_VERSION"
```

注销后保留操作历史和目标机上的组件文件。原实例 UUID 不能再次用于登记。
