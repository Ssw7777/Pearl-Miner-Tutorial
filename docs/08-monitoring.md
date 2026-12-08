# 08 · 监控看板

> 目标：不用天天 SSH，打开网页就知道每张卡在干什么；出问题手机能收到推送。

---

## 8.1 架构

```
矿机 agent（每 5 秒）
      │  POST JSON + Token
      ▼
看板服务（VPS 或另一台常开机器）
      ├─ 存最新数据 data/rigs/<worker>.json
      ├─ 每 30 秒：存历史点 + 检查告警 → 推送
      └─ 提供网页 / API
      ▲
      │  浏览器每 3 秒拉
   你的手机 / 电脑
```

**关键点：监控跑在看板服务器上，不是矿机上。** 矿机断电、断网，看板依然能发现"它没上报了"。

---

## 8.2 上报端（agent）

### 采集什么

| 字段 | 来源 | 说明 |
|---|---|---|
| `total_th` | 矿工日志 / nvidia-smi | 总算力 |
| `gpus[].th` | 矿工日志 | 每卡算力 |
| `gpus[].temp/fan/power/sm` | nvidia-smi | 温度/风扇/功耗/核心频率 |
| `state` | systemd + 标记文件 | mining / paused(manual/thermal/crashed) |
| `acc_pct/rej_pct` | 矿工日志 | 接受/拒绝率 |
| `cpu_temp/mem/disk` | /sys, /proc, statvfs | 系统健康 |

### 最小实现（Python，无第三方依赖）

```python
#!/usr/bin/env python3
import json, os, re, ssl, subprocess, time, urllib.request

URL = "https://your-dashboard.example.com/api/rig"
TOKEN = "YOUR_REPORT_TOKEN"
WORKER = "rig1"
INTERVAL = 5
MINER_UNIT = "pearl-miner"
FLAG = "/run/pearl-temp.pause"

OPENER = urllib.request.build_opener(
    urllib.request.ProxyHandler({}),                 # 忽略系统代理
    urllib.request.HTTPSHandler(context=ssl.create_default_context()),
)


def run(cmd, timeout=10):
    try:
        return subprocess.run(cmd, capture_output=True, text=True, timeout=timeout).stdout or ""
    except Exception:
        return ""


def gpu_stats():
    out = run(["nvidia-smi", "--query-gpu=name,temperature.gpu,fan.speed,power.draw,"
                                "clocks.sm,clocks.mem,power.limit,pci.bus_id",
               "--format=csv,noheader,nounits"])
    gpus = []
    for line in out.strip().split("\n"):
        p = [x.strip() for x in line.split(",")]
        if len(p) < 8:
            continue
        f = lambda v: float(v) if v not in ("", "[N/A]", "[Not Supported]") else None
        gpus.append({"name": p[0], "temp": f(p[1]), "fan": f(p[2]), "power": f(p[3]),
                     "sm": f(p[4]), "mem_clk": f(p[5]), "plimit": f(p[6]), "bus": p[7]})
    return gpus


def miner_stats():
    """从 journalctl 里解析 SRBMiner 的输出"""
    text = run(["journalctl", "-u", MINER_UNIT, "-n", "120", "--no-pager", "-o", "cat"])
    text = re.sub(r"\x1b\[[0-9;]*m", "", text)
    total, acc, rej = None, None, None
    per = {}
    for line in text.split("\n"):
        m = re.search(r"Hashrate\s+([\d.]+)\s+TH/s.*?(\d+)\s+(\d+)\s+(\d+)", line)
        if m:
            total = float(m.group(1)); acc = int(m.group(2)); rej = int(m.group(3))
        m = re.search(r"^\|\s*(\d+)\s*\|.*?([\d.]+)\s+TH/s", line)
        if m:
            per[int(m.group(1))] = float(m.group(2))
    return total, per, acc, rej


def state_of(active, hashrate):
    if active and hashrate:
        return "mining"
    if not active:
        if os.path.exists(FLAG):
            return "paused (thermal)"
        res = run(["systemctl", "show", MINER_UNIT, "-p", "Result", "--value"]).strip()
        if res and res not in ("success", ""):
            return "paused (crashed:%s)" % res
        return "paused (manual)"
    return "starting"


def collect():
    gpus = gpu_stats()
    active = run(["systemctl", "is-active", MINER_UNIT]).strip() == "active"
    total, per, acc, rej = miner_stats()
    gpus_sorted = sorted(gpus, key=lambda g: g.get("bus") or "")
    for i, g in enumerate(gpus_sorted):
        g["th"] = per.get(i)
    th = total if total is not None else sum(g["th"] or 0 for g in gpus_sorted)
    tot = (acc or 0) + (rej or 0)
    return {
        "ts": int(time.time()), "worker": WORKER, "online": active,
        "state": state_of(active, th), "total_th": round(th or 0, 2),
        "power_w": round(sum(g["power"] or 0 for g in gpus_sorted), 0),
        "max_temp": max((g["temp"] or 0) for g in gpus_sorted) if gpus_sorted else 0,
        "acc_pct": round((acc or 0) / tot * 100, 2) if tot else 0,
        "rej_pct": round((rej or 0) / tot * 100, 2) if tot else 0,
        "gpus": gpus_sorted,
    }


def main():
    while True:
        try:
            data = json.dumps(collect()).encode()
            req = urllib.request.Request(URL, data=data, method="POST")
            req.add_header("Content-Type", "application/json")
            req.add_header("X-Rig-Token", TOKEN)
            OPENER.open(req, timeout=15).read()
        except Exception as e:
            print("push fail:", e, flush=True)
        time.sleep(INTERVAL)


if __name__ == "__main__":
    main()
```

### systemd 服务

```bash
sudo tee /etc/systemd/system/pearl-agent.service > /dev/null <<'EOF'
[Unit]
Description=Pearl dashboard agent
After=network-online.target
Wants=network-online.target

[Service]
User=miner
WorkingDirectory=/home/miner/pearl/agent
ExecStart=/usr/bin/python3 /home/miner/pearl/agent/agent.py
Restart=always
RestartSec=10
Nice=5

[Install]
WantedBy=multi-user.target
EOF
```

---

## 8.3 看板服务

最简单：一个 Python 标准库 HTTP 服务 + 静态页面。

```
pearl-dashboard/
├── serve.py          后端
├── share.html        前端（单文件）
├── data/
│   ├── workers.json  机器清单
│   ├── rigs/         最新数据
│   ├── hist/         历史（jsonl）
│   └── cmd/          远程命令队列
└── secrets/
    ├── token         上报令牌
    ├── ctl.key       控制密码
    └── bark.key      推送 key
```

### API 设计

| 接口 | 方法 | 用途 |
|---|---|---|
| `/api/rig` | POST | agent 上报（校验 `X-Rig-Token`） |
| `/api/rig?w=` | GET | 查某台最新数据 |
| `/api/workers` | GET | 机器列表 |
| `/api/history?w=&h=` | GET | 历史点（给曲线） |
| `/api/earnings` | GET | 收益 |
| `/api/cmd` | GET/POST | 远程命令 |

### 前端要点

- 每 3 秒拉一次 `/api/rig`
- 每张卡一行（不要合并成"整机"）
- 曲线用 canvas 画，hover 显示各卡数值
- 顶部显示：总算是力 / 在线机器数 / 今日产出

---

## 8.4 告警设计

### 分级

| 级别 | 参数 | 用途 |
|---|---|---|
| **critical** | `level=critical&sound=alarm&call=1&volume=10` | 半夜叫醒（掉线、高温、掉卡） |
| **普通** | 默认 | 日常（汇总、恢复通知） |
| **静默** | `level=passive` | 夜间汇总，只进通知中心 |

### 哪些该告警

| 事件 | 级别 | 条件 |
|---|---|---|
| 掉线 | critical | 原本在挖（算力>0）的机器停了上报 |
| 高温 | critical | ≥75°C |
| 掉卡 | critical | 显卡数量变少 |
| 矿工崩溃 | critical | systemd Result 非 success |
| **无算力** | critical | 矿工在跑但连续 5 分钟算力为 0（隧道/矿池断） |
| 拒绝率高 | 普通 | ≥5% |
| 每日收益 | 静默 | 每天 9 点 |
| 状态汇总 | 静默 | 每 20 分钟 |

### 哪些**不该**告警

```
❌ 算力为 0 的机器"掉线"（可能只是暂停/打游戏）
❌ 手动暂停、游戏暂停的状态切换
❌ 从暂停恢复到挖矿
```

> 这一条很重要：不加限制的话，一台打游戏的机器会反复"掉线→恢复"，半夜把人数十次叫醒。

### 防刷屏

```python
# 同类 critical 5 分钟内只响一次
if now - last_critical < 300:
    critical = False

# 整网离线时，不要每台推一条，合并成一条
if all_workers_offline:
    skip_individual_offline_alerts()
```

---

## 8.5 Bark 推送（iOS）

```bash
# 最简单的推送
curl -X POST "https://api.day.app/YOUR_KEY/标题/内容"

# 带参数
curl -X POST "https://api.day.app/YOUR_KEY/标题/内容?group=pearl&level=critical&sound=alarm&call=1&volume=10"
```

| 参数 | 说明 |
|---|---|
| `level` | `critical` 穿透静音；`passive` 静默 |
| `sound` | `alarm` 是最长的铃声 |
| `call` | `1` = 持续响铃直到处理 |
| `volume` | 0-10，critical 时有效 |
| `group` | 通知分组 |

⚠️ iOS 必须开启「重要警告」：设置 → 通知 → Bark → 重要警告，否则 critical 会降级成普通通知。

---

## 8.6 其他推送渠道

| 渠道 | 优点 | 缺点 |
|---|---|---|
| **Bark** | iOS 免费、支持 critical | 仅 iOS |
| Telegram Bot | 跨平台、免费 | 需要科学上网 |
| 企业微信/钉钉机器人 | 国内稳定 | 配置麻烦 |
| 邮件 | 简单 | 不能叫醒人 |

---

## 8.7 部署建议

| 项目 | 建议 |
|---|---|
| 位置 | 一台**常开**的机器（VPS 或家里的小主机） |
| 内存 | 128MB 够用（Python 标准库服务） |
| 磁盘 | 历史数据每台机器每天约 3MB（30 秒采样） |
| 备份 | 定期把 `data/` 拉回本地 |
| 安全 | 加登录（cookie 或 basic auth），不要裸奔在公网 |

---

## 8.8 最小可用版本

如果不想搞这么复杂，最小方案：

```bash
# 每小时检查一次，异常就推手机
*/30 * * * * /home/miner/check.sh
```

```bash
#!/bin/bash
TH=$(journalctl -u pearl-miner -n 20 -o cat | grep -oP 'Hashrate\s+\K[\d.]+' | tail -1)
TEMP=$(nvidia-smi --query-gpu=temperature.gpu --format=csv,noheader | sort -n | tail -1)
if [ -z "$TH" ] || (( $(echo "$TH < 300" | bc) )); then
  curl -s -X POST "https://api.day.app/KEY/算力异常/当前${TH}T"
fi
if [ "$TEMP" -ge 78 ]; then
  curl -s -X POST "https://api.day.app/KEY/温度异常/${TEMP}C"
fi
```

够用，但没有历史曲线和每卡数据。
