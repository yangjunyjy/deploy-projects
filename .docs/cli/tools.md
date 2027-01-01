# 版本、帮助、命令补全与服务配置

[命令总览](README.md) · [Kubernetes 离线部署](../kubernetes-offline.md)

## 先辨认程序

### `deploy version`

显示版本、构建类型、目标系统和架构、Go 版本及构建提交。排查两台机器命令不一致时，比较两端实际执行的文件与这些信息。根命令的 `-v` 或 `--version` 只给版本摘要。

```sh
deploy version
deploy --version
```

本手册核对的文件名是 `deploy_amd64_1.0.2`，本次拿到的文件自报 `deploy v0.1.0-dev`，构建类型为精简版，平台为 `linux/amd64`。文件名和自报版本可能不同，遇到参数差异请查本机的帮助。

### `deploy help`

按完整命令路径查看用法、可用子命令、参数及默认值。下面两种方式都只查看导出命令的帮助，适合在输入会修改环境的命令前先确认语法。

```sh
deploy help artifact export
deploy artifact export --help
```

`deploy --help` 展示顶层入口。`[flags]` 代表可选参数，`<项目>` 代表需要替换的值，不要把尖括号原样输入 Shell。

### `deploy api`

API 服务入口仅在完整版可用。精简版保留了提示信息，用这个文件执行 `api` 无法启动 API 服务。离线打包和 SSH 部署都可以直接使用精简版。

```sh
deploy api --help
```

## 按终端启用命令补全

### `deploy completion`

根据 Shell 生成补全脚本。以下示例假设可执行文件在 `PATH` 中且命令名为 `deploy`，各脚本只在相应的 Shell 中使用。先将脚本保存到新的本地文件，核对后再加载。可追加 `--no-descriptions` 省略候选项描述。

```sh
deploy completion --help
```

### `deploy completion bash`

Bash 补全依赖 `bash-completion`。下面的 `source` 只影响当前 Bash 会话。

```bash
deploy completion bash > deploy-completion.bash
source ./deploy-completion.bash
```

### `deploy completion zsh`

Zsh 需要先初始化补全系统。如果当前会话已经执行过 `compinit`，跳过第一行。

```zsh
autoload -Uz compinit && compinit
deploy completion zsh > _deploy
source ./_deploy
```

### `deploy completion fish`

生成 Fish 使用的函数和候选项定义。加载后可以在当前会话测试子命令补全。

```fish
deploy completion fish > deploy.fish
source ./deploy.fish
```

### `deploy completion powershell`

生成 PowerShell 参数补全注册脚本。使用 PowerShell 对应平台的 CLI，在当前会话点加载已核对的脚本。

```powershell
deploy completion powershell | Set-Content -Encoding utf8 -Path ./deploy-completion.ps1
. ./deploy-completion.ps1
```

## 服务配置

### `deploy config`

处理 API 或 Worker 使用的服务配置 YAML 及其中受支持的密码字段。Kubernetes 项目里的 `lab/config.yaml` 由 [`project validate`](delivery.md#deploy-project-validate) 校验，节点 SSH 密钥在 `inventory.yaml` 配置。只做离线部署可以跳过本节。

```sh
deploy config --help
```

### `deploy config keygen`

在受限目录创建应用配置密钥文件，按提示输入应用名和口令。`--output` 默认是 `.local/keys/config-app.key`。将环境变量指向实际文件，供后续配置命令和读取该配置的服务使用。保留原密钥的安全备份。

```sh
deploy config keygen --output .local/keys/service.key
export DEPLOY_CONFIG_KEY_FILE="$PWD/.local/keys/service.key"
```

旧配置使用的 `--private-key` 和 `--public-key` 需要成对指定，不能同时指定 `--output`。应用密钥、明文配置和输入口令都不要提交到仓库或打入交付包。

### `deploy config encrypt`

从 `--input` 读取服务配置，将选定密码字段加密，设置同级 `passwordEncrypted` 标志，并写入 `--output` 指定的新文件。示例假设已经准备好明文服务配置和上一步的密钥。

```sh
deploy config encrypt --input .local/service.plain.yaml \
  --output .local/service.sealed.yaml --all
```

`--all` 处理现有的受支持字段。也可改用一个或多个 `--field` 选择 `scm.password`、`storage.mysql.password`、`cache.redis.password` 或 `recordingStorage.password`。未选中的明文字段仍然是明文，交付前请核对。`--algorithm` 默认是 `aes-256-gcm`，也支持 `xchacha20-poly1305`。旧版公钥模式使用 `--public-key`。

### `deploy config encrypt-value`

只加密一个值。省略 `--input` 时可按提示输入。指定 UTF-8 文件或 `--input -` 时会保留空白和末尾换行，注意不要意外改变原值。没有 `--output` 时密文写入标准输出。

```sh
deploy config encrypt-value --output .local/value.sealed.txt
```

将密文放入对应配置的 `password` 字段，并将同级 `passwordEncrypted` 设为 `true`。本命令不会替你修改原 YAML。

### `deploy config check`

用当前环境的密钥读取指定服务配置，检查能否成功解密。该命令不启动服务，不打印密码，也不验证数据库或缓存的网络连通性。

```sh
deploy config check --input .local/service.sealed.yaml
```

如果返回非零状态，先核对输入文件、密钥文件路径、读取权限和字段标记。
