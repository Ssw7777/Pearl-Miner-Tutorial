#!/bin/bash
# Pearl 挖矿一键安装脚本
# 适用：Ubuntu 22.04 / 24.04，已装好 NVIDIA 驱动
#
# 用法：
#   sudo bash install.sh
#
# 会问你三个问题：钱包地址、worker 名、VPS 地址（直连就留空）

set -e

RED='\033[0;31m'; GRN='\033[0;32m'; YEL='\033[1;33m'; NC='\033[0m'
say() { echo -e "${GRN}[+]${NC} $*"; }
warn() { echo -e "${YEL}[!]${NC} $*"; }
die() { echo -e "${RED}[x]${NC} $*" >&2; exit 1; }

[ "$(id -u)" = "0" ] || die "请用 sudo 运行"

BIN=/opt/pearl/srbminer/SRBMiner-MULTI
[ -f "$BIN" ] && [ -x "$BIN" ] || die "先按 docs/04 将核验过的矿工安装到 $BIN"
for p in /opt /opt/pearl /opt/pearl/srbminer "$BIN"; do
  [ ! -L "$p" ] && [ "$(stat -c %u "$p")" = 0 ] && [ $((8#$(stat -c %a "$p") & 022)) -eq 0 ] || die "程序及上层目录必须由 root 所有且普通用户不可写：$p"
done

# ---------- 0. 检查环境 ----------
say "检查环境..."
command -v nvidia-smi >/dev/null || die "nvidia-smi 不存在，请先装 NVIDIA 驱动（见 docs/02）"
GPU_N=$(nvidia-smi -L 2>/dev/null | wc -l)
[ "$GPU_N" -ge 1 ] || die "没有检测到显卡"
say "检测到 $GPU_N 张显卡"

if ! id miner >/dev/null 2>&1; then
  say "创建 miner 用户"
  useradd -m -s /bin/bash miner
fi

# ---------- 1. 交互输入 ----------
echo
read -rp "钱包地址: " WALLET
[ -n "$WALLET" ] || die "钱包地址不能为空"

read -rp "worker 名（默认 rig1）: " WORKER
WORKER="${WORKER:-rig1}"

read -rp "VPS 地址（直连矿池就留空）: " VPS
[[ "$WALLET" =~ ^prl1[a-z0-9]+$ && "$WORKER" =~ ^[A-Za-z0-9_.-]+$ && ( -z "$VPS" || "$VPS" =~ ^[A-Za-z0-9][A-Za-z0-9.-]*$ ) ]] || die "请核对钱包、worker、VPS 主机名"
read -rp "矿池主机名（按矿池公布的信息）: " POOL_HOST
read -rp "矿池 TCP 端口: " POOL_PORT
[[ "$POOL_HOST" =~ ^[A-Za-z0-9][A-Za-z0-9.-]*$ && "$POOL_PORT" =~ ^[1-9][0-9]{0,4}$ ]] && (( POOL_PORT<=65535 )) || die "矿池主机或端口无效"
POOL="$POOL_HOST:$POOL_PORT"
if [ -n "$VPS" ]; then
  read -rp "跳板 SSH 用户: " JUMP_USER
  read -rp "矿机上空闲的本地转发端口: " LOCAL_PORT
  [[ "$JUMP_USER" =~ ^[a-z_][a-z0-9_-]*$ && "$LOCAL_PORT" =~ ^[1-9][0-9]{0,4}$ ]] && (( LOCAL_PORT>=1024 && LOCAL_PORT<=65535 )) || die "SSH 用户或本地端口无效"
  POOL="localhost:$LOCAL_PORT"
fi

read -rp "确认继续？[y/N] " ok
[ "$ok" = "y" ] || [ "$ok" = "Y" ] || exit 0

# ---------- 2. 依赖 ----------
say "安装依赖..."
apt-get update -qq
apt-get install -y -qq python3-pynvml >/dev/null

# ---------- 3. 目录 ----------
say "创建目录..."
install -d -o miner -g miner -m 700 /home/miner/.ssh

# ---------- 4. 启动脚本 ----------
say "安装本机配置和启动器..."
cfg=$(mktemp /etc/.pearl-miner.XXXXXX)
chmod 600 "$cfg"
printf 'WALLET=%q\nWORKER=%q\nPOOL=%q\n' "$WALLET" "$WORKER" "$POOL" > "$cfg"
mv -f "$cfg" /etc/pearl-miner.conf
install -o root -g root -m 0755 "$(dirname "$0")/pearl-miner-run.sh" /usr/local/bin/pearl-miner-run.sh

# ---------- 5. 风扇 ----------
say "安装风扇脚本..."
cp "$(dirname "$0")/pearl-fan.py" /usr/local/bin/pearl-fan.py
cp "$(dirname "$0")/pearl-fan-set" /usr/local/bin/pearl-fan-set
chmod +x /usr/local/bin/pearl-fan.py /usr/local/bin/pearl-fan-set

cat > /etc/pearl-fans.json <<'EOF'
{
  "default": 70,
  "by_bus": {}
}
EOF

# ---------- 6. 温度保护 ----------
say "安装温度保护..."
cp "$(dirname "$0")/pearl-tempguard.sh" /usr/local/bin/pearl-tempguard.sh
chmod +x /usr/local/bin/pearl-tempguard.sh

# ---------- 7. systemd ----------
say "安装 systemd 服务..."

cat > /etc/systemd/system/pearl-pm.service <<'EOF'
[Unit]
Description=Enable NVIDIA persistence mode (required for OC)
After=network-online.target
Before=pearl-miner.service

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStartPre=/bin/sh -c "for i in $(seq 1 90); do [ -e /dev/nvidia0 ] && exit 0; sleep 1; done; exit 1"
ExecStart=/usr/bin/nvidia-smi -pm 1

[Install]
WantedBy=multi-user.target
EOF

cat > /etc/systemd/system/pearl-miner.service <<'EOF'
[Unit]
Description=Pearl miner (auto GPU count)
After=pearl-tunnel.service
Wants=pearl-tunnel.service

[Service]
User=root
WorkingDirectory=/opt/pearl/srbminer
Environment=CUDA_DEVICE_ORDER=PCI_BUS_ID
ExecStartPre=-/usr/bin/pkill -9 -f SRBMiner-MULTI
ExecStart=/usr/local/bin/pearl-miner-run.sh
CPUQuota=65%
Restart=always
RestartSec=10
KillMode=mixed
TimeoutStopSec=20

[Install]
WantedBy=multi-user.target
EOF

cat > /etc/systemd/system/pearl-fan.service <<'EOF'
[Unit]
Description=Pearl fixed fan speed (NVML, independent of miner)
After=pearl-miner.service

[Service]
Type=oneshot
ExecStartPre=/bin/sleep 45
ExecStart=/usr/bin/python3 /usr/local/bin/pearl-fan.py --config /etc/pearl-fans.json
EOF

cat > /etc/systemd/system/pearl-fan.timer <<'EOF'
[Unit]
Description=Re-apply Pearl fan speed every 2 minutes
[Timer]
OnBootSec=120
OnUnitActiveSec=120
AccuracySec=10s
[Install]
WantedBy=timers.target
EOF

cat > /etc/systemd/system/pearl-tempguard.service <<'EOF'
[Unit]
Description=Pearl GPU temperature guard
After=pearl-miner.service

[Service]
Type=oneshot
ExecStart=/usr/local/bin/pearl-tempguard.sh
EOF

cat > /etc/systemd/system/pearl-tempguard.timer <<'EOF'
[Unit]
Description=Run Pearl temp guard every 30s
[Timer]
OnBootSec=60
OnUnitActiveSec=30
AccuracySec=5s
[Install]
WantedBy=timers.target
EOF

# 隧道（只在填了 VPS 时创建）
if [ -n "$VPS" ]; then
  say "配置 SSH 隧道..."
  if [ ! -f /home/miner/.ssh/id_ed25519 ]; then
    sudo -u miner ssh-keygen -t ed25519 -N "" -f /home/miner/.ssh/id_ed25519
    warn "已生成密钥，请执行："
    warn "  sudo -u miner ssh-copy-id $JUMP_USER@$VPS"
    warn "然后再运行： sudo systemctl restart pearl-tunnel"
  fi

  cat > /etc/systemd/system/pearl-tunnel.service <<EOF
[Unit]
Description=Pearl pool SSH tunnel
After=network-online.target
Wants=network-online.target

[Service]
User=miner
ExecStart=/usr/bin/ssh -i /home/miner/.ssh/id_ed25519 -N \\
    -o StrictHostKeyChecking=yes -o BatchMode=yes \\
    -o ServerAliveInterval=10 -o ServerAliveCountMax=6 \\
    -o TCPKeepAlive=yes -o ConnectTimeout=10 \\
    -o ExitOnForwardFailure=yes \\
    -L 127.0.0.1:$LOCAL_PORT:$POOL_HOST:$POOL_PORT \\
    $JUMP_USER@$VPS
Restart=always
RestartSec=3

[Install]
WantedBy=multi-user.target
EOF
fi

# ---------- 8. sudoers ----------
say "配置最小权限..."
cat > /etc/sudoers.d/pearl-miner-ctl <<'EOF'
miner ALL=(root) NOPASSWD: /bin/systemctl start pearl-miner, \
                           /bin/systemctl stop pearl-miner, \
                           /bin/systemctl restart pearl-miner, \
                           /bin/systemctl is-active pearl-miner, \
                           /usr/local/bin/pearl-fan-set
EOF
chmod 440 /etc/sudoers.d/pearl-miner-ctl
visudo -c -f /etc/sudoers.d/pearl-miner-ctl

# ---------- 9. 锁定驱动 ----------
say "锁定 NVIDIA 驱动包（防止自动升级后显卡消失）..."
for pkg in $(dpkg -l | awk '/^ii/ && $2 ~ /^(nvidia-driver|libnvidia-compute|nvidia-kernel-common|nvidia-utils)/ {print $2}'); do
  apt-mark hold "$pkg" >/dev/null && echo "  hold $pkg"
done

grep -q 'nvidia-' /etc/apt/apt.conf.d/50unattended-upgrades 2>/dev/null || \
  printf 'Unattended-Upgrade::Package-Blacklist { "nvidia-"; "libnvidia-"; };\n' \
    >> /etc/apt/apt.conf.d/50unattended-upgrades

# ---------- 10. 启动 ----------
say "启用服务..."
systemctl daemon-reload
units=(pearl-pm pearl-miner pearl-fan.timer pearl-tempguard.timer)
if [ -n "$VPS" ]; then units+=(pearl-tunnel); fi
systemctl enable "${units[@]}"
systemctl start --no-block "${units[@]}"
deadline=$((SECONDS+17))
while (( SECONDS < deadline )); do
  state=$(timeout 1 systemctl show pearl-miner -p ActiveState --value) || exit 2
  [ "$state" != failed ] || die "矿工启动失败，请查本轮 journal"
  inv=$(timeout 1 systemctl show pearl-miner -p InvocationID --value) || exit 2
  if [[ "$state" == active && "$inv" =~ ^[a-f0-9]{32}$ ]]; then
    j=$(timeout 1 journalctl -b "_SYSTEMD_INVOCATION_ID=$inv" -n 160 -o cat --no-pager) || exit 2
    if grep -Eq 'Hashrate[[:space:]]+[0-9.]*[1-9][0-9.]* TH/s' <<<"$j" && grep -qi 'share accepted' <<<"$j"; then
      say "安装完成，已见本轮算力和接受份额"; exit 0
    fi
  fi
  sleep .5
done
warn "已部署，算力或接受份额待确认。用 journalctl -u pearl-miner -b -f 查看。"
exit 2
