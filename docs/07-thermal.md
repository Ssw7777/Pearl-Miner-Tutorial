# 07 · 温度保护

> 目标：温度异常时自动停矿，温度回落后自动恢复，人不在也不用担心烧卡。

---

## 7.1 为什么需要

GPU 满载 7×24 运行，可能遇到：

- 夏天室温升高
- 风扇积灰、转速下降
- 风扇故障（不转了）
- 机箱通风被堵

如果没有人盯着，显卡可能长时间在 85-90°C 运行——短期不会坏，但会加速老化，极端情况会触发保护性关机。

**自动温度保护**：到阈值自动停矿工，温度降下来自动恢复。

---

## 7.2 阈值怎么定

| 阈值 | 建议值 | 说明 |
|---|---|---|
| 高温停机 | **80°C** | 到达就停 |
| 恢复温度 | **70°C** | 全部低于这个才恢复 |
| 预警（推送） | 75°C | 只是通知，不停机 |

为什么留 10°C 的间隔：防止在阈值附近反复启停（抖动）。

---

## 7.3 保护脚本

```bash
sudo tee /usr/local/bin/pearl-tempguard.sh > /dev/null <<'EOF'
#!/bin/bash
# Pearl 温度保护：>=80°C 停矿工，全部 <70°C 恢复
HOT=80
COOL=70
FLAG=/run/pearl-temp.pause

max=$(nvidia-smi --query-gpu=temperature.gpu --format=csv,noheader,nounits 2>/dev/null | sort -n | tail -1)
[ -z "$max" ] && exit 0

if [ "$max" -ge "$HOT" ] && [ ! -f "$FLAG" ]; then
  touch "$FLAG"
  systemctl stop pearl-miner
  logger -t pearl-tempguard "温度 ${max}C >= ${HOT}C，已停止挖矿"
elif [ -f "$FLAG" ] && [ "$max" -lt "$COOL" ]; then
  rm -f "$FLAG"
  systemctl start pearl-miner
  logger -t pearl-tempguard "温度降至 ${max}C，已恢复挖矿"
fi
EOF

sudo chmod +x /usr/local/bin/pearl-tempguard.sh
```

### 关键设计

| 设计 | 原因 |
|---|---|
| 用 `/run/pearl-temp.pause` 标记文件 | 记录"当前是温度保护停的"，避免和手动暂停混淆 |
| `sort -n \| tail -1` | 取**最高**温度，任何一张卡过热都停 |
| 空温度直接退出 | 驱动没加载时不误判 |
| `logger` 写系统日志 | 事后能查什么时候触发过 |

---

## 7.4 定时执行

```bash
sudo tee /etc/systemd/system/pearl-tempguard.service > /dev/null <<'EOF'
[Unit]
Description=Pearl GPU temperature guard
After=pearl-miner.service

[Service]
Type=oneshot
ExecStart=/usr/local/bin/pearl-tempguard.sh
EOF

sudo tee /etc/systemd/system/pearl-tempguard.timer > /dev/null <<'EOF'
[Unit]
Description=Run Pearl temp guard every 30s

[Timer]
OnBootSec=60
OnUnitActiveSec=30
AccuracySec=5s

[Install]
WantedBy=timers.target
EOF

sudo systemctl daemon-reload
sudo systemctl enable --now pearl-tempguard.timer
```

**30 秒检查一次**：温度上升到 80°C 最多 30 秒内处理，足够安全。

---

## 7.5 验证

### 手动测试

```bash
# 1. 看当前温度
nvidia-smi --query-gpu=index,temperature.gpu --format=csv

# 2. 手动跑一次保护脚本
sudo /usr/local/bin/pearl-tempguard.sh
echo "标记文件: $(ls /run/pearl-temp.pause 2>/dev/null || echo 无)"
# 温度正常时应该没有标记文件，矿工不动

# 3. 制造一个假的高温测试（把阈值临时改成 30）
sudo sed -i 's/^HOT=80/HOT=30/' /usr/local/bin/pearl-tempguard.sh
sudo /usr/local/bin/pearl-tempguard.sh
systemctl is-active pearl-miner       # 应该是 inactive
ls /run/pearl-temp.pause              # 应该有这个文件

# 4. 恢复
sudo sed -i 's/^HOT=30/HOT=80/' /usr/local/bin/pearl-tempguard.sh
sudo rm -f /run/pearl-temp.pause
sudo systemctl start pearl-miner
```

### 日志

```bash
journalctl -t pearl-tempguard -n 20 --no-pager
```

---

## 7.6 和监控系统配合

如果你有看板（见 [08 章](08-monitoring.md)），可以让上报端读取这个标记文件，把状态区分成：

| 状态 | 含义 | 是否告警 |
|---|---|---|
| `mining` | 正常挖矿 | 否 |
| `paused (thermal)` | 温度保护停机 | ✅ 要告警（说明散热出问题了） |
| `paused (manual)` | 人为暂停 | 否 |
| `paused (crashed:xxx)` | 矿工崩溃 | ✅ 要告警 |

上报端代码片段（Python）：

```python
def state_of(active, hashrate):
    if active and hashrate:
        return "mining"
    if not active:
        if os.path.exists("/run/pearl-temp.pause"):
            return "paused (thermal)"
        res = run(["systemctl", "show", "pearl-miner", "-p", "Result", "--value"]).strip()
        if res and res not in ("success", ""):
            return "paused (crashed:%s)" % res
        return "paused (manual)"
    return "starting"
```

---

## 7.7 其他保护措施

温度保护只是最后一道防线。真正要做的：

| 措施 | 做法 |
|---|---|
| **清灰** | 每 3-6 个月，用气吹从风扇口往里吹 |
| **室温控制** | 夏天开空调，或把矿机移到阴凉处 |
| **风扇监控** | 温度高但风扇 0% = 风扇故障，要告警 |
| **不要在密闭空间** | 柜子、小房间会积热 |
| **换硅脂** | 3-5 年一次（温度缓慢上升 5-10°C 是信号） |

---

## 常见问题

**Q：温度保护会不会在挖矿中途误停**

只在 ≥80°C 时停。正常运行的卡在 55-70°C，不会触发。

**Q：停了之后会自己恢复吗**

会。全部卡降到 <70°C 后自动 `systemctl start pearl-miner`。

**Q：怎么知道什么时候触发过**

```bash
journalctl -t pearl-tempguard --since '-7 days'
```

**Q：能不能设置不同卡不同阈值**

可以改造脚本，比如最热的那张卡单独 75°C 停。但一般没必要，统一阈值更简单。
