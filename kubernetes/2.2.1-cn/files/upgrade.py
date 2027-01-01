#!/usr/bin/env python3
# Single-control-plane kubeadm upgrade. Called as root by the external project.
import hashlib
import ipaddress
import json
import os
from pathlib import Path
import re
import shutil
import socket
import subprocess
import sys
import tarfile
import tempfile
import time

FROM, TO = "v1.32.13", "v1.33.13"
MASTER = "master01"
ROOT = Path("/var/backups/deploy-k8s")
STAGE = Path("/opt/deploy-k8s")
BIN = Path("/usr/bin")
ADMIN = "/etc/kubernetes/admin.conf"
AGENT = "/etc/kubernetes/kubelet.conf"
ETCD = Path("/var/lib/etcd")
TOOLS = ("kubeadm", "kubelet", "kubectl")


class Stop(Exception):
    pass


def require(condition, message):
    if not condition:
        raise Stop(message)


def run(*argv, timeout=90):
    # Capture output privately. Kubeadm diagnostics may include bootstrap details.
    try:
        result = subprocess.run(argv, check=True, text=True, timeout=timeout,
                                stdin=subprocess.DEVNULL, capture_output=True)
    except (OSError, subprocess.SubprocessError):
        raise Stop(f"{Path(argv[0]).name} {argv[1]} 执行失败或超时，请先核查节点现场") from None
    return result.stdout.strip()


def kubectl(*args, config=ADMIN, timeout=90):
    return run(BIN / "kubectl", *args, "--kubeconfig=" + config, timeout=timeout)


def resource(kind, name, namespace=None, config=ADMIN):
    ns = ["-n", namespace] if namespace else []
    return json.loads(kubectl("get", kind, name, "-o", "json", *ns, config=config))


def running_version():
    require(kubectl("get", "--raw=/readyz") == "ok", "API 尚未就绪")
    return json.loads(kubectl("get", "--raw=/version"))["gitVersion"]


def node_info(obj):
    name = obj["metadata"]["name"]
    labels = obj["metadata"]["labels"]
    control = any("node-role.kubernetes.io/" + k in labels for k in ("control-plane", "master"))
    require(control == (name == MASTER), "控制面角色与项目拓扑不符")
    ips = [a["address"] for a in obj["status"]["addresses"] if a["type"] == "InternalIP"]
    require(len(ips) == 1, "只支持单个节点内网地址")
    ready = any(c["type"] == "Ready" and c["status"] == "True" for c in obj["status"]["conditions"])
    return {"uid": obj["metadata"]["uid"], "ip": ips[0], "ready": ready,
            "open": not obj["spec"].get("unschedulable", False),
            "version": obj["status"]["nodeInfo"]["kubeletVersion"]}


def nodes():
    items = json.loads(kubectl("get", "nodes", "-o", "json"))["items"]
    return {n["metadata"]["name"]: node_info(n) for n in items}


def ensure_config(spec, version):
    data = resource("configmap", "kubeadm-config", "kube-system")["data"]["ClusterConfiguration"]
    # Match scalar fields in kubeadm's own serialized ClusterConfiguration only.
    for key, value in {**spec, "kubernetesVersion": version}.items():
        matches = re.findall(r"^[ ]*" + key + r":[ ]*(.+)$", data, re.MULTILINE)
        require(len(matches) == 1 and matches[0].strip("\"'") == value,
                f"kubeadm 配置 {key} 与目标环境不符")


def check_workloads(spec, version):
    for kind, name, image in [
        ("deployment", "coredns", "coredns:" + ("v1.12.0" if version == TO else "v1.11.3")),
        ("daemonset", "kube-proxy", "kube-proxy:" + version),
        ("daemonset", "calico-node", "calico/node:v3.31.7"),
        ("deployment", "calico-kube-controllers", "calico/kube-controllers:v3.31.7"),
    ]:
        kubectl("-n", "kube-system", "rollout", "status", kind + "/" + name,
                "--timeout=180s", timeout=200)
        pod = resource(kind, name, "kube-system")["spec"]["template"]["spec"]
        require(any(c["image"] == spec["imageRepository"] + "/" + image for c in pod["containers"]),
                f"{name} 镜像与项目版本不符")
    pools = json.loads(kubectl("get", "ippools.crd.projectcalico.org", "-o", "json"))["items"]
    require(any(p["spec"]["cidr"] == spec["podSubnet"] and p["spec"].get("vxlanMode") == "Always"
                and p["spec"].get("ipipMode", "Never") == "Never" for p in pools), "Calico 地址池不一致")


def local_node(name, ip):
    require(socket.gethostname().split(".")[0] == name, "SSH 目标主机名与清单不符")
    require(Path(ADMIN).exists() == (name == MASTER), "本机角色与清单不符")
    addresses = json.loads(run("ip", "-j", "-4", "addr", "show", "scope", "global"))
    require(any(a["local"] == ip for link in addresses for a in link["addr_info"]), "实际主机地址不符")
    info = node_info(resource("node", name, config=AGENT))
    require(info["ip"] == ip, "节点内网地址与清单不符")
    return info


def health_before_backup(ip, args):
    cluster, workers, registry, pod, service = args
    spec = {"clusterName": cluster, "controlPlaneEndpoint": ip + ":6443",
            "imageRepository": registry, "podSubnet": pod, "serviceSubnet": service}
    require(running_version() == FROM, "控制面必须为 " + FROM)
    ensure_config(spec, FROM)
    current = nodes()
    require(set(current) == {MASTER, *workers.split(",")}, "现场节点与清单不一致")
    require(len(current) >= 3, "请先增加工作节点，确保排空期间仍有可用工作节点")
    for name, n in current.items():
        require(n["version"] == FROM and n["ready"] and n["open"], f"{name} 非源版本或不可调度")
    check_workloads(spec, FROM)
    return {"cluster": resource("namespace", "kube-system")["metadata"]["uid"],
            "config": spec, "nodes": current}


def save_etcd(folder):
    # The static Pod and the host share the kubeadm data directory. Never stream
    # the snapshot (or the client key) through stdout or SSH task results.
    snapshot = ETCD / (".deploy-" + folder.name + ".db")
    require(not snapshot.exists() and not snapshot.is_symlink(), "快照暂存路径已存在")
    cmd = [BIN / "kubectl", "--kubeconfig=" + ADMIN, "-n", "kube-system",
           "exec", "etcd-" + MASTER, "--", "etcdctl"]
    tls = ["--endpoints=https://127.0.0.1:2379", "--cacert=/etc/kubernetes/pki/etcd/ca.crt",
           "--cert=/etc/kubernetes/pki/etcd/healthcheck-client.crt",
           "--key=/etc/kubernetes/pki/etcd/healthcheck-client.key"]
    members = json.loads(run(*cmd, *tls, "member", "list", "-w", "json"))["members"]
    require(len(members) == 1 and members[0]["name"] == MASTER, "仅支持本机单成员 etcd")
    try:
        run(*cmd, *tls, "snapshot", "save", snapshot, timeout=600)
        # Both supported releases pin etcd 3.5.24-0 with the snapshot status subcommand.
        status = json.loads(run(*cmd, "snapshot", "status", snapshot, "-w", "json", timeout=180))
        require(int(status["revision"]) > 0 and int(status["totalKey"]) > 0, "etcd 快照校验失败")
        shutil.copyfile(snapshot, folder / "etcd.db")
    finally:
        snapshot.unlink(missing_ok=True)


def checksum(path):
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def backup(folder, name, ip, args):
    local = local_node(name, ip)
    require(local["version"] == FROM and local["ready"] and local["open"], "本机不满足备份前提")
    require(run(BIN / "kubeadm", "version", "-o", "short") == FROM, "kubeadm 必须为 " + FROM)
    meta = {"name": name, "ip": ip, "uid": local["uid"], "from": FROM, "to": TO}
    if name == MASTER:
        meta.update(health_before_backup(ip, args))
        require(meta["nodes"][MASTER]["uid"] == local["uid"], "控制面身份不符")
    else:
        require(args == [local["uid"]], "工作节点 UID 与控制面不符")
    if folder.exists():
        require(read_backup(folder, full=True) == meta, "已有备份内容与现场不符")
        return
    tmp = Path(tempfile.mkdtemp(dir=ROOT))
    try:
        if name == MASTER:
            save_etcd(tmp)
        with tarfile.open(tmp / "config.tar.gz", "w:gz") as archive:
            for path in ("etc/kubernetes", "etc/systemd/system/kubelet.service",
                         "var/lib/kubelet/config.yaml", "var/lib/kubelet/kubeadm-flags.env",
                         "var/lib/kubelet/pki"):
                archive.add("/" + path, arcname=path)
        (tmp / "metadata.json").write_text(json.dumps(meta, sort_keys=True))
        (tmp / "SHA256SUMS").write_text("".join(
            f"{checksum(f)}  {f.name}\n" for f in sorted(tmp.iterdir())))
        tmp.rename(folder)
    finally:
        if tmp.exists():
            shutil.rmtree(tmp)


def read_backup(folder, full=False):
    check_directory(folder)
    hashes = dict(line.split("  ", 1)[::-1] for line in (folder / "SHA256SUMS").read_text().splitlines())
    path = folder / "metadata.json"
    require(checksum(path) == hashes[path.name], "备份标识已损坏")
    meta = json.loads(path.read_text())
    require(meta["from"] == FROM and meta["to"] == TO, "备份版本不匹配")
    if full:
        files = ["config.tar.gz"] + (["etcd.db"] if meta["name"] == MASTER else [])
        for f in files:
            path = folder / f
            require(not path.is_symlink() and checksum(path) == hashes[f], f"备份 {f} 摘要不符")
    return meta


def check_directory(path):
    info = path.lstat()
    require(path.is_dir() and not path.is_symlink() and info.st_uid == 0
            and info.st_mode & 0o077 == 0, "备份目录必须仅 root 可访问")


def cluster_nodes(meta):
    require(resource("namespace", "kube-system")["metadata"]["uid"] == meta["cluster"],
            "与备份记录的集群身份不一致")
    current = nodes()
    require(current.keys() == meta["nodes"].keys(), "集群成员已变更")
    for name, previous in meta["nodes"].items():
        node = current[name]
        require(node["uid"] == previous["uid"] and node["ip"] == previous["ip"],
                f"{name} 的 UID 或地址已改变")
        require(node["version"] in (FROM, TO), f"{name} 版本不在升级路径内")
    return current


def check_tools(directory, prefix=""):
    def tool(name):
        return directory / (prefix + name)
    require(run(tool("kubeadm"), "version", "-o", "short") == TO, "目标 kubeadm 不符")
    require(run(tool("kubelet"), "--version") == "Kubernetes " + TO, "目标 kubelet 不符")
    output = run(tool("kubectl"), "version", "--client", "-o", "json")
    require(json.loads(output)["clientVersion"]["gitVersion"] == TO, "目标 kubectl 不符")


def install_tool(name):
    # Replace running programs atomically, avoiding writes through a symlink.
    fd, tmp = tempfile.mkstemp(dir=BIN)
    try:
        with os.fdopen(fd, "wb") as target, (STAGE / ("upgrade-" + name)).open("rb") as source:
            shutil.copyfileobj(source, target)
            os.fchmod(target.fileno(), 0o755)
            os.fsync(target.fileno())
        os.replace(tmp, BIN / name)
    finally:
        Path(tmp).unlink(missing_ok=True)


def control(folder, meta):
    state = cluster_nodes(meta)
    api = running_version()
    if not (folder / "configured").exists():
        if not (folder / "started").exists():
            require(api == FROM and all(n["version"] == FROM and n["ready"] and n["open"]
                                        for n in state.values()), "升级前现场状态已变化")
            ensure_config(meta["config"], FROM)
            check_workloads(meta["config"], FROM)
        require(api in (FROM, TO), "拒绝跨版本或降级")
        check_tools(STAGE, "upgrade-")
        (folder / "started").touch()
        install_tool("kubeadm")
        if api == FROM:
            run(BIN / "kubeadm", "upgrade", "plan", TO, timeout=300)
        # Re-applying the same kubeadm target after interruption is supported.
        run(BIN / "kubeadm", "upgrade", "apply", TO, "--yes", timeout=1200)
        require(running_version() == TO, "控制面未达到目标版本")
        ensure_config(meta["config"], TO)
        (folder / "configured").touch()
    require(running_version() == TO, "控制面不是目标版本")


def worker(folder):
    if not (folder / "configured").exists():
        check_tools(STAGE, "upgrade-")
        (folder / "started").touch()
        install_tool("kubeadm")
        run(BIN / "kubeadm", "upgrade", "node", timeout=600)
        (folder / "configured").touch()


def drain(folder, meta, name):
    current = cluster_nodes(meta)
    node = current[name]
    if (folder / ("complete-" + name)).exists():
        require(node["ready"] and node["open"] and node["version"] == TO, "已完成节点发生漂移")
        return
    require(any(n["open"] and n["ready"] for key, n in current.items()
                if key not in (MASTER, name)), "请确保还有至少一台可调度工作节点")
    marker = folder / ("draining-" + name)
    if not marker.exists():
        require(node["ready"] and node["open"] and node["version"] == FROM, "已有人工封锁或节点状态异常")
        marker.touch()
    # Never bypass PodDisruptionBudget or discard local data to force progress.
    kubectl("drain", name, "--ignore-daemonsets", "--timeout=5m", timeout=330)
    require(not cluster_nodes(meta)[name]["open"], "排空后调度状态异常")


def activate(folder, local):
    require((folder / "configured").exists(), "kubeadm 阶段尚未完成")
    if (folder / "activated").exists():
        check_tools(BIN)
        return
    require(not local["open"], "目标节点仍可调度，拒绝更新 kubelet")
    check_tools(STAGE, "upgrade-")
    install_tool("kubectl")
    install_tool("kubelet")
    check_tools(BIN)
    run("systemctl", "daemon-reload")
    run("systemctl", "restart", "kubelet", timeout=180)
    run("systemctl", "is-active", "--quiet", "kubelet")
    (folder / "activated").touch()


def finish(folder, meta, name):
    marker = folder / ("complete-" + name)
    require((folder / ("draining-" + name)).exists(), "未发现本次排空记录")
    deadline = time.monotonic() + 300
    while True:
        node = cluster_nodes(meta)[name]
        if node["ready"] and node["version"] == TO:
            break
        require(time.monotonic() < deadline, "节点版本或就绪状态未恢复，保留排空状态")
        time.sleep(5)
    if not node["open"]:
        require(not marker.exists(), "已完成节点此后被人工封锁")
        kubectl("uncordon", name)
    require(cluster_nodes(meta)[name]["open"], "未恢复节点调度")
    marker.touch()


def verify(folder, meta):
    require(running_version() == TO, "控制面未达到目标版本")
    ensure_config(meta["config"], TO)
    check_workloads(meta["config"], TO)
    for component in ("kube-apiserver", "kube-controller-manager", "kube-scheduler"):
        pod = resource("pod", component + "-" + MASTER, "kube-system")
        image = meta["config"]["imageRepository"] + "/" + component + ":" + TO
        require(pod["spec"]["containers"][0]["image"] == image and
                pod["status"]["containerStatuses"][0]["ready"], f"{component} 镜像或状态不符")
    for name, n in cluster_nodes(meta).items():
        require((folder / ("complete-" + name)).exists() and n["ready"] and n["open"]
                and n["version"] == TO, f"{name} 尚未完成升级")


def main(args):
    action, point, name, ip, *extra = args
    require(re.fullmatch("[0-9a-f]{32}", point), "恢复点标识无效")
    require(re.fullmatch("[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?", name), "节点别名无效")
    ipaddress.IPv4Address(ip)
    require(os.geteuid() == 0, "需要 root 权限")
    os.environ["PATH"] = "/usr/local/bin:/usr/local/sbin:/usr/bin:/usr/sbin:/bin:/sbin"
    os.umask(0o077)
    if action == "backup":
        ROOT.mkdir(mode=0o700, parents=True, exist_ok=True)
    check_directory(ROOT)
    folder = ROOT / point
    if action == "backup":
        backup(folder, name, ip, extra)
        return

    meta = read_backup(folder, full=action in ("prepare", "verify"))
    if action in ("identity", "drain", "finish"):
        require(meta["name"] == MASTER and meta["nodes"][name]["ip"] == ip, "控制面备份或节点地址不符")
        if action == "identity":
            current = cluster_nodes(meta)
            if extra == ["backup"]:
                require(running_version() == FROM, "源版本已改变")
            else:
                require(extra == ["migrate"] and running_version() == TO
                        and (folder / ("complete-" + MASTER)).exists()
                        and current[MASTER]["version"] == TO and current[MASTER]["ready"],
                        "控制面未完成升级或尚未恢复就绪")
            print(current[name]["uid"])
        else:
            require(running_version() == TO, "控制面尚未就绪")
            (drain if action == "drain" else finish)(folder, meta, name)
        return

    require(meta["name"] == name and meta["ip"] == ip, "备份与节点不匹配")
    local = local_node(name, ip)
    require(local["uid"] == meta["uid"], "节点 UID 已改变")
    if action == "prepare":
        require(local["version"] in (FROM, TO), "拒绝跨版本或降级")
        if not (folder / "started").exists():
            require(local["version"] == FROM and local["ready"] and local["open"], "目标节点已变化")
        check_tools(STAGE, "upgrade-")
    elif action == "control" and name == MASTER:
        control(folder, meta)
    elif action == "worker" and name != MASTER:
        worker(folder)
    elif action == "activate":
        activate(folder, local)
    elif action == "verify" and name == MASTER:
        verify(folder, meta)
    else:
        raise Stop("动作或节点角色无效")


if __name__ == "__main__":
    try:
        main(sys.argv[1:])
    except Stop as err:
        sys.exit(str(err))
    except (OSError, ValueError, KeyError, TypeError, IndexError, tarfile.TarError):
        sys.exit("备份文件、节点资料或集群响应异常，保留现场后核实")
