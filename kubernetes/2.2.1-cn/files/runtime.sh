#!/bin/bash
# 仅新节点执行。受管模式拒绝接管第三方安装，重复准备只验证已安装的配置。
set -euo pipefail
export PATH=/usr/local/bin:/usr/local/sbin:/usr/bin:/usr/sbin:/bin:/sbin
mode=$1
address=$2
[[ $3 == bundle.local/k8s/pause:* ]]
sandbox=$address/${3#bundle.local/k8s/}
cd /opt/deploy-k8s

if [[ $mode == managed && ! -f runtime.installed ]]; then
  for name in containerd ctr runc; do
    if command -v "$name" >/dev/null; then
      echo "发现已有 $name，复用时请按文档设置 runtime.mode=existing" >&2
      exit 1
    fi
  done
  for path in /etc/containerd/config.toml /var/lib/containerd /etc/systemd/system/containerd.service; do
    [[ ! -e $path && ! -L $path ]] || { echo "拒绝覆盖 $path" >&2; exit 1; }
  done
  install -d -m 0755 /usr/local/bin /etc/containerd/certs.d
  tar -xzf containerd.tar.gz -C /usr/local --no-same-owner \
    bin/containerd bin/containerd-shim-runc-v2 bin/ctr
  install -m 0755 runc /usr/local/bin/runc
  cat >/etc/containerd/config.toml <<EOF
version = 2
[plugins."io.containerd.grpc.v1.cri"]
  sandbox_image = "$sandbox"
  [plugins."io.containerd.grpc.v1.cri".registry]
    config_path = "/etc/containerd/certs.d"
  [plugins."io.containerd.grpc.v1.cri".containerd.runtimes.runc]
    runtime_type = "io.containerd.runc.v2"
    [plugins."io.containerd.grpc.v1.cri".containerd.runtimes.runc.options]
      SystemdCgroup = true
EOF
  cat >/etc/systemd/system/containerd.service <<'EOF'
[Unit]
Description=containerd container runtime
After=network.target local-fs.target

[Service]
Type=notify
Environment=PATH=/usr/local/bin:/usr/local/sbin:/usr/bin:/usr/sbin:/bin:/sbin
ExecStart=/usr/local/bin/containerd
Delegate=yes
KillMode=process
Restart=always
RestartSec=5
LimitNOFILE=infinity
TasksMax=infinity
OOMScoreAdjust=-999

[Install]
WantedBy=multi-user.target
EOF
  touch runtime.installed
fi

printf '%s\n' overlay br_netfilter vxlan >/etc/modules-load.d/deploy-k8s.conf
modprobe overlay
modprobe br_netfilter
modprobe vxlan
install -d -m 0755 /etc/cni/net.d
cat >/etc/sysctl.d/99-deploy-k8s.conf <<'EOF'
net.bridge.bridge-nf-call-iptables = 1
net.ipv4.ip_forward = 1
EOF
sysctl -p /etc/sysctl.d/99-deploy-k8s.conf
if [[ $mode == managed ]]; then
  systemctl daemon-reload
  systemctl enable --now containerd
fi

# 复用模式也要求标准 socket 和配置文件，避免从公网拉取 pause。
systemctl is-active --quiet containerd
ctr --version | grep -Eq ' v?1\.7\.'
runc --version >/dev/null
ctr plugins ls | awk '$1=="io.containerd.grpc.v1" && $2=="cri" && $NF=="ok" {ok=1} END {exit !ok}'
cfg=$(containerd config dump)
for item in 'SystemdCgroup = true' 'config_path = "/etc/containerd/certs.d"' "sandbox_image = \"$sandbox\""; do
  grep -Fq "$item" <<<"$cfg" || { echo "请在 containerd 配置中核对 $item" >&2; exit 1; }
done
