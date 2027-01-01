# 集合、Kubernetes 回执与独立剧本

[命令总览](README.md) · [Kubernetes 离线部署](../kubernetes-offline.md)

下文用 `deploy` 表示可执行文件。若直接在下载目录运行，请将命令开头的 `deploy` 换成 `./deploy_amd64_1.0.2`。

| 手头的任务 | 命令入口 |
| --- | --- |
| 打包、分发或安装外部模块集合 | `deploy collection` 或 `deploy galaxy collection` |
| 根据 Kubernetes 模块返回的 ID 查回执或取日志 | `deploy kube` |
| 预览、检查或运行含 `plays` 的独立 YAML 剧本 | `deploy playbook run` |

要下载本仓库的 Kubernetes 安装制品，请用 [`deploy artifact export`](../../README.md#下载国内版制品)。要执行项目的 `precheck` 动作，请看[安装前检查](../../README.md#安装前检查)。

## 集合的本地打包与离线安装

### `deploy collection`

管理外部集合。先用帮助查看可用操作。集合名由命名空间和名称组成，如 `lab.tools`。调用集合中的模块时再加模块名，如 `lab.tools.echo`。内置的 `system.core` 等集合随 CLI 提供。

```sh
deploy collection --help
```

下面从空工作目录开始，按顺序执行到 `verify` 即可练习本地打包与安装。发布步骤独立，需要真实的发布包与权限。

### `deploy collection init`

传入一个集合名创建源码目录。默认在当前目录下创建，`--init-path` 可改父目录。示例生成 `workspace/lab/tools/`，含初始版本为 `1.0.0` 的 `galaxy.yml`、README、插件和角色目录。初始集合没有可调用的模块。

```sh
deploy collection init lab.tools --init-path ./workspace
```

目录已存在时默认报错。`-f/--force` 会覆盖生成的同名文件，可能丢失对元数据和说明文档的修改。

### `deploy collection build`

读取一个或多个集合源码目录，核对元数据和 README 后打包。省略源码路径时取当前目录。`--output-path` 选择输出目录，默认也是当前目录。

```sh
deploy collection build ./workspace/lab/tools --output-path ./packages
```

示例生成 `packages/lab-tools-1.0.0.tar.gz`，含 `MANIFEST.json` 和 `FILES.json`。已有同名包时，`-f/--force` 会替换它。打包前请检查目录内有无私钥或其他不应分发的文件。

### `deploy collection download`

收集集合包及依赖，生成供另一台机器安装的 `requirements.yml`。可传入集合名、目录、包路径或 URL，也可以用 `-r/--requirements-file` 读取需求清单。`-p/--download-path` 指定输出目录，默认是 `./collections`。

```sh
deploy collection download ./packages/lab-tools-1.0.0.tar.gz --offline -p ./transfer
```

这里使用本地包，`--offline` 只允许本地来源和可用的已安装集合。请选用新的输出目录，同名包或清单会导致写入失败。跨机器时要复制整个 `transfer/`，清单中的包路径相对于清单所在目录解析。

### `deploy collection install`

将外部集合和依赖装入指定根目录。`-p/--collections-path` 省略时使用首个已配置的集合路径，未配置时使用 `~/.ansible/collections`。离线安装用上一步生成的清单。

```sh
deploy collection install --offline -r ./transfer/requirements.yml -p ./installed
```

示例安装到 `installed/ansible_collections/lab/tools/`，输出名称、版本与路径。`--upgrade` 选择最新兼容版本，`--force` 重装指定集合，`--force-with-deps` 连同依赖一起重装。`--no-deps` 会跳过依赖解析，需要自行准备依赖。

若要让独立剧本使用这个自定义目录，在同一终端设置 `export DEPLOY_COLLECTIONS_PATH="$PWD/installed"`。项目动作按项目声明和制品锁准备依赖，不会自动继承这里的安装结果。

### `deploy collection list`

按搜索路径查看本地集合及其版本。可指定一个精确的集合名，省略时列出全部。`-p` 可以重复指定多个搜索根目录。默认 `human` 格式展示名称、版本和路径，脚本可选 `json` 或 `yaml`。

```sh
deploy collection list lab.tools -p ./installed --format yaml
```

同名集合可能出现在多个目录中。排查版本不符时，先检查路径顺序，再做校验。

### `deploy collection verify`

按名称校验已安装集合的版本、清单和文件校验值。每个名称只校验搜索顺序中的首个匹配项。省略名称时处理所有找到的集合。默认还会与 Galaxy 上的同版本包比对，`--offline` 只用本地材料。

```sh
deploy collection verify lab.tools:1.0.0 --offline -p ./installed
```

成功时显示 `lab.tools:1.0.0 verified`。这里的 `-r` 要求清单按集合名列出，下载目录里的 `type: file` 清单用于安装。本地校验值只能检查文件与清单是否一致。核实发布者还需受信公钥和签名，见下文验签示例。

### `deploy collection publish`

把一个已经审核的集合压缩包上传至 Galaxy v2/v3 服务器。请把 `corp` 换为已配置的 Galaxy 服务器名，把路径换成待发布的实际文件。先确认授权、内容及版本，避免发布上面练习用的空集合。

```sh
deploy collection publish ./releases/lab-tools-1.1.0.tar.gz --server corp --import-timeout 10m
```

默认等待导入，超时为 10 分钟。服务端返回任务标识时会打印该标识。若等待超时，请先查导入任务状态，避免重复上传。

## Galaxy 兼容命令与联网取包

### `deploy galaxy`

打开按 Galaxy 约定组织的命令组。1.0.2 只有 `collection` 这一个公开子命令。查看帮助无需配置服务器。

```sh
deploy galaxy --help
```

### `deploy galaxy collection`

提供与 `deploy collection` 相同的七项操作，两种写法可以混用。以下示例分别展示常见用法，无需把同一操作执行两遍。

```sh
deploy galaxy collection --help
```

联网示例假设 Galaxy 已发布 `lab.tools:1.1.0`。将 `corp` 换成 `ansible.cfg` 中配置的 Galaxy 服务器名，或在 `-s/--server` 后直接提供实际的 Galaxy API URL。通过 `deploy repo add` 登记的项目仓库名仅用于项目仓库。私有服务可通过受保护的环境变量 `ANSIBLE_GALAXY_SERVER_CORP_TOKEN` 提供令牌，避免把令牌写进命令行。

### `deploy galaxy collection init`

为新集合生成目录结构。默认父目录为当前目录，示例会生成 `./lab/tools/`。请在空目录中运行。已存在的目标需要先核实内容，`--force` 可覆盖初始化文件。

```sh
deploy galaxy collection init lab.tools
```

### `deploy galaxy collection build`

在已填写 `galaxy.yml` 并备好 README 的集合源码目录内运行。省略位置参数会打包当前目录，以下命令把按集合名和版本命名的压缩包写入上一级的 `packages/`。

```sh
deploy galaxy collection build --output-path ../packages
```

### `deploy galaxy collection download`

在联网机从指定服务器下载集合和依赖。示例固定集合版本，将包和离线安装清单写到新的 `offline-collections/`。如使用版本范围，请给范围加引号。`--pre` 允许解析预发布版本。

```sh
deploy galaxy collection download lab.tools:1.1.0 -s corp -p ./offline-collections
```

### `deploy galaxy collection install`

把下载目录完整复制到离线机后，在它的上一级目录运行。使用 `-r` 读取下载时生成的清单，`--offline` 阻止在线解析。缺少依赖时需补齐包，安装成功后可在 `./collections/ansible_collections/` 下查看集合。

```sh
deploy galaxy collection install -r ./offline-collections/requirements.yml --offline -p ./collections
```

### `deploy galaxy collection list`

检查指定根目录中可见的集合。使用 `--format json` 可按所在目录查看集合名和版本，便于与预期版本对照。该命令不查询远端服务器。

```sh
deploy galaxy collection list -p ./collections --format json
```

### `deploy galaxy collection verify`

在离线机校验集合并要求至少一份有效签名。先安装 GPG，取得可信的公钥环和该版本 `MANIFEST.json` 的分离签名，替换示例中的文件路径。确保配置没有禁用 GPG 验签。

```sh
deploy galaxy collection verify lab.tools:1.1.0 --offline -p ./collections \
  --keyring ./trusted.gpg --signature ./MANIFEST.json.asc \
  --required-valid-signature-count +1
```

`--signature` 可重复。启用验签后，`+1` 还会拒绝完全缺少签名的包。相同的签名选项也可以用于下载和安装。

### `deploy galaxy collection publish`

将已审核的单个包上传到有发布权限的服务器。替换包路径和服务器名后再执行。如果已用短命令发布同一版本，请跳过这一步。

```sh
deploy galaxy collection publish ./releases/lab-tools-1.1.0.tar.gz -s corp --no-wait
```

`--no-wait` 在服务器接受上传后返回。此时导入仍可能失败，使用该版本前要在服务器上确认导入状态。

## Kubernetes 操作回执和受限结果

### `deploy kube`

查询原有 Kubernetes 模块执行记录。先从模块返回值中找出相应的 UUID。下面的 `OPERATION_ID` 和 `RESULT_ID` 是占位符，不能用项目实例 ID 或制品摘要代替。

```sh
deploy kube --help
```

按原执行方式选择一行参数。两条子命令都不会重新请求 Kubernetes API。

| 原执行方式 | 查询时追加的参数 | 从哪里读取 |
| --- | --- | --- |
| 控制机直连 | 省略定位参数 | 原执行账户的本地记录 |
| 通过 SSH 管理机转发 API | `-i ops.ini --limit ops02` | 原控制机上按 SSH 目标隔离的记录，查询时不连接管理机 |
| 整份剧本用 `--via` 委派 | `--via ops@ops-host` | 通过 SSH 读取远端 CLI 的记录 |

将示例清单、主机和账户换成原执行值。`-i` 与 `--limit` 须同时指定且只选一台 SSH 目标，两者不能和 `--via` 混用。若执行时设置了 `DEPLOY_KUBE_STATE_DIR`，查询时也要使用相同的状态目录。

### `deploy kube operation`

用模块返回的 `platform_operation_id` 或 `plan_id` 查看脱敏 JSON 回执、状态和最近检查点。以下两行分别适用于直连和 SSH 转发，按原执行路径选一条。

```sh
deploy kube operation OPERATION_ID
deploy kube operation OPERATION_ID -i ops.ini --limit ops02
```

若显示 `unknown` 或只有检查点，先核对原进程和资源现状，再决定是否重试。读取回执不会重放变更。

### `deploy kube result`

用 `logs_ref`、`stdout_ref`、`stderr_ref` 或 `artifact_id` 导出受限结果。结果加密暂存 15 分钟。请在有效期内按原执行路径选一条，并用必填的 `-o/--output` 指定发起机上的新文件。

```sh
deploy kube result RESULT_ID -o ./orders.log
deploy kube result RESULT_ID --via ops@ops-host -o ./orders-via.log
```

不接受已有文件或 `-`。终端不会显示正文，导出的文件包含明文，请选用访问受限的目录并及时清理。

## 直接运行独立剧本

### `deploy playbook`

用于已经具备剧本 YAML 的场景。帮助列出执行入口 `run`。运行独立剧本时，清单、变量、模板和插件由运行方准备。

```sh
deploy playbook --help
```

### `deploy playbook run`

单用 `--list` 可列出当前工作目录下 `playbook/` 中可用的剧本。选定后，使用一个剧本名或 `-f/--file` 指定 YAML 路径，两种来源只能选一个。

```sh
deploy playbook run --list
```

要在本机试用，可将以下内容保存为 `local.yaml`。它只设置本次运行的变量，无需主机清单或 SSH 连接。

```yaml
name: local-demo
plays:
  - name: 本机示例
    hosts: localhost
    connection: local
    gather_facts: false
    tasks:
      - name: 设置本次运行的变量
        module: system.core.set_fact
        args:
          demo_message: hello
        tags: [demo]
```

依次核对主机、任务与标签，预览计划，再执行模块检查。最后一行会正式运行，按提示确认。

```sh
deploy playbook run -f local.yaml --list-hosts --list-tasks --list-tags
deploy playbook run -f local.yaml --tags demo --plan
deploy playbook run -f local.yaml --check --diff
deploy playbook run -f local.yaml
```

| 选择 | 实际行为 |
| --- | --- |
| `-i hosts.ini --limit web01` | 从基础清单中缩小目标范围。剧本根级清单会覆盖外部清单的同名值。 |
| `-v vars.yaml -s app_env=staging,replicas=2` | 读取变量文件并提供临时变量。`-v` 指定文件，命令行变量请避开敏感值。 |
| `--tags app --skip-tags restart` | 筛选任务并跳过指定标签，先用 `--list-tasks` 核实结果。 |
| `--plan` 与三项 `--list-*` | 单用计划或组合使用三项列表可离线查看，计划与列表互斥。两种模式均不能加 `--check`、`--diff` 或 `--log-file`。 |
| `--check --diff` | 执行模块检查并显示脱敏差异，可能连接主机或 API。单独使用 `--diff` 仍可能提交变更。 |
| `--check-network` | 主动探测已声明的网络路径，通过后继续执行。本地只想探测并查看计划时加 `--plan`。 |
| `--forks 3 --log-file events.jsonl` | 限制并发主机数，默认 5，须为正整数。事件会追加到 JSONL 文件。 |
| `-y/--yes` | 直接确认本次执行，包括关键任务和受限 Kubernetes 任务。本地 CLI 不支持 `--async`。 |

**Kubernetes 身份与整本委派**

Kubernetes 任务可用 `--kubeconfig` 和 `--context` 指定控制机的默认集群身份。Play 设为 `execution: target` 并选中 SSH 管理机时，控制机仍运行 SDK 和读取凭据，管理机只转发 API 连接。请核对 `known_hosts`，并确保 SSH 服务允许向目标 API 地址和端口转发。

若要让另一台机器运行整份剧本，用 `--via` 配合显式 `-f`。下面假设已准备好 `inspect.yaml` 和 SSH 别名 `ops-host`，仅在发起机预览。此时剧本中的 `localhost` 指远端控制机。

```sh
deploy playbook run -f inspect.yaml --via ops@ops-host --plan
```

实际执行前，远端账户须能通过 `PATH` 找到同版本的 `deploy`。SSH 会发送剧本、指定的清单文件、变量文件和内联变量。每个输入文件须为不超过 8 MiB 的普通文件，清单只接受单个 `.ini`、`.cfg`、`.yaml` 或 `.yml` 文件。角色、模板、插件和 Chart 需提前在远端准备。kubeconfig 和日志路径也由远端解析。

`--via` 的本地预览不验证远端环境，也不能再加 `--check-network`。需要在远端探测网络并仅执行模块检查时，使用 `--via`、`--check-network` 和 `--check`，去掉 `--plan`。
