# 11 · 命令速查

> 一页纸，日常运维用。建议存成书签或打印出来。

---

## 状态检查

```bash
# 显卡
nvidia-smi
nvidia-smi -L | wc -l                                        # 卡数
nvidia-smi --query-gpu=index,temp.gpu,fan.speed,power.draw,clocks.sm --format=csv

# 服务
systemctl is-active pearl-tunnel pearl-miner pearl-agent pearl-pm pearl-fan.timer pearl-tempguard.timer

# 矿工算力
journalctl -u pearl-miner -n 30 -o cat | sed 's/\x1b\[[0-9;]*m//g' | grep Hashrate | tail -1

# 隧道
ss -tlnp | grep 18888

# 系统
uptime
free -h
df -h /
```

---

## 服务管理

```bash
sudo systemctl restart pearl-miner        # 重启矿工
sudo systemctl stop pearl-miner           # 停
sudo systemctl start pearl-miner          # 起
sudo systemctl status pearl-miner         # 详细状态

sudo systemctl restart pearl-tunnel       # 重启隧道
sudo systemctl restart pearl-agent        # 重启上报

systemctl list-timers | grep pearl        # 定时器
```

---

## 日志

```bash
# 实时
journalctl -u pearl-miner -f

# 最近 N 行，去颜色
journalctl -u pearl-miner -n 50 --no-pager -o cat | sed 's/\x1b\[[0-9;]*m//g'

# 某个时间段
journalctl -u pearl-miner --since '2 hours ago' --no-pager -o cat | sed 's/\x1b\[[0-9;]*m//g'

# 温度保护历史
journalctl -t pearl-tempguard --since '-7 days'

# 系统启动时的错误
journalctl -b -p err --no-pager
```

---

## 超频

```bash
# 编辑参数
sudo nano /usr/local/bin/pearl-miner-run.sh
# 改 CORE= 和 MEMC=

# 应用
sudo systemctl restart pearl-miner

# 确认生效
nvidia-smi --query-gpu=index,clocks.sm,clocks.mem --format=csv

# 查看降频原因
nvidia-smi --query-gpu=clocks_throttle_reasons.active --format=csv
```

---

## 风扇

```bash
# 按配置应用
sudo python3 /usr/local/bin/pearl-fan.py --config /etc/pearl-fans.json

# 全部 75%
sudo python3 /usr/local/bin/pearl-fan.py 75

# 单卡 90%（按 PCI 槽位）
sudo python3 /usr/local/bin/pearl-fan.py 90 --bus 00000000:02:00.0

# 恢复自动
sudo python3 /usr/local/bin/pearl-fan.py auto

# 改配置文件
sudo nano /etc/pearl-fans.json
sudo systemctl start pearl-fan.service

# 看结果（等 20 秒再看）
nvidia-smi --query-gpu=index,fan.speed,temperature.gpu --format=csv
```

---

## 温度保护

```bash
# 手动跑一次
sudo /usr/local/bin/pearl-tempguard.sh

# 状态
ls -la /run/pearl-temp.pause              # 存在 = 因温度停机

# 临时禁用
sudo systemctl stop pearl-tempguard.timer

# 重新启用
sudo systemctl start pearl-tempguard.timer
```

---

## 隧道

```bash
# 测试隧道通不通
timeout 5 bash -c '</dev/tcp/127.0.0.1/18888' && echo OK || echo FAIL

# 测试直连矿池（判断是否必须隧道）
timeout 5 bash -c '</dev/tcp/global.pearlfortune.org/8888' && echo OK || echo FAIL

# 重启隧道
sudo systemctl restart pearl-tunnel
journalctl -u pearl-tunnel -n 20 --no-pager
```

---

## 驱动

```bash
# 版本
nvidia-smi | head -3
cat /proc/driver/nvidia/version

# 已锁定的包
apt-mark showhold | grep nvidia

# 解锁（准备升级时）
sudo apt-mark unhold nvidia-driver-580-open libnvidia-compute-580

# 升级后必须重启
sudo reboot
```

---

## 磁盘清理

```bash
# 看占用
sudo du -xh --max-depth=1 / | sort -rh | head -10

# 日志
sudo journalctl --vacuum-size=200M
sudo apt clean

# 临时文件
sudo rm -rf /tmp/*

# 看剩余
df -h /
```

---

## 系统信息

```bash
# 网卡与 IP
ip a
ip route

# 主板/CPU
lscpu | head -20
sudo dmidecode -t baseboard | head -10

# 磁盘
lsblk
df -h

# PCI 设备（看卡插在哪个槽）
lspci | grep -i nvidia
```

---

## 上报与看板

```bash
# 手动测上报
curl -X POST https://你的看板/api/rig \
  -H "Content-Type: application/json" \
  -H "X-Rig-Token: 你的令牌" \
  -d '{"worker":"rig1","total_th":0,"state":"test"}'

# 查某台最新数据
curl https://你的看板/api/rig?w=rig1

# 看 agent 日志
journalctl -u pearl-agent -n 30 -o cat
```

---

## 远程控制（命令行方式）

```bash
# 暂停
curl -X POST https://你的看板/api/cmd \
  -H "Content-Type: application/json" \
  -H "X-Ctl-Key: 控制密码" \
  -d '{"worker":"rig1","action":"stop"}'

# 恢复
curl -X POST https://你的看板/api/cmd \
  -H "Content-Type: application/json" \
  -H "X-Ctl-Key: 控制密码" \
  -d '{"worker":"rig1","action":"start"}'

# 改风扇（全部 75%）
curl -X POST https://你的看板/api/cmd \
  -H "Content-Type: application/json" \
  -H "X-Ctl-Key: 控制密码" \
  -d '{"worker":"rig1","action":"fan","pct":75,"bus":""}'
```

---

## 一键诊断

```bash
cat > ~/diag.sh <<'EOF'
#!/bin/bash
echo "=== 卡数 ==="; nvidia-smi -L 2>&1 | wc -l
echo "=== 显卡 ==="; nvidia-smi --query-gpu=index,temperature.gpu,fan.speed,power.draw,clocks.sm --format=csv,noheader 2>&1
echo "=== 服务 ==="
for s in pearl-tunnel pearl-miner pearl-agent pearl-pm pearl-fan.timer pearl-tempguard.timer; do
  printf "  %-24s %s\n" "$s" "$(systemctl is-active $s)"
done
echo "=== 算力 ==="
journalctl -u pearl-miner -n 30 -o cat | sed 's/\x1b\[[0-9;]*m//g' | grep Hashrate | tail -1
echo "=== 隧道 ==="; ss -tlnp 2>/dev/null | grep 18888 || echo "  未监听"
echo "=== 系统 ==="; uptime; free -h | head -2 | tail -1; df -h / | tail -1
EOF
chmod +x ~/diag.sh
```

以后出问题先跑 `~/diag.sh`。
