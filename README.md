# Deploy 部署项目仓库

使用 `kubernetes@2.2.0-cn` 下载国内加速版制品。它与 `kubernetes@2.2.0` 使用相同的剧本、组件版本、文件 SHA-256 和镜像摘要，支持 Kubernetes `v1.33.13` 和 `v1.32.13`，目标平台为 `linux/amd64`。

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

## 下载国内版制品

选择目标版本并生成完整离线包。需要 Kubernetes 1.32 时，将第一行改成 `version=v1.32.13`。

```sh
version=v1.33.13
bundle="kubernetes-${version}-linux-amd64-cn.tar.gz"
deploy artifact export kubernetes@2.2.0-cn --repo team \
  --version "$version" --platform linux/amd64 -o "$bundle" &&
  deploy artifact verify "$bundle" --list
```

每个版本包含 8 个文件和 10 个容器镜像。若需先查看下载地址，可改用下面的流程。已有的 `kubernetes@2.2.0` 清单仍然绑定原项目，切换国内版时请生成新清单。

```sh
deploy artifact generate kubernetes@2.2.0-cn --repo team \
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
