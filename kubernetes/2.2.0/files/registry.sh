#!/bin/bash
# 两个端口共用一个本机存储。节点只能拉取，写入需要本机专用证书。
set -euo pipefail
umask 077
ip=$1
[[ $ip =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]]
config=/etc/deploy-registry
storage=/var/lib/deploy-registry
unit=/etc/systemd/system/deploy-registry@.service
if [[ ! -f $config/installed ]]; then
  for path in "$config" "$storage" "$unit" /usr/local/bin/deploy-registry; do
    [[ ! -e $path && ! -L $path ]] || { echo "拒绝覆盖 $path" >&2; exit 1; }
  done
  if ! id deploy-registry >/dev/null 2>&1; then
    useradd --system --user-group --no-create-home --shell /usr/sbin/nologin deploy-registry
  else
    echo '专用账号 deploy-registry 已被占用' >&2
    exit 1
  fi
  install -d -m 0750 -g deploy-registry "$config"
  install -d -m 0700 -o deploy-registry -g deploy-registry "$storage"
  cd "$config"
  tar -xOf /opt/deploy-k8s/registry.tar.gz registry >registry
  install -m 0755 registry /usr/local/bin/deploy-registry
  rm registry
  openssl req -x509 -newkey rsa:3072 -nodes -sha256 -days 3650 \
    -subj /CN=deploy-registry-ca -addext 'basicConstraints=critical,CA:TRUE' \
    -addext 'keyUsage=critical,keyCertSign,cRLSign' -keyout ca.key -out ca.crt
  for cert in server publisher; do
    openssl req -newkey rsa:3072 -nodes -subj "/CN=$cert" -keyout "$cert.key" -out "$cert.csr"
    if [[ $cert == server ]]; then
      printf 'extendedKeyUsage=serverAuth\nsubjectAltName=IP:%s,IP:127.0.0.1\n' "$ip" >extensions
    else
      echo 'extendedKeyUsage=clientAuth' >extensions
    fi
    openssl x509 -req -in "$cert.csr" -CA ca.crt -CAkey ca.key -CAcreateserial \
      -extfile extensions -days 365 -sha256 -out "$cert.crt"
    rm "$cert.csr" extensions
  done

  install -d -m 0700 push/127.0.0.1:5001
  cat >push/127.0.0.1:5001/hosts.toml <<'EOF'
server = "https://127.0.0.1:5001"
capabilities = ["pull", "resolve", "push"]
ca = "/etc/deploy-registry/ca.crt"
client = [["/etc/deploy-registry/publisher.crt", "/etc/deploy-registry/publisher.key"]]
EOF
  for role in pull push; do
    if [[ $role == push ]]; then
      addr=127.0.0.1:5001
      readonly_mode=false
    else
      addr=$ip:5000
      readonly_mode=true
    fi
    cat >"$role.yml" <<EOF
version: 0.1
storage:
  filesystem:
    rootdirectory: $storage
  maintenance:
    readonly:
      enabled: $readonly_mode
    uploadpurging:
      enabled: false
http:
  addr: "$addr"
  secret: "$(openssl rand -hex 32)"
  tls:
    certificate: $config/server.crt
    key: $config/server.key
EOF
    if [[ $role == push ]]; then
      # Distribution 配置 clientcas 后，默认要求校验客户端证书。
      echo "    clientcas: [$config/ca.crt]" >>"$role.yml"
    fi
  done
  chgrp deploy-registry server.crt server.key ca.crt pull.yml push.yml
  chmod 0640 server.crt server.key ca.crt pull.yml push.yml
  cat >"$unit" <<'EOF'
[Unit]
Description=Deploy Distribution %i
Wants=network-online.target
After=network-online.target

[Service]
User=deploy-registry
Group=deploy-registry
ExecStart=/usr/local/bin/deploy-registry serve /etc/deploy-registry/%i.yml
Restart=on-failure
RestartSec=3
NoNewPrivileges=yes
PrivateTmp=yes
ProtectHome=yes
ProtectSystem=strict
ReadWritePaths=/var/lib/deploy-registry
Environment=OTEL_TRACES_EXPORTER=none

[Install]
WantedBy=multi-user.target
EOF
  install -d -m 0755 /etc/systemd/system/deploy-registry@pull.service.d
  printf '[Service]\nReadWritePaths=\n' >/etc/systemd/system/deploy-registry@pull.service.d/readonly.conf
  chmod 0644 "$unit" /etc/systemd/system/deploy-registry@pull.service.d/readonly.conf
  printf '%s\n' "$ip" >installed
fi

cd "$config"
[[ $(cat installed) == "$ip" ]] || { echo '控制面地址与既有证书不符' >&2; exit 1; }
openssl verify -CAfile ca.crt -verify_ip "$ip" -purpose sslserver server.crt
openssl verify -CAfile ca.crt -purpose sslclient publisher.crt
systemctl daemon-reload
systemctl enable --now deploy-registry@pull.service deploy-registry@push.service
probe=(curl --fail --silent --show-error --noproxy '*' --retry 8 --retry-connrefused --retry-delay 1 --max-time 5 --cacert ca.crt)
"${probe[@]}" "https://$ip:5000/v2/"
"${probe[@]}" --cert publisher.crt --key publisher.key https://127.0.0.1:5001/v2/
if curl --silent --fail --noproxy '*' --max-time 5 --cacert ca.crt https://127.0.0.1:5001/v2/; then
  echo '本机发布端没有强制校验客户端证书' >&2
  exit 1
fi
