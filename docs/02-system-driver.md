# 02 · 系统与驱动

> 目标：装好 Ubuntu、装对 NVIDIA 驱动、打开持久模式，并且**锁死驱动防止自动升级**。

---

## 2.1 装 Ubuntu Server

推荐 **Ubuntu Server 24.04 LTS**（无桌面，省内存；矿机不需要图形界面）。

### 做启动盘

1. 下载 ISO：<https://ubuntu.com/download/server>
2. 用 [Rufus](https://rufus.ie/)（Windows）或 `dd`（Linux）写入 U 盘（≥8GB）
3. 开机按 F12/F8 选 U 盘启动

### 安装时注意

| 步骤 | 选择 |
|---|---|
| 语言 | English（避免中文路径问题） |
| 网络 | 先连有线网（DHCP 即可，装完再改静态） |
| 磁盘 | 整盘安装，开启 LVM 可选 |
| OpenSSH | **勾选安装**（否则装完连不上） |
| 常用软件 | 不需要勾 Docker/snap 之类的 |

装完重启，用另一台电脑 `ssh <用户名>@<矿机IP>` 连上。

---

## 2.2 系统基础设置

```bash
# 更新系统
sudo apt update && sudo apt upgrade -y

# 时区（看日志方便）
sudo timedatectl set-timezone Asia/Shanghai

# 基础工具
sudo apt install -y build-essential htop tmux curl git lm-sensors
```

### 固定 IP（强烈建议）

矿机会被反复重启，IP 变了很麻烦。用 netplan 设静态 IP：

```bash
sudo nano /etc/netplan/99-static.yaml
```

```yaml
network:
  version: 2
  ethernets:
    enp1s0:                     # ← 改成你的网卡名（ip a 查看）
      dhcp4: false
      addresses:
        - 192.168.1.100/24
      routes:
        - to: default
          via: 192.168.1.1
      nameservers:
        addresses: [223.5.5.5, 119.29.29.29]
```

```bash
sudo netplan apply
ip a          # 确认地址生效
```

---

## 2.3 安装 NVIDIA 驱动

### 先确认显卡被识别

```bash
lspci | grep -i nvidia
```

应该看到每张卡一行，例如 `01:00.0 VGA compatible controller: NVIDIA Corporation ...`。

### 按显卡世代选驱动

| 显卡 | 驱动包 | 说明 |
|---|---|---|
| **RTX 50 系（Blackwell）** | `nvidia-driver-580-open` | **必须用 open 内核模块**，闭源版会报 `requires use of the NVIDIA open kernel modules` |
| RTX 40 系 | `nvidia-driver-550` 或 `580-open` | 都可以 |
| RTX 30 / 20 系 | `nvidia-driver-535` | 稳定优先 |
| GTX 10 / 16 系 | `nvidia-driver-470` | 新驱动已不支持 |

### 安装（以 50 系为例）

```bash
sudo apt install -y nvidia-driver-580-open
sudo reboot
```

### 验证

```bash
nvidia-smi
```

正常输出：

```
+-----------------------------------------------------------------------------+
| NVIDIA-SMI 580.196.07    Driver Version: 580.196.07    CUDA Version: 13.0   |
|-------------------------------+----------------------+----------------------+
|   0  NVIDIA GeForce RTX 5060 Ti   WDDM |   30C    P0    35W / 180W |       |
+-------------------------------+----------------------+----------------------+
```

```bash
nvidia-smi -L
# GPU 0: NVIDIA GeForce RTX 5060 Ti (UUID: GPU-...)
# GPU 1: ...
```

> 看不到显卡？见 [10 章](10-troubleshooting.md) 的 "No devices were found" 条目。

---

## 2.4 打开持久模式（超频前提）

```bash
sudo nvidia-smi -pm 1
```

**为什么必须**：不打开持久模式，显卡在空闲时会卸载驱动上下文，超频偏移会丢失，重启后需要重新设置。

### 做成开机自启

```bash
sudo tee /etc/systemd/system/pearl-pm.service > /dev/null <<'EOF'
[Unit]
Description=Enable NVIDIA persistence mode (required for OC)
After=network-online.target
Before=pearl-miner.service

[Service]
Type=oneshot
RemainAfterExit=yes
# 开机时驱动可能还没加载完，等设备节点出现
ExecStartPre=/bin/sh -c "for i in $(seq 1 90); do [ -e /dev/nvidia0 ] && exit 0; sleep 1; done; exit 1"
ExecStart=/usr/bin/nvidia-smi -pm 1

[Install]
WantedBy=multi-user.target
EOF

sudo systemctl daemon-reload
sudo systemctl enable --now pearl-pm
```

---

## 2.5 ⚠️ 锁死驱动（这条能救命）

**我们真实踩过的坑**：系统半夜自动升级了 NVIDIA 驱动包（580.178 → 580.196），但内核里跑的还是旧模块，第二天早上：

```
Failed to initialize NVML: Driver/library version mismatch
NVML library version: 580.196
```

显卡全部"消失"，矿工崩溃重启 50 次。

### 解决：锁定驱动包

```bash
# 锁定（按你实际安装的包名调整）
sudo apt-mark hold nvidia-driver-580-open libnvidia-compute-580 \
                   nvidia-kernel-common-580 nvidia-utils-580

# 确认
apt-mark showhold | grep nvidia
```

### 同时禁止自动升级碰 NVIDIA

```bash
sudo tee -a /etc/apt/apt.conf.d/50unattended-upgrades > /dev/null <<'EOF'
Unattended-Upgrade::Package-Blacklist {
    "nvidia-";
    "libnvidia-";
};
EOF
```

### 以后想升级驱动怎么办

```bash
# 1. 解冻
sudo apt-mark unhold nvidia-driver-580-open libnvidia-compute-580 \
                     nvidia-kernel-common-580 nvidia-utils-580
# 2. 升级
sudo apt update && sudo apt install --only-upgrade nvidia-driver-580-open
# 3. 立刻重启（必须！否则又会出现版本不匹配）
sudo reboot
# 4. 重新锁定
sudo apt-mark hold nvidia-driver-580-open libnvidia-compute-580 \
                   nvidia-kernel-common-580 nvidia-utils-580
```

**规则：升级驱动和重启必须同时做，中间不能让矿工跑。**

---

## 2.6 其他建议

### 关闭自动重启（可选）

```bash
sudo sed -i 's/#Unattended-Upgrade::Automatic-Reboot "false";/Unattended-Upgrade::Automatic-Reboot "false";/' \
    /etc/apt/apt.conf.d/50unattended-upgrades
```

### 开启 SSH 保活（长时间挂着不掉）

```bash
# 服务器端
sudo sed -i 's/#ClientAliveInterval 0/ClientAliveInterval 60/' /etc/ssh/sshd_config
sudo sed -i 's/#ClientAliveCountMax 3/ClientAliveCountMax 5/' /etc/ssh/sshd_config
sudo systemctl restart ssh
```

### 检查项

```bash
nvidia-smi                        # 显卡正常
systemctl status pearl-pm         # 持久模式 active
apt-mark showhold | grep nvidia   # 驱动已锁定
free -h                           # 内存够用（4GB 跑 8 卡偏紧）
df -h /                           # 磁盘余量
```

下一步 → [03 矿池与隧道](03-pool-tunnel.md)
