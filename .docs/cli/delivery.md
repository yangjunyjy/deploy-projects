# 仓库、项目与制品

[命令总览](README.md) · [Kubernetes 离线部署](../kubernetes-offline.md)

先看你希望执行完成后拿到什么。示例里的 `deploy` 代表本机 CLI，路径从当前工作目录算起。

| 目标 | 使用的命令 | 得到什么 |
| --- | --- | --- |
| 更新可用版本列表 | `repo update` | 仓库索引 |
| 单独拿到项目定义 | `project install` | 本机项目副本，可读取动作和模板 |
| 只想检查节点 | `project init` → `run precheck` | 配置样例与节点报告，不用先下载 Kubernetes 镜像 |
| 查看完整下载清单 | `artifact generate` | 可审核的 `manifest.yaml` |
| 备好下载缓存 | `artifact fetch` | 已校验文件、镜像和一把制品锁 |
| 给内网交付 | `artifact export` → `artifact verify` | 完整离线包与校验结果 |
| 内网新建环境 | [`deploy init`](environment.md#deploy-init) | 导入离线包并生成带项目、实例与锁的环境目录 |

## 管理项目来源

### `deploy repo`

管理本机登记的项目仓库和发布索引。这里的仓库提供 `deploy.yaml` 等项目文件。容器镜像仓库由具体项目的 `registry` 配置决定。

```sh
deploy repo --help
```

### `deploy repo add`

首次登记别名与本地目录或 HTTPS 根地址。下例的根地址必须能直接读到 `index.yaml`。不要填写 Git 克隆地址、网页地址或 `index.yaml` 文件名。

```sh
deploy repo add team https://raw.githubusercontent.com/yangjunyjy/deploy-projects/main
```

有本地副本时可另用 `deploy repo add localteam /opt/deploy-projects`。私有 HTTPS 仓库的 `--ca-file` 指定额外信任的 CA，`--token-env` 指定提供 Bearer 令牌的环境变量**名**。不要把令牌写进 URL 或命令。

### `deploy repo list`

查看别名、位置、默认来源和当前生效来源。忘记 `team` 指向哪里时先查这里。

```sh
deploy repo list
```

### `deploy repo use`

设置后续命令的默认仓库。只想在单次操作中指定来源，可给支持它的子命令传 `--repo team`。

```sh
deploy repo use team
```

### `deploy repo update`

重新校验并更新指定仓库的索引，省略别名会检查所有已登记仓库。旧的下载清单、已装项目和已部署实例仍保留原版本。

```sh
deploy repo update team
```

### `deploy repo remove`

移除本机的仓库登记和相关索引缓存。已安装项目、制品和实例继续保留，远端仓库不受影响。以下操作仅在退出本地示例仓库时执行。

```sh
deploy repo remove localteam
```

### `deploy repo index`

供发布者在**本地发布根目录**执行。检查 `项目名/版本/deploy.yaml` 的布局，计算项目摘要并写入根目录的 `index.yaml`。已发布的同名同版本内容发生变化会报冲突，需要新建版本。生成索引之后仍需按仓库的发布流程提交文件。

```sh
deploy repo index /opt/deploy-projects
```

## 选择并校验项目

### `deploy project`

管理项目定义与环境模板。`kubernetes@2.2.1-cn` 中 `@` 后面是**项目版本**，`--version v1.33.13` 指定该项目安装的**产品版本**。两者独立选择。

```sh
deploy project --help
```

### `deploy project search`

按名称、版本或说明搜索仓库。省略关键词可浏览整个仓库。可指定单个来源或使用 `--all` 比较多个来源。

```sh
deploy project search kubernetes --repo team
deploy project search kubernetes --all
```

`--cached` 只查单个 HTTPS 仓库上次成功的索引，适合暂时断网时核对版本。`--index` 以索引格式输出查询结果。`--all` 与 `--repo`、`--index`、`--cached` 互斥，`--cached` 也不能和 `--index` 同用。

### `deploy project inspect`

查看项目摘要、可用规格、输入及声明的动作。例如，先确认输出中有 `precheck` 再使用它。读取外部项目时需要能访问仓库文件。

```sh
deploy project inspect kubernetes@2.2.1-cn --repo team
```

### `deploy project install`

将仓库中的项目或本地项目目录安装到当前账户的项目存储。适合先拿剧本和模板，随后反复查看或单独预检。它不会安装 Kubernetes，完整离线打包也无需先手动执行此命令。

```sh
deploy project install kubernetes@2.2.1-cn --repo team
```

### `deploy project list`

列出当前本机存储中已安装的项目。仓库搜索能找到某版本但这里没有，表示当前存储还没有安装该版本。核对运行账户及 `DEPLOY_HOME`。

```sh
deploy project list
```

### `deploy project init`

按项目模板在新目录生成供 `run -c … -i …` 使用的配置与清单。`--profile` 选择项目规格，`--version` 选择产品版本。适合只做预检。准备正式离线环境时，直接使用 `deploy init 离线包 -o lab`，保留它生成的环境元数据。

```sh
deploy project init kubernetes@2.2.1-cn --version v1.33.13 -o lab-precheck
```

### `deploy project validate`

本地校验配置、主机清单、制品声明和项目动作，定位 YAML、必填项或动作引用问题。它不连接节点。实际主机能力由项目的 `run precheck` 检查。

```sh
deploy project validate kubernetes@2.2.1-cn \
  -c lab/config.yaml -i lab/inventory.yaml
```

可改用 `--project` 明确指定项目。`--set name=value` 可以重复传入已声明的输入，`--lock` 选择本机制品锁。

### `deploy project path`

发布或准备升级前，查看项目声明的迁移顺序、各步版本及所需动作。这里查的是产品版本之间的路径。不能仅凭版本号大小推断可降级。

```sh
deploy project path kubernetes@2.2.1-cn --repo team \
  --from v1.32.13 --to v1.33.13
```

## 从清单到离线包

### `deploy artifact`

管理项目依赖、制品锁、缓存和完整交付包。下面的 `generate` 与 `export` 可以连续使用，单独的 `fetch` 是可选步骤。

```sh
deploy artifact --help
```

### `deploy artifact generate`

按项目、产品版本和平台展开下载清单。生成时会解析项目，业务制品在后续下载。`-o` 指定新文件，省略它或填写 `-` 时写到标准输出。`--platform` 可重复使用，实际可选值取决于项目。

```sh
deploy artifact generate kubernetes@2.2.1-cn --repo team \
  --version v1.33.13 --platform linux/amd64 -o manifest.yaml
```

核对清单中的 `spec.project`、`projectDigest`、`version`、`platforms` 与下载来源。已有清单仍锁定原项目。要换项目版本请重新生成，勿直接替换摘要。

### `deploy artifact fetch`

按清单下载并校验依赖，保存在当前账户的缓存中，输出 `lock_digest` 等信息。适合把下载和压缩分成两个时间段。完成后没有可直接拷走的完整离线包。

```sh
deploy artifact fetch -f manifest.yaml
deploy artifact list
```

如果用项目模式，可选 `--repo`、`--profile`、`--version`、`--platform`、`-c`、`--set` 等参数。用 `-f` 时让清单决定项目与平台。

### `deploy artifact export`

准备依赖并把项目、制品锁、制品以及项目需要的集合一起封装。优先复用通过校验的缓存，缺少内容时仍可能联网。输出路径应当是新的 `.tar.gz` 文件。

```sh
deploy artifact export -f manifest.yaml -o kubernetes-v1.33.13-linux-amd64-cn.tar.gz
```

另外两种用法可任选其一。直接按项目导出可省略清单，按锁导出用于复现已有的一批制品。`LOCK_DIGEST` 应换成完整锁摘要。**使用 `-f` 时不要再加 `--repo` 或项目名。**

```sh
deploy artifact export kubernetes@2.2.1-cn --repo team \
  --version v1.33.13 --platform linux/amd64 -o direct.tar.gz
deploy artifact export kubernetes@2.2.1-cn --lock LOCK_DIGEST -o pinned.tar.gz
```

### `deploy artifact verify`

离线检查包内清单、制品锁和全部文件。`--list` 额外显示各制品、平台及镜像摘要。交付前和传输后各执行一次。另用可信的整包摘要核对收到的文件。

```sh
deploy artifact verify kubernetes-v1.33.13-linux-amd64-cn.tar.gz --list
```

### `deploy artifact import`

校验并将包内项目、集合及制品导入本机存储。适合已有环境需要补充缓存的情况。`--init 新目录` 可在导入后生成环境，`--profile` 需配合 `--init` 使用。首次用 `deploy init 包路径 -o lab` 已经完成导入，跳过本步即可。

```sh
deploy artifact import kubernetes-v1.33.13-linux-amd64-cn.tar.gz
```

### `deploy artifact list`

列出本机制品锁及文件是否存在。该命令不读取全部制品内容。可从输出里找到 `lock` 的完整值，用于后续选锁。

```sh
deploy artifact list
```

### `deploy artifact verify-cache`

离线读取并校验已安装项目的锁和缓存文件。同一项目存在多把锁时必须用 `--lock` 指定正确的一把，可从环境的 `metadata.lock` 核对。

```sh
deploy artifact verify-cache kubernetes@2.2.1-cn
```

### `deploy artifact export-path`

按照项目允许的唯一迁移路径，为每一步准备离线包。先用 `project path` 审核路径。`-o` 所指目录必须不存在。输出含 `releases.json` 和按顺序编号的归档，交付时复制整个目录。

```sh
deploy artifact export-path kubernetes@2.2.1-cn --repo team \
  --from v1.32.13 --to v1.33.13 --platform linux/amd64 -o delivery
```

导出只生成交付材料。修改环境和提交升级的步骤见 [环境与实例命令](environment.md#deploy-env-upgrade)。
