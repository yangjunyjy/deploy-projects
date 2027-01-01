#!/usr/bin/env bash
# bash .tests/precheck.sh  （普通用户，Linux Bash）
set -euo pipefail
source_file=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/kubernetes/2.2.1-cn/files/precheck.sh
work=$(mktemp -d /tmp/deploy-precheck.XXXXXXXX)
trap 'rm -rf -- "${work:?}"' EXIT
cd "$work"

# 仅替换临时副本的根路径和身份。检查逻辑、退出码和命令探测沿用原脚本。
mkdir -p bin root/{etc/kubernetes,run/systemd/system,proc,sys/fs/{bpf,cgroup},tmp}
sed -E '
  s@(^|[^[:alnum:]_/-])/(etc|proc|sys|run|lib64|opt|tmp|var|usr|boot|dev/tcp|dev/udp)\b@\1./root/\2@g
  s/\bEUID\b/MOCK_UID/g
  s@^( +local PATH=).*@\1"$PWD/bin"@
' "$source_file" >precheck.sh
echo 'PRETTY_NAME=TestLinux' >root/etc/os-release
echo 'MemTotal: 4194304 kB' >root/proc/meminfo
echo 'Filename Type Size Used Priority' >root/proc/swaps
echo 'cpu cpuset memory pids' >root/sys/fs/cgroup/cgroup.controllers

# 只给脚本开放文本工具。其余命令要么模拟，要么仅允许 command -v 查询。
for tool in bash awk sed wc grep cut cat; do
  ln -s "$(command -v "$tool")" "bin/$tool"
done
cat >mock <<'SH'
#!/bin/bash
case ${0##*/} in
  hostname) echo "$NODE_NAME" ;;
  uname) if [[ $1 == -r ]]; then echo "${KERNEL:-5.10.0}"; else echo 'Linux x86_64'; fi ;;
  getconf) echo 'glibc 2.35' ;;
  stat) echo cgroup2fs ;;
  nproc) echo "${CPUS:-4}" ;;
  df) printf 'Filesystem ...\nmock 40000000 1 39999999 1%% /\n' ;;
  ip) echo "2: eth0 inet $NODE_IP/24 scope global eth0" ;;
  modprobe) [[ $1 == -n ]] || echo "$0 $*" >>unexpected ;;
  id) [[ $1 == deploy-registry ]] || echo "$0 $*" >>unexpected; exit 1 ;;
  ss) [[ ! $BUSY_PORT ]] || echo "LISTEN 0 128 *:$BUSY_PORT *:*" ;;
  openssl)
    case "$*" in
      'req -help') echo -addext ;;
      'verify -help') echo -verify_ip ;;
      *) echo "$0 $*" >>unexpected; exit 99 ;;
    esac ;;
  curl)
    case "$*" in
      '-q --version') echo "curl ${CURL_VERSION:-8.1.0}" ;;
      '-q --retry-connrefused --version') [[ $CURL_VERSION != 7.29.0 ]] ;;
      *) echo "$0 $*" >>unexpected; exit 99 ;;
    esac ;;
  *) echo "$0 $*" >>unexpected; exit 99 ;;
esac
SH
chmod +x mock
for tool in hostname uname systemctl openssl curl ip iptables conntrack mount nsenter tc \
  modprobe sysctl tar gzip timeout sha256sum base64 cmp install stat mv ln chmod chown \
  mkdir rm mktemp touch losetup cp id useradd chgrp getconf nproc df ss; do
  ln -s ../mock "bin/$tool"
done

die() { printf 'FAILED %s (%s)\n%s\n' "$scenario" "$1" "$output" >&2; exit 1; }
expect() { [[ $output == *"$1"* ]] || die "missing $1"; }
run() {
  scenario=$1
  local errors=$2 warnings=$3 rc=0 expected=0
  shift 3
  : >unexpected
  output=$(env -i PATH="$PWD/bin" MOCK_UID=0 NODE_NAME=master01 NODE_IP=192.0.2.10 \
    CONTROL_PLANE=master01 ETCD_NODES=master01 WORKERS=worker01 MASTER_IP=192.0.2.10 \
    CLUSTER_NAME=lab K8S_VERSION=v1.33.13 NETWORK_PLUGIN=calico POD_CIDR=10.244.0.0/16 \
    SERVICE_CIDR=10.96.0.0/12 RUNTIME_MODE=managed REGISTRY_MODE=managed \
    REGISTRY_ADDRESS=192.0.2.10:5000/k8s REGISTRY_PUBLISH=True "$@" /bin/bash precheck.sh 2>&1) || rc=$?
  [[ ! -s unexpected ]] || die "unexpected command $(<unexpected)"
  if (( errors )); then
    [[ " $* " == *" PRECHECK_REPORT_ONLY=1 "* ]] || expected=1
    [[ $output != *'[PASS] 节点预检通过'* ]] || die 'false success'
  else
    expect '[PASS] 节点预检通过'
  fi
  [[ $rc == "$expected" ]] || die "exit $rc, expected $expected"
  awk -v failures="$errors" -v warnings="$warnings" '
    $1 == "[PASS]" { p++ }
    $1 == "[WARN]" { w++ }
    $1 == "[FAIL]" { f++ }
    $1 == "汇总" { ok = (p>0 && $3==p && $5==w+0 && $7==f+0) }
    END { exit !(ok && failures==f+0 && warnings==w+0) }
  ' <<<"$output" || die 'bad summary'
  printf 'ok %s\n' "$scenario"
}

# 场景名、预期失败数、预期警告数、覆盖的环境变量。
run master 0 0
run worker 0 0 NODE_NAME=worker01 NODE_IP=192.0.2.11 CPUS=1 BUSY_PORT=6443 CURL_VERSION=7.29.0
run master-port 1 0 BUSY_PORT=6443
expect '6443'
run old-curl 1 0 CURL_VERSION=7.29.0
expect '--retry-connrefused'
run existing-registry 0 0 REGISTRY_MODE=existing REGISTRY_ADDRESS=registry.example.test/k8s CURL_VERSION=7.29.0
run service-small 1 0 SERVICE_CIDR=10.96.0.0/29
run service-limit 0 0 SERVICE_CIDR=10.96.0.0/28
run invalid-ip 1 0 POD_CIDR=10.256.0.0/16
run unaligned 1 0 POD_CIDR=10.244.0.1/16
run wrong-registry 1 0 REGISTRY_ADDRESS=192.0.2.11:5000/k8s
run low-cpu 1 0 CPUS=1
run overlap 1 0 POD_CIDR=10.96.0.0/16
expect 'Pod 与 Service 网段重叠'
run host-overlap 1 0 POD_CIDR=192.0.2.0/24
expect '192.0.2.10/24'
mkdir -p root/var/lib/containerd
run runtime-conflict 1 0
expect 'containerd'
rmdir root/var/lib/containerd
touch root/etc/kubernetes/admin.conf
run occupied 2 0 KERNEL=4.18.0
expect '4.18.0'
expect 'admin.conf'
run report-only 1 0 PRECHECK_REPORT_ONLY=1
rm root/etc/kubernetes/admin.conf
echo 'MemTotal: 1887436 kB' >root/proc/meminfo
run low-memory 0 1
echo 'MemTotal: 4194304 kB' >root/proc/meminfo
rm bin/losetup
run tools-1.32 0 0 K8S_VERSION=v1.32.13
run tools-1.33 1 0
expect 'losetup'
