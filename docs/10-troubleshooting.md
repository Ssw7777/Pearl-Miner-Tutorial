# 10 · 故障排查

> 这里记录的都是**真实发生过**的故障，按"现象 → 原因 → 解决"排列。
>
> 遇到问题先在这里搜关键词。

---

## 10.1 显卡相关

### ❌ `nvidia-smi` 报 `No devices were found`

**原因**：驱动不匹配，最常见于 RTX 50 系（Blackwell）用了闭源驱动。

**解决**：

```bash
# 卸载现有驱动
sudo apt purge -y '^nvidia-.*'
sudo apt autoremove -y

# 装 open 版本（50 系必须）
sudo apt install -y nvidia-driver-580-open
sudo reboot
```

如果报 `requires use of the NVIDIA open kernel modules`，就是这个问题。

---

### ❌ `Failed to initialize NVML: Driver/library version mismatch`

**原因**：内核模块和用户态库版本不一致。**典型场景：系统自动升级了 NVIDIA 驱动包，但没有重启。**

**解决**：

```bash
# 1. 确认版本差
cat /proc/driver/nvidia/version        # 内核模块版本
nvidia-smi | head -3                   # 库版本

# 2. 重启（加载新模块）
sudo reboot

# 3. 重启后锁死驱动，防止再发生
sudo apt-mark hold nvidia-driver-580-open libnvidia-compute-580 \
                   nvidia-kernel-common-580 nvidia-utils-580
```

**预防**：见 [02 章 2.5](02-system-driver.md) 的自动升级黑名单。

---

### ❌ 8 卡只认到 6-7 张

**原因**：BIOS 没开 Above 4G Decoding，或 PCIe 速度太高。

**解决**：

```
BIOS → Above 4G Decoding → Enabled
BIOS → PCIe Speed → Gen1 / Gen2
```

还不行就逐张拔掉测试，找出不认的那张（转接板或供电问题）。

---

### ❌ 某张卡间歇性消失（nvidia-smi 里时有时无）

**原因**：转接板供电不足 / USB 线接触不良 / PCIe 速度太高。

**解决**：

1. 换一根 USB 线
2. 换一个转接板
3. PCIe 降到 Gen1
4. 检查 6pin 供电是否插紧

---

## 10.2 矿工相关

### ❌ 超频参数写了，但 `nvidia-smi` 里频率没变

**两个原因，按顺序检查**：

**① 参数顺序错了**

```bash
# ❌ 交错（静默失效）
--gpu-coffset0 499 --gpu-mclock0 810 --gpu-coffset1 499 --gpu-mclock1 810

# ✅ 分组
--gpu-coffset0 499 --gpu-coffset1 499 --gpu-mclock0 810 --gpu-mclock1 810
```

**② 不是 root 运行**

```bash
systemctl show pearl-miner -p User --value
# 必须是 root
```

NVML 设置频率需要 root，普通用户运行**不报错但不生效**。

---

### ❌ 矿工频繁重启（Restart 计数器一直涨）

```bash
journalctl -u pearl-miner -n 50 --no-pager -o cat | sed 's/\x1b\[[0-9;]*m//g'
```

| 日志 | 原因 | 解决 |
|---|---|---|
| `no GPU detected` | 驱动没加载/显卡没认到 | 先修驱动 |
| `Failed to initialize NVML` | 驱动版本不匹配 | 重启 |
| `Pool unexpectedly closed` | 网络/隧道断 | 检查隧道 |
| 启动后立刻退出，无报错 | 参数写错 | `--check-config` 验证 |

---

### ❌ 日志里 `starting SRBMiner: 0 GPUs`

**原因**：`nvidia-smi -L | wc -l` 返回 0，说明驱动层就没看到卡。

**解决**：先解决驱动（见 10.1），再重启矿工。

---

### ❌ 算力只有正常的一半

**可能原因**：

| 原因 | 检查方法 |
|---|---|
| 超频没生效 | `nvidia-smi --query-gpu=clocks.sm --format=csv` |
| 温度过高降频 | 看 `clocks_throttle_reasons` |
| 只认到一半的卡 | `nvidia-smi -L \| wc -l` |
| 矿池连接不稳定 | 看拒绝率 |

```bash
# 查看降频原因
nvidia-smi --query-gpu=clocks_throttle_reasons.active --format=csv
# 0x0000000000000001 = 温度限制
# 0x0000000000000008 = 功耗限制
```

---

### ❌ 硬件错误（HW）不为 0

**原因**：超频过头，计算出错。

**解决**：立刻把核心偏移降 50-100 MHz，重启矿工，观察 HW 是否回到 0。

**HW 错误不会体现在算力上**，但提交的份额会被矿池拒绝。

---

## 10.3 网络与矿池

### ❌ 矿池连接超时（国内）

```bash
timeout 5 bash -c '</dev/tcp/global.pearlfortune.org/8888' || echo FAIL
```

**解决**：搭 SSH 隧道，见 [03 章](03-pool-tunnel.md)。

---

### ❌ 隧道反复重启

```bash
journalctl -u pearl-tunnel -n 30 --no-pager
```

| 错误 | 原因 | 解决 |
|---|---|---|
| `Permission denied (publickey)` | 密钥没装 | `ssh-copy-id` |
| `Connection timed out` | VPS 连不上 | 换时段/查 VPS |
| `bind: Address already in use` | 18888 被占 | 找占用进程 |
| 卡在密码提示 | 没加 `BatchMode=yes` | 加上 |

---

### ❌ SSH 连矿机报 `Connection closed by ...` 或超时

**原因**：CPU 被矿工吃满，sshd 拿不到时间片。

**解决**：

```bash
sudo systemctl edit pearl-miner
# 加入：
[Service]
CPUQuota=65%
```

---

### ❌ 断网后矿机不恢复

正常情况下矿工会自动重连。如果不恢复：

```bash
# 1. 确认网络回来了
ping -c 3 223.5.5.5

# 2. 确认隧道
systemctl status pearl-tunnel

# 3. 重启矿工
sudo systemctl restart pearl-miner
```

如果网络回来了但矿工一直 `Reconnecting`，检查隧道端口：

```bash
ss -tlnp | grep 18888
```

---

## 10.4 风扇与温度

### ❌ 设了风扇转速但没变化

**原因**：

1. 用普通用户跑了（`Insufficient Permissions`）
2. 定时器把配置改回去了
3. 驱动不支持（少数型号）

**检查**：

```bash
sudo python3 /usr/local/bin/pearl-fan.py --config /etc/pearl-fans.json
# 看输出有没有 "设置策略失败" / "Insufficient Permissions"
```

---

### ❌ 用了 `--gpu-fan` 之后显卡掉卡

```
nvidia-smi: GPU requires reset
```

**解决**：重启。然后**不要再在矿工里加风扇参数**，改用 [06 章](06-fans.md) 的独立脚本。

---

### ❌ 温度高但风扇不转

| 检查 | 命令 |
|---|---|
| 风扇是否被设成 0% | `nvidia-smi --query-gpu=fan.speed --format=csv` |
| 风扇是否坏了 | 手动设 100% 看转速 |
| 是不是自动曲线的低温停转 | 满载还停转 = 有问题 |

---

## 10.5 监控与告警

### ❌ 半夜被反复推送叫醒

**原因**：没有做告警去重。典型场景：一台机器打游戏暂停，算力变 0 → 掉线 → 恢复 → 再掉线。

**解决**（三个规则）：

1. **算力为 0 不告警**——只有"原本在挖"的机器断了才报
2. **同类 critical 5 分钟内只响一次**
3. **整网离线时合并成一条**，不要每台推一条

见 [08 章 8.4](08-monitoring.md)。

---

### ❌ 网页上数据不更新

| 检查 | 命令 |
|---|---|
| agent 在跑吗 | `systemctl status pearl-agent` |
| 能连上服务器吗 | `curl -I https://你的看板地址/api/rig` |
| 令牌对吗 | 看服务器返回 401 还是 200 |
| 服务器时间对吗 | `date` |

---

### ❌ 远程控制命令没反应

```bash
# 1. 看 agent 有没有收到
journalctl -u pearl-agent -n 20 | grep remote

# 2. 看 cmd.seq 是否卡住
cat /home/miner/pearl/agent/cmd.seq

# 3. 看服务器上的命令 seq
cat /data/cmd/rig1.json
```

如果 `cmd.seq` 比服务器的 seq 大（比如被手动设成 999），新命令会被当成"已执行"忽略。

**解决**：把 cmd.seq 改成比服务器 seq 小 1 的值。

---

## 10.6 系统级

### ❌ 开机后矿机没自动挖

```bash
# 1. 服务是否 enable
systemctl is-enabled pearl-miner pearl-tunnel pearl-agent pearl-pm

# 2. 开机时的错误
journalctl -b -u pearl-miner -n 30

# 3. 依赖顺序（pm 必须在 miner 之前）
systemctl list-dependencies pearl-miner
```

常见原因：`pearl-pm`（持久模式）没跑起来，导致超频失败。

---

### ❌ 系统卡顿、SSH 很慢

**原因**：CPU 太弱（双核）被矿工吃满。

**解决**：

```bash
# 限制矿工 CPU
sudo systemctl edit pearl-miner
[Service]
CPUQuota=65%

# 或者加 swap（内存小时）
sudo fallocate -l 2G /swapfile && sudo chmod 600 /swapfile
sudo mkswap /swapfile && sudo swapon /swapfile
```

---

### ❌ 磁盘满了

```bash
# 看谁占的
sudo du -xh --max-depth=1 / | sort -rh | head -10

# 常见大头
journalctl --disk-usage                 # 系统日志
sudo journalctl --vacuum-size=200M      # 压缩到 200MB
du -sh /var/log/*                        # 日志
du -sh /tmp/*                            # 临时文件
```

矿机只需要几 GB，如果占了 30GB+ 一定是日志或临时文件堆积。

---

## 10.7 硬件层

### ❌ 开机没显示、风扇狂转

| 检查 | 说明 |
|---|---|
| 显卡供电插满了吗 | 缺 8pin 会点不亮 |
| 内存插紧了吗 | 重新插拔 |
| 显示器接的是独显吗 | 别接到主板核显口 |
| 主板 BIOS 太老吗 | 老 BIOS 可能不认新卡 |

---

### ❌ 电源带不动（满载自动关机/重启）

```
总功耗 = 单卡功耗 × 卡数 + 80W
电源容量 ≥ 总功耗 × 1.3
```

8 卡（130W 级）满载约 1100W，一个 1000W 电源不够，要用两个或 1600W。

---

## 10.8 快速诊断脚本

```bash
#!/bin/bash
echo "=== 显卡 ==="
nvidia-smi -L 2>&1 | wc -l
nvidia-smi --query-gpu=index,temperature.gpu,fan.speed,power.draw,clocks.sm --format=csv,noheader 2>&1

echo "=== 服务 ==="
for s in pearl-tunnel pearl-miner pearl-agent pearl-pm pearl-fan.timer pearl-tempguard.timer; do
  printf "  %-24s %s\n" "$s" "$(systemctl is-active $s)"
done

echo "=== 矿工 ==="
journalctl -u pearl-miner -n 30 -o cat | sed 's/\x1b\[[0-9;]*m//g' | grep Hashrate | tail -1

echo "=== 隧道 ==="
ss -tlnp 2>/dev/null | grep 18888 || echo "  18888 未监听"

echo "=== 系统 ==="
uptime
free -h | head -2 | tail -1
df -h / | tail -1
```

保存成 `~/diag.sh`，出问题先跑它。
