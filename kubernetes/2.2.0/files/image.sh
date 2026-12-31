#!/bin/bash
set -euo pipefail
export PATH=/usr/local/bin:/usr/local/sbin:/usr/bin:/usr/sbin:/bin:/sbin
action=$1
mode=$2
address=$3
host=${address%%/*}
hosts=/etc/containerd/certs.d
cd /opt/deploy-k8s
[[ $host =~ ^[a-z0-9][a-z0-9.-]*(:[0-9]+)?$ && $host != *..* ]]
if [[ $action == trust ]]; then
  [[ $mode == managed ]]
  dir=$hosts/$host
  base64 -d <<<"$4" >ca.crt
  openssl verify -CAfile ca.crt ca.crt
  cat >hosts.toml <<EOF
server = "https://$host"
capabilities = ["pull", "resolve"]
ca = "ca.crt"
EOF
  install -d -m 0755 "$dir"
  for path in ca.crt hosts.toml; do
    if [[ -e $dir/$path || -L $dir/$path ]]; then
      cmp "$path" "$dir/$path" || { echo "拒绝覆盖 $dir/$path" >&2; exit 1; }
    else
      install -m 0644 "$path" "$dir/$path"
    fi
  done
  exit 0
fi

image=$4
digest=$5
[[ $image == bundle.local/k8s/*:* && $digest =~ ^sha256:[0-9a-f]{64}$ ]]
remote=$address/${image#bundle.local/k8s/}
verify() {
  local got
  got=$(ctr --namespace k8s.io images ls "name==$1" | awk -v image="$1" '$1==image {print $3}')
  [[ $got == "$digest" ]] || { echo "$1 摘要不符，实际 $got，预期 $digest" >&2; exit 1; }
}

case $action in
  push)
    [[ $6 =~ ^[a-z0-9][a-z0-9.-]*$ ]]
    ctr --namespace k8s.io images import --no-unpack "$6.tar"
    verify "$image"
    if [[ $mode == managed ]]; then
      hosts=/etc/deploy-registry/push
      remote=127.0.0.1:5001/${remote#*/}
    elif [[ -f /etc/deploy-k8s/publish/$host/hosts.toml ]]; then
      # 已有仓库可以把发布身份与节点的 CRI 拉取身份分开。
      hosts=/etc/deploy-k8s/publish
    fi
    ctr --namespace k8s.io images push --local --hosts-dir "$hosts" "$remote" "$image"
    ;;
  pull)
    ctr --namespace k8s.io images pull --local --hosts-dir "$hosts" "$remote"
    verify "$remote"
    ;;
  *) exit 1 ;;
esac
