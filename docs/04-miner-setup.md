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

## 4.2 安装位置与权限

**不要让 root 运行的矿工住在普通用户可写的目录里**，否则等于给了提权通道。

```
/opt/pearl/srbminer/SRBMiner-MULTI    root:root 0755   矿工二进制
/etc/pearl-miner.conf                 root:root 0600   钱包 / worker / 矿池
/usr/local/bin/pearl-miner-run.sh     root:root 0755   启动器（从仓库安装）
```

安装二进制并校验：

```bash
sudo mkdir -p /opt/pearl/srbminer
# 从官方发布页下载，并核对发布方给出的 sha256
sha256sum SRBMiner-MULTI
sudo install -o root -g root -m 0755 SRBMiner-MULTI /opt/pearl/srbminer/SRBMiner-MULTI
/opt/pearl/srbminer/SRBMiner-MULTI --help | head -20
```

> 二进制来自第三方，务必核对发布页的哈希/签名；不要直接执行从聊天或网盘拿到的文件。

---

## 4.3 配置与启动器

### 配置文件

钱包、worker、矿池写进 `/etc/pearl-miner.conf`，不进仓库、不进命令行历史：

```bash
sudo install -m 600 -o root -g root /dev/null /etc/pearl-miner.conf
sudo tee /etc/pearl-miner.conf > /dev/null <<'EOF'
WALLET='prl1...'
WORKER='rig1'
POOL='127.0.0.1:18888'
CORE=400
MEMC=810
EOF
```

- `POOL`：走隧道写 `127.0.0.1:<本地端口>`，直连写 `矿池主机:端口`
- `CORE` / `MEMC`：超频参数，先留空或保守值，按 [05 章](05-overclock.md) 测

### 启动器

仓库里的 `scripts/pearl-miner-run.sh` 就是启动器，核心是**参数分组**：

```bash
source /etc/pearl-miner.conf
gpus=$(nvidia-smi --query-gpu=index --format=csv,noheader,nounits)

# 所有核心偏移先拼完
for i in $gpus; do opts+=("--gpu-coffset$i" "$CORE"); done
# 再拼所有显存频率
for i in $gpus; do opts+=("--gpu-mclock$i" "$MEMC"); done

exec /usr/bin/stdbuf -oL -eL "$bin" --algorithm pearlhash \
  --hashrate-report-interval 10 \
  --pool "$POOL" --wallet "$WALLET" --worker "$WORKER" --disable-cpu "${opts[@]}"
```

### 为什么参数必须分组

SRBMiner 解析参数时，`--gpu-coffsetN` 和 `--gpu-mclockN` 交错出现会**静默失效**：

```bash
# ❌ 错误：交错（不报错，但超频完全没生效）
--gpu-coffset0 499 --gpu-mclock0 810 --gpu-coffset1 499 --gpu-mclock1 810

# ✅ 正确：先所有 offset，再所有 mclock
--gpu-coffset0 499 --gpu-coffset1 499 --gpu-mclock0 810 --gpu-mclock1 810
```

这是本项目**最隐蔽的坑**，表现为"参数写了但频率没变"。

### 一键安装器做什么

`sudo bash scripts/install.sh` 会依次：

1. 检查 `nvidia-smi`、显卡数量、`/opt/pearl` 权限（目录必须 root 所有且不可被其他人写）
2. 交互询问：钱包地址（校验 `prl1` 前缀）、worker 名、矿池主机/端口或跳板信息（校验格式）
3. 写 `/etc/pearl-miner.conf`（0600），安装启动器与 systemd 单元
4. 启用并启动服务，然后**验证本轮是否真的在挖**：
   - 看到 `Hashrate ... TH/s` 且出现 `share accepted` → 打印成功，退出码 **0**
   - 17 秒内没看到 → 提示用 `journalctl -u pearl-miner -b -f` 查看，退出码 **2**

退出码 2 不代表失败，只是"证据还没出现"，矿机可能在等驱动或等隧道。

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
[2026-01-01 12:00:00]   0  8GB 级显卡       约 110 TH/s   134W  0.85  80%  65C
[2026-01-01 12:00:00]   1  8GB 级显卡       约 110 TH/s   131W  0.86  80%  63C
[2026-01-01 12:00:00]   2  8GB 级显卡       约 110 TH/s   132W  0.86  80%  64C
[2026-01-01 12:00:00]   3  8GB 级显卡       约 110 TH/s   133W  0.85  80%  66C
[2026-01-01 12:00:00]   4  8GB 级显卡       约 110 TH/s   132W  0.86  80%  63C
[2026-01-01 12:00:00]   5  8GB 级显卡       约 110 TH/s   134W  0.84  80%  65C
[2026-01-01 12:00:00]   6  8GB 级显卡       约 110 TH/s   131W  0.86  80%  64C
[2026-01-01 12:00:00]   7  8GB 级显卡       约 110 TH/s   133W  0.85  80%  66C
[2026-01-01 12:00:00]     Hashrate          约 880 TH/s 1060W         980  5  0
                                                    ↑总数   ↑接受 ↑拒绝 ↑硬件错误
```

> 总数应该是各卡之和（约 110 × 8 ≈ 约 880），差一点是采样时刻不同造成的正常误差。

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
