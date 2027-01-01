#!/bin/bash
# 新装预检。用 script_file 在目标端内联执行，不写目录、不加载模块、不启动服务。
# 不使用 set -e，单项失败后继续收集其余问题。
set -u
export LC_ALL=C
passed=0 warnings=0 failures=0
pass() { ((++passed));   printf '  [PASS] %s\n' "$*"; }
warn() { ((++warnings)); printf '  [WARN] %s\n' "$*"; }
fail() { ((++failures)); printf '  [FAIL] %s\n' "$*"; }
has() { command -v "$1" >/dev/null 2>&1; }
exists() { [[ -e $1 || -L $1 ]]; }

check_identity() {
  local short
  if (( EUID != 0 )); then
    fail '当前未提权至 root，请核对 SSH 账户和免交互 sudo'
  fi
  if [[ $CONTROL_PLANE != master01 || $ETCD_NODES != master01 || -z $WORKERS || ,$WORKERS, == *,master01,* ]]; then
    fail '清单需由 master01 单独承担 control_plane 和 etcd，另设至少一台 worker'
  else
    pass '拓扑符合单控制面、本机 etcd 和独立工作节点要求'
  fi
  short=$(hostname -s 2>/dev/null)
  if [[ $NODE_NAME =~ ^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$ && $short == "$NODE_NAME" ]]; then
    pass "短主机名 $short"
  else
    fail "短主机名 $short 与清单不符或名称无效，请核对 hostname -s 和清单别名"
  fi
  [[ $CLUSTER_NAME =~ ^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$ ]] || fail 'cluster.name 应为合法的 DNS 标签'
  [[ $K8S_VERSION == v1.32.13 || $K8S_VERSION == v1.33.13 ]] || fail '仅支持 v1.32.13 和 v1.33.13'
  [[ $NETWORK_PLUGIN == calico ]] || fail 'network.plugin 应为 calico'
}

check_tools() {
  local cmd
  local -a missing=()
  local -a required=(bash hostname uname systemctl openssl curl ip iptables conntrack mount nsenter tc
    modprobe sysctl tar gzip timeout awk sed sha256sum base64 cmp grep wc cut install stat mv ln chmod
    chown mkdir rm cat mktemp touch)
  [[ $K8S_VERSION == v1.33.13 ]] && required+=(losetup cp)
  if [[ $NODE_NAME == master01 && $REGISTRY_MODE == managed ]]; then
    required+=(id useradd chgrp)
  fi
  for cmd in "${required[@]}"; do
    has "$cmd" || missing+=("$cmd")
  done
  if (( ${#missing[@]} )); then
    fail "缺少命令 ${missing[*]}，请按 README 的系统依赖表补齐并核对 sudo PATH"
  else
    pass "系统工具齐全（${#required[@]} 项）"
  fi
}

check_system() {
  local os arch kernel libc cg controllers name
  os=$(sed -n 's/^PRETTY_NAME=//p' /etc/os-release 2>/dev/null)
  arch=$(uname -sm 2>/dev/null)
  kernel=$(uname -r 2>/dev/null)
  libc=$(getconf GNU_LIBC_VERSION 2>/dev/null)
  printf '  系统 %s · %s\n' "${os:-未知发行版}" "$arch"
  [[ $arch == 'Linux x86_64' ]] || fail '当前制品仅支持 Linux x86_64，请使用 amd64 主机'
  [[ -d /run/systemd/system ]] || fail '需要以 systemd 启动的专用主机'
  if [[ $libc == glibc* ]]; then
    pass "$libc"
  elif [[ -e /lib64/ld-linux-x86-64.so.2 ]]; then
    warn 'getconf 未确认 glibc，请核实 kubelet 和 containerd 动态库'
  else
    fail '缺少 glibc 动态加载器，请选用 glibc 发行版'
  fi
  if [[ $kernel =~ ^([0-9]+)\.([0-9]+)\. ]] &&
     (( BASH_REMATCH[1] > 5 || (BASH_REMATCH[1] == 5 && BASH_REMATCH[2] >= 10) )); then
    pass "内核 $kernel（要求 ≥ 5.10）"
  else
    fail "内核 $kernel 不满足 Calico 3.31 的 5.10+ 基线，请升级后重启或更换系统"
  fi
  if [[ -r /proc/swaps ]] && [[ $(wc -l </proc/swaps) == 1 ]]; then
    pass 'Swap 已关闭'
  else
    fail '无法确认 Swap 已关闭，请核对 /proc/swaps 并持久关闭 Swap'
  fi
  cg=$(stat -fc %T /sys/fs/cgroup 2>/dev/null)
  if [[ $cg == cgroup2fs && -r /sys/fs/cgroup/cgroup.controllers ]]; then
    controllers=$(</sys/fs/cgroup/cgroup.controllers)
    local -a missing=()
    for name in cpu cpuset memory pids; do
      [[ " $controllers " == *" $name "* ]] || missing+=("$name")
    done
    if (( ${#missing[@]} )); then
      fail "cgroup v2 缺少 ${missing[*]}，请核对内核和引导参数"
    else
      pass 'cgroup v2（cpu cpuset memory pids）'
    fi
  elif [[ $cg == tmpfs && -d /sys/fs/cgroup/memory ]]; then
    warn 'cgroup v1 已进入维护模式，建议迁移至 v2'
  else
    fail '未找到可用的 cgroup 层级，请核对内核和挂载配置'
  fi
}

check_resources() {
  local cpu mem path dir free
  cpu=$(nproc 2>/dev/null)
  mem=$(awk '/^MemTotal:/ {print int($2/1024)}' /proc/meminfo 2>/dev/null)
  if [[ ! $cpu =~ ^[1-9][0-9]*$ || ! $mem =~ ^[1-9][0-9]*$ ]]; then
    fail '无法读取 CPU 或内存，请核对 nproc 和 /proc/meminfo'
  elif [[ $NODE_NAME == master01 ]] && (( cpu < 2 || mem < 1700 )); then
    fail "控制面仅 $cpu 核 $mem MiB，kubeadm 至少需要 2 核和 1700 MiB，请扩容"
  elif (( mem < 2048 )); then
    warn "CPU $cpu 核，内存 $mem MiB，建议每台至少 2 GiB"
  else
    pass "CPU $cpu 核，内存 $mem MiB"
  fi
  local -a paths=(/tmp /var/tmp /opt/deploy-k8s /var/lib/containerd)
  [[ $NODE_NAME == master01 && $REGISTRY_MODE == managed ]] && paths+=(/var/lib/deploy-registry)
  for path in "${paths[@]}"; do
    dir=$path
    while [[ ! -d $dir && $dir != / ]]; do dir=${dir%/*}; dir=${dir:-/}; done
    free=$(df -Pk "$dir" 2>/dev/null | awk 'NR==2 {print $4}')
    if [[ ! $free =~ ^[0-9]+$ ]]; then
      warn "无法获取 $path 所在分区容量，请手动核对 df -h"
    elif (( free == 0 )); then
      fail "$path 所在分区已满，请释放空间"
    elif (( free < 20*1024*1024 )); then
      warn "$path 所在分区剩余 $((free/1024)) MiB，低于 20 GiB，请评估镜像及暂存空间"
    else
      pass "$path 所在分区剩余 $((free/1024/1024)) GiB"
    fi
  done
}

check_kernel_features() {
  local mod
  local -a missing=()
  # 已加载、编入内核或能由安装脚本加载均可。-n 只解析模块依赖。
  for mod in overlay br_netfilter vxlan nf_conntrack ip_set; do
    [[ -d /sys/module/$mod ]] || modprobe -n "$mod" >/dev/null 2>&1 || missing+=("$mod")
  done
  if (( ${#missing[@]} )); then
    fail "未检测到内核模块 ${missing[*]}，请核对当前内核的模块包及 modules.builtin"
  else
    pass '内核支持 overlay br_netfilter vxlan nf_conntrack ip_set'
  fi
  [[ -d /sys/fs/bpf ]] || fail '缺少 /sys/fs/bpf，请核对内核 BPF 文件系统支持'
}

# 调用前只接受十进制 IPv4。网络计算使用 bash 的整数，禁止把配置原文送入算术表达式。
parse_cidr() {
  local octet ip=0 bits
  [[ $1 =~ ^([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})/([0-9]|[12][0-9]|3[0-2])$ ]] || return 1
  bits=${BASH_REMATCH[5]}
  for octet in "${BASH_REMATCH[@]:1:4}"; do
    [[ $octet != 0?* ]] && (( 10#$octet <= 255 )) || return 1
    ip=$((ip * 256 + 10#$octet))
  done
  first=$((ip >> (32-bits) << (32-bits)))
  last=$((first + (1 << (32-bits)) - 1))
  [[ $2 == host ]] || (( ip == first && bits > 0 && bits <= 28 ))
}

check_network() {
  local first last pod_start pod_end svc_start svc_end addresses cidr found=no
  # kubeadm 默认按 /24 分配节点网段，掩码差最多为 16。Service 需容纳 10 至 2^20 个地址。
  if ! parse_cidr "$POD_CIDR" network || (( last - first < 255 || last - first >= 16777216 )); then
    fail 'network.podCIDR 应为对齐的 IPv4 网段，前缀长度需在 /8 到 /24 之间'
    return
  fi
  pod_start=$first pod_end=$last
  if ! parse_cidr "$SERVICE_CIDR" network || (( last - first >= 1048576 )); then
    fail 'network.serviceCIDR 应为对齐的 IPv4 网段，前缀长度需在 /12 到 /28 之间'
    return
  fi
  svc_start=$first svc_end=$last
  if (( pod_start <= svc_end && svc_start <= pod_end )); then
    fail 'Pod 与 Service 网段重叠，请调整 network.podCIDR 或 network.serviceCIDR'
  else
    pass "Pod $POD_CIDR 与 Service $SERVICE_CIDR 不重叠"
  fi
  if ! addresses=$(ip -4 -o addr show scope global 2>/dev/null); then
    fail '无法读取本机 IPv4，请核对 iproute2'
    return
  fi
  while read -r _ _ _ cidr _; do
    [[ -n $cidr ]] || continue
    [[ ${cidr%/*} == "$NODE_IP" ]] && found=yes
    if ! parse_cidr "$cidr" host; then
      warn "无法解析本机地址 $cidr，请核对网段"
    elif (( (first <= pod_end && pod_start <= last) || (first <= svc_end && svc_start <= last) )); then
      fail "本机 $cidr 所在网段与集群网段重叠，请调整 Pod 或 Service 网段"
    fi
  done <<<"$addresses"
  if [[ $found == yes ]]; then
    pass "清单 IPv4 $NODE_IP 已绑定"
  else
    fail "本机没有清单指定的全局 IPv4 $NODE_IP，请核对 inventory.yaml"
  fi
}

check_ports() {
  local sockets port
  local -a ports=(10250) busy=()
  if [[ $NODE_NAME == master01 ]]; then
    ports+=(6443 2379 2380 10257 10259)
    if [[ $REGISTRY_MODE == managed ]] && ! exists /etc/deploy-registry/installed; then
      ports+=(5000 5001)
    fi
  fi
  if ! sockets=$(ss -H -ltn 2>/dev/null); then
    warn '无法读取 TCP 监听列表，请使用 ss -ltn 手动核对端口占用'
    return
  fi
  for port in "${ports[@]}"; do
    if awk -v p="$port" '$4 ~ (":" p "$") {used=1} END {exit !used}' <<<"$sockets"; then
      busy+=("$port")
    fi
  done
  if (( ${#busy[@]} )); then
    fail "新装所需 TCP 端口已被占用 ${busy[*]}，请核对监听服务和节点用途"
  else
    pass "未发现 TCP 端口占用 ${ports[*]}"
  fi
}

check_new_node() {
  local path
  for path in /etc/kubernetes/{admin.conf,kubelet.conf,bootstrap-kubelet.conf,manifests/*.yaml} \
      /var/lib/etcd/member /var/lib/calico/nodename /etc/cni/net.d/*.{conf,conflist}; do
    if exists "$path"; then
      fail "发现已有集群或网络配置 $path，请确认节点用途，勿直接清理数据"
      return
    fi
  done
  pass '未发现已有集群或 CNI 配置'
}

check_runtime() {
  local cmd path cfg item
  local -a conflicts=()
  # 与 runtime.sh 的搜索顺序一致。
  local PATH=/usr/local/bin:/usr/local/sbin:/usr/bin:/usr/sbin:/bin:/sbin
  if [[ $RUNTIME_MODE == managed ]] && [[ ! -f /opt/deploy-k8s/runtime.installed ]]; then
    for cmd in containerd ctr runc; do
      has "$cmd" && conflicts+=("$cmd")
    done
    for path in /etc/containerd/config.toml /var/lib/containerd /etc/systemd/system/containerd.service; do
      exists "$path" && conflicts+=("$path")
    done
    if (( ${#conflicts[@]} )); then
      fail "托管安装会与 ${conflicts[*]} 冲突，请选干净节点或核实 runtime.mode=existing"
    else
      pass '未发现阻止托管安装的 containerd 或 runc'
    fi
    return
  fi
  if [[ $RUNTIME_MODE != existing && $RUNTIME_MODE != managed ]]; then
    fail 'runtime.mode 应为 managed 或 existing'
    return
  fi
  if ! timeout 10 systemctl is-active --quiet containerd 2>/dev/null || [[ ! -S /run/containerd/containerd.sock ]]; then
    fail '已有运行时需要活动的 containerd 服务及 /run/containerd/containerd.sock'
    return
  fi
  if ! ctr --version 2>/dev/null | grep -Eq ' v?1\.7\.' || ! runc --version >/dev/null 2>&1; then
    fail '请核对 ctr 1.7.x 和 runc，确保两者可执行'
  fi
  if timeout 10 ctr --address /run/containerd/containerd.sock plugins ls 2>/dev/null |
      awk '$1=="io.containerd.grpc.v1" && $2=="cri" && $NF=="ok" {ok=1} END {exit !ok}'; then
    pass 'containerd CRI 插件已就绪'
  else
    fail '请核对 containerd 的 CRI 插件和本机 socket'
  fi
  # 仅匹配项目要求的配置，不打印可能含仓库凭据的原始内容。
  if ! cfg=$(timeout 10 containerd config dump 2>/dev/null); then
    fail '无法读取 containerd 配置，请核对服务和配置文件'
    return
  fi
  for item in 'SystemdCgroup = true' 'config_path = "/etc/containerd/certs.d"' \
      "sandbox_image = \"$REGISTRY_ADDRESS/pause:3.10\""; do
    [[ $cfg == *"$item"* ]] || fail "请核对 containerd 配置项 ${item%% *} 与项目要求"
  done
}

check_registry() {
  local host path curl_version ssl_ok=yes
  host=${REGISTRY_ADDRESS%%/*}
  if [[ ! $REGISTRY_ADDRESS =~ ^[a-z0-9]([a-z0-9.-]*[a-z0-9])?(:[1-9][0-9]{0,4})?(/[a-z0-9]+([._-][a-z0-9]+)*)*$ ||
        $host == *..* || ( $host != *.* && $host != *:* ) ]] ||
        { [[ $host == *:* ]] && (( ${host##*:} > 65535 )); }; then
    fail 'registry.address 应为合法的仓库前缀，请去掉协议和凭据并核对端口'
    return
  fi
  case "${REGISTRY_PUBLISH,,}" in
    true|false) ;;
    *) fail 'registry.publish 应为布尔值' ;;
  esac
  if [[ $REGISTRY_MODE == existing ]]; then
    pass '复用外部仓库，部署前还需确认 TLS 信任和镜像权限'
    return
  fi
  if [[ $REGISTRY_MODE != managed || $REGISTRY_ADDRESS != "$MASTER_IP:5000/k8s" || ${REGISTRY_PUBLISH,,} != true ]]; then
    fail '自建仓库要求 registry.mode=managed、address 为 master01 的 IPv4 加 :5000/k8s 且 publish=true'
    return
  fi
  [[ $NODE_NAME == master01 ]] || return 0
  if [[ ! -f /etc/deploy-registry/installed ]]; then
    if id deploy-registry >/dev/null 2>&1; then
      fail '专用账户 deploy-registry 已存在，请确认是否有旧仓库或未完成的安装'
    fi
    for path in /etc/deploy-registry /var/lib/deploy-registry /etc/systemd/system/deploy-registry@.service /usr/local/bin/deploy-registry; do
      if exists "$path"; then
        fail "自建仓库拒绝覆盖 $path，请核对既有数据和安装状态"
        break
      fi
    done
    if ! openssl req -help 2>&1 | grep -q -- '-addext'; then
      ssl_ok=no
      fail 'OpenSSL 缺少 req -addext，请使用支持此选项的版本（建议 1.1.1+）'
    fi
  elif [[ -L /etc/deploy-registry/installed || $(</etc/deploy-registry/installed) != "$MASTER_IP" ]]; then
    fail '已有自建仓库的证书地址与 master01 不一致，请核对控制面 IP'
  fi
  if ! openssl verify -help 2>&1 | grep -q -- '-verify_ip'; then
    ssl_ok=no
    fail 'OpenSSL 缺少 verify -verify_ip，请更新 openssl'
  fi
  [[ $ssl_ok == yes ]] && pass 'OpenSSL 支持自建仓库所需的证书选项'
  # -q 禁用用户配置，--version 只检查本机客户端选项，不发起 HTTP 请求。
  curl_version=$(curl -q --version 2>/dev/null | awk 'NR==1 {print $2}')
  if curl -q --retry-connrefused --version >/dev/null 2>&1; then
    pass "curl $curl_version 支持自建仓库重试选项"
  else
    fail "curl $curl_version 不支持 --retry-connrefused，请安装 curl 7.52.0+"
  fi
}

printf '\n%s (%s) · Kubernetes %s · 新装预检\n' "$NODE_NAME" "$NODE_IP" "$K8S_VERSION"
check_tools
check_identity
check_system
check_resources
check_kernel_features
check_network
check_new_node
check_ports
check_runtime
check_registry
printf '  汇总  通过 %d  警告 %d  失败 %d\n' "$passed" "$warnings" "$failures"
if (( failures )); then
  # CLI 收集报告后再判定，避免失败事件把整份报告重复打印。
  [[ ${PRECHECK_REPORT_ONLY:-0} == 1 ]] && exit 0
  exit 1
fi
printf '  [PASS] 节点预检通过\n'
