# 04 · 矿工安装与配置

> 目标：让 SRBMiner 稳定跑起来，开机自启，日志可查，CPU 不被打满。

---

## 4.1 选矿工

| 矿工 | 支持 PRL | 超频 | 说明 |
|---|---|---|---|
| **SRBMiner-MULTI** | ✅ | ✅ NVML 偏移 | Linux 下首选，支持多卡 |
| pfminer | ✅ | ❌ Windows 不支持 | Windows 下用，Linux 也能用但超频受限 |
| OneZeroMiner | ✅ | 部分 | 备选 |

本教程用 **SRBMiner-MULTI**（Linux）。

---

## 4.2 下载与解压

```bash
# 建目录
mkdir -p ~/pearl/srbminer && cd ~/pearl/srbminer

# 从官网下载 Linux 版本（https://github.com/doktor83/SRBMiner-Multi/releases）
# 用 wget 或者手动上传到服务器
wget https://github.com/doktor83/SRBMiner-Multi/releases/download/3.9.2/SRBMiner-Multi-3-9-2-Linux.tar.gz
tar -xzf SRBMiner-Multi-3-9-2-Linux.tar.gz
cd SRBMiner-Multi-3-9-2
ls
# SRBMiner-MULTI  ← 可执行文件
```

确认能跑：

```bash
./SRBMiner-MULTI --help | head -20
```

---

## 4.3 启动脚本（关键：参数顺序）

**不要直接在命令行里写一长串参数**，用启动脚本，方便改配置、自动数卡。

```bash
sudo tee /usr/local/bin/pearl-miner-run.sh > /dev/null <<'EOF'
#!/bin/bash
# Pearl 矿工启动器
# 关键：所有 --gpu-coffsetN 必须集中在前面，--gpu-mclockN 集中在后面
#       交错传入会被 SRBMiner 静默忽略（实测）
set -u

WALLET="YOUR_WALLET_ADDRESS"
WORKER="rig1"
POOL="127.0.0.1:18888"      # 隧道入口；直连写 global.pearlfortune.org:8888
CORE=499                    # 核心偏移 MHz
MEMC=810                    # 显存频率
BIN="/home/miner/pearl/srbminer/SRBMiner-MULTI"

# 1) 等 NVIDIA 驱动就绪（最多 90 秒）
for i in $(seq 1 90); do
  [ -e /dev/nvidia0 ] && break
  sleep 1
done

# 2) 等隧道端口（最多 90 秒）
for i in $(seq 1 90); do
  if (exec 3<>/dev/tcp/127.0.0.1/18888) 2>/dev/null; then exec 3<&-; break; fi
  sleep 1
done

# 3) 自动数卡
N=$(nvidia-smi -L 2>/dev/null | wc -l)
[ "$N" -ge 1 ] || { echo "no GPU detected"; exit 1; }

# 4) 生成分组超频参数
COFF=""; MCLK=""
for i in $(seq 0 $((N-1))); do
  COFF="$COFF --gpu-coffset$i $CORE"
  MCLK="$MCLK --gpu-mclock$i $MEMC"
done

echo "starting SRBMiner: $N GPUs | core+$CORE | mem $MEMC"
exec "$BIN" --algorithm pearlhash --pool "$POOL" --wallet "$WALLET" \
     --worker "$WORKER" --disable-cpu $COFF $MCLK
EOF

sudo chmod +x /usr/local/bin/pearl-miner-run.sh
```

### 为什么参数要分组

SRBMiner 解析参数时，`--gpu-coffsetN` 和 `--gpu-mclockN` 交错出现会**静默失效**：

```bash
# ❌ 错误：交错（不报错，但超频完全没生效）
--gpu-coffset0 499 --gpu-mclock0 810 --gpu-coffset1 499 --gpu-mclock1 810

# ✅ 正确：先所有 offset，再所有 mclock
--gpu-coffset0 499 --gpu-coffset1 499 --gpu-mclock0 810 --gpu-mclock1 810
```

这是本项目**最隐蔽的坑**，表现为"参数写了但频率没变"。

---

## 4.4 systemd 服务

```bash
sudo tee /etc/systemd/system/pearl-miner.service > /dev/null <<'EOF'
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

sudo systemctl daemon-reload
sudo systemctl enable --now pearl-miner
systemctl status pearl-miner
```

### 三个关键配置

| 配置 | 为什么 |
|---|---|
| **`User=root`** | SRBMiner 通过 NVML 改频率需要 root；用普通用户会**静默失效** |
| **`CPUQuota=65%`** | 双核 CPU 被矿工吃满会导致 SSH 连不上（banner exchange timeout） |
| **`Restart=always`** | 崩溃自动重启，不用人工干预 |

---

## 4.5 看日志

```bash
# 实时跟随
journalctl -u pearl-miner -f

# 最近 50 行（去掉颜色码）
journalctl -u pearl-miner -n 50 --no-pager -o cat | sed 's/\x1b\[[0-9;]*m//g'
```

正常的输出长这样：

```
[2026-01-01 12:00:00]  ID Name              Hashrate   Power   Eff   Fan Temp
[2026-01-01 12:00:00]   0  RTX 5060 Ti       113.2 TH/s   134W  0.85  80%  65C
[2026-01-01 12:00:00]   1  RTX 5060 Ti       113.1 TH/s   131W  0.86  80%  63C
[2026-01-01 12:00:00]   2  RTX 5060 Ti       113.3 TH/s   132W  0.86  80%  64C
[2026-01-01 12:00:00]   3  RTX 5060 Ti       113.0 TH/s   133W  0.85  80%  66C
[2026-01-01 12:00:00]   4  RTX 5060 Ti       113.2 TH/s   132W  0.86  80%  63C
[2026-01-01 12:00:00]   5  RTX 5060 Ti       113.1 TH/s   134W  0.84  80%  65C
[2026-01-01 12:00:00]   6  RTX 5060 Ti       113.2 TH/s   131W  0.86  80%  64C
[2026-01-01 12:00:00]   7  RTX 5060 Ti       113.1 TH/s   133W  0.85  80%  66C
[2026-01-01 12:00:00]     Hashrate          905.1 TH/s 1060W         980  5  0
                                                    ↑总数   ↑接受 ↑拒绝 ↑硬件错误
```

> 总数应该是各卡之和（113.2 × 8 ≈ 905.6），差一点是采样时刻不同造成的正常误差。

**关注三个数**：

| 指标 | 正常值 | 异常说明 |
|---|---|---|
| Hashrate | 稳定（波动 <2%） | 掉一半 = 超频失效；变 0 = 连不上矿池 |
| 拒绝数 R | <2% | >5% = 网络差或超频不稳 |
| 硬件错误 HW | **必须为 0** | >0 = 超频过头，降频 |

---

## 4.6 提交统计的含义

末尾三个数字是 `A / R / HW`：

```
1413 / 6 / 0
↑      ↑   ↑
接受   拒绝 硬件错误
```

- **接受率 = 1413/(1413+6) = 99.58%**
- 拒绝通常是 `stale job`（份额到矿池时已经过时），网络延迟导致，正常
- **HW（硬件错误）不为 0 必须立刻降频**，说明计算出了错

---

## 4.7 多卡识别顺序

SRBMiner 默认按 nvidia-smi 的序号（0,1,2...）。序号可能随插槽变化。

用 `CUDA_DEVICE_ORDER=PCI_BUS_ID` 可以让顺序按 PCI 槽位固定（已在服务里设置）。

查看当前对应关系：

```bash
nvidia-smi --query-gpu=index,pci.bus_id,name --format=csv
```

如果卡名在系统里错位（比如你以为 0 号是 A 卡，实际是 B 卡），按槽位做映射，见 [06 章](06-fans.md) 的按卡配置方法。

---

## 4.8 验证清单

```bash
# 1. 服务在跑
systemctl is-active pearl-miner          # active

# 2. 频率上去了（超频生效）
nvidia-smi --query-gpu=index,clocks.sm --format=csv
# 应比默认高 400-500 MHz

# 3. 有算力
journalctl -u pearl-miner -n 30 -o cat | grep Hashrate | tail -1

# 4. 硬件错误为 0
# 5. 温度 < 75°C
```

下一步 → [05 超频](05-overclock.md)
