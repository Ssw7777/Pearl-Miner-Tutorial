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
POOL="127.0.0.1:18888"
if [ -z "$VPS" ]; then
  POOL="global.pearlfortune.org:8888"
  warn "未配置 VPS，将直连矿池（国内大概率连不上）"
fi

echo
say "钱包: $WALLET"
say "worker: $WORKER"
say "矿池: $POOL"
[ -n "$VPS" ] && say "VPS: $VPS"
read -rp "确认继续？[y/N] " ok
[ "$ok" = "y" ] || [ "$ok" = "Y" ] || exit 0

# ---------- 2. 依赖 ----------
say "安装依赖..."
apt-get update -qq
apt-get install -y -qq python3-pynvml >/dev/null

# ---------- 3. 目录 ----------
say "创建目录..."
mkdir -p /home/miner/pearl/srbminer /home/miner/pearl/agent /home/miner/.ssh
chown -R miner:miner /home/miner/pearl /home/miner/.ssh

if [ ! -f /home/miner/pearl/srbminer/SRBMiner-MULTI ]; then
  warn "请手动下载 SRBMiner-MULTI 到 /home/miner/pearl/srbminer/"
  warn "下载地址: https://github.com/doktor83/SRBMiner-Multi/releases"
  warn "解压后把 SRBMiner-MULTI 二进制放到上面那个路径"
fi

# ---------- 4. 启动脚本 ----------
say "写启动脚本..."
cat > /usr/local/bin/pearl-miner-run.sh <<EOF
#!/bin/bash
set -u
WALLET="$WALLET"
WORKER="$WORKER"
POOL="$POOL"
CORE=499
MEMC=810
BIN="/home/miner/pearl/srbminer/SRBMiner-MULTI"

for i in \$(seq 1 90); do [ -e /dev/nvidia0 ] && break; sleep 1; done
if [ "$POOL" = "127.0.0.1:18888" ]; then
  for i in \$(seq 1 90); do
    if (exec 3<>/dev/tcp/127.0.0.1/18888) 2>/dev/null; then exec 3<&-; break; fi
    sleep 1
  done
fi

N=\$(nvidia-smi -L 2>/dev/null | wc -l)
[ "\$N" -ge 1 ] || { echo "no GPU detected"; exit 1; }

COFF=""; MCLK=""
for i in \$(seq 0 \$((N-1))); do
  COFF="\$COFF --gpu-coffset\$i \$CORE"
  MCLK="\$MCLK --gpu-mclock\$i \$MEMC"
done

echo "starting SRBMiner: \$N GPUs | core+\$CORE | mem \$MEMC"
exec "\$BIN" --algorithm pearlhash --pool "\$POOL" --wallet "\$WALLET" \\
     --worker "\$WORKER" --disable-cpu \$COFF \$MCLK
EOF
chmod +x /usr/local/bin/pearl-miner-run.sh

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
WorkingDirectory=/home/miner/pearl/srbminer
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
    warn "  sudo -u miner ssh-copy-id ubuntu@$VPS"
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
    -o StrictHostKeyChecking=no -o BatchMode=yes \\
    -o ServerAliveInterval=10 -o ServerAliveCountMax=6 \\
    -o TCPKeepAlive=yes -o ConnectTimeout=10 \\
    -o ExitOnForwardFailure=yes \\
    -L 127.0.0.1:18888:global.pearlfortune.org:8888 \\
    ubuntu@$VPS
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
systemctl enable pearl-pm pearl-miner pearl-fan.timer pearl-tempguard.timer >/dev/null 2>&1 || true
[ -n "$VPS" ] && systemctl enable pearl-tunnel >/dev/null 2>&1 || true

say "启动..."
systemctl start pearl-pm || true
[ -n "$VPS" ] && systemctl start pearl-tunnel || true
systemctl start pearl-fan.timer pearl-tempguard.timer || true
systemctl start pearl-miner || true

sleep 5
echo
say "===== 安装完成 ====="
echo
echo "  显卡数:  $GPU_N"
echo "  矿工:    $(systemctl is-active pearl-miner)"
echo "  隧道:    $([ -n "$VPS" ] && systemctl is-active pearl-tunnel || echo '未配置')"
echo
echo "下一步："
echo "  1. 看算力:  journalctl -u pearl-miner -f"
echo "  2. 确认超频: nvidia-smi --query-gpu=index,clocks.sm --format=csv"
echo "  3. 调风扇:   sudo nano /etc/pearl-fans.json"
echo "  4. 装监控:   见 docs/08"
echo
