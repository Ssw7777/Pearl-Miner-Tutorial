# 06 · 风扇控制

> 目标：按卡固定风扇转速，稳定、可远程调整，而且**不会把显卡搞掉线**。

---

## 6.1 为什么需要固定风扇

### 显卡默认的风扇曲线

显卡 BIOS 的风扇策略是给游戏设计的：

```
温度低 → 风扇不转（0 RPM 静音模式）
温度高 → 风扇才转
```

挖矿是 7×24 满载，这个策略有两个问题：

1. **启动瞬间风扇不转**（温度还没上来），让人以为卡坏了
2. **曲线偏保守**，满载温度可能到 75-80°C

固定转速的好处：

```
✅ 温度稳定（不受曲线波动影响）
✅ 可以按每张卡的位置单独设（最上面的卡吸热风，给高一点）
✅ 温度趋势好观察（同样转速下温度升高 = 该清灰了）
```

---

## 6.2 ⚠️ 绝对不要用 SRBMiner 的 `--gpu-fan`

**实测结论**：`--gpu-fan` 和超频参数在同一批下发时，会导致 GPU 掉卡：

```
nvidia-smi: GPU requires reset
```

必须重启才能恢复。原因可能是 SRBMiner 的 NVML 调用顺序与风扇策略冲突。

**正确做法**：风扇用**独立进程**，等矿工启动完（45 秒后）再设置。

---

## 6.3 安装 pynvml

```bash
sudo apt install -y python3-pynvml
python3 -c "import pynvml; print(pynvml.nvmlSystemGetDriverVersion())"
```

---

## 6.4 风扇脚本

```bash
sudo tee /usr/local/bin/pearl-fan.py > /dev/null <<'PYEOF'
#!/usr/bin/env python3
"""Pearl 风扇控制（NVML 直接设置，独立于矿工）

用法:
  pearl-fan.py 70                          所有卡 70%
  pearl-fan.py 90 --bus 00000000:02:00.0   只设某一张（按 PCI 槽位）
  pearl-fan.py --config /etc/pearl-fans.json  按卡配置
  pearl-fan.py auto                        恢复驱动自动曲线

配置文件格式:
  {"default": 70, "by_bus": {"00000000:02:00.0": 90}}
"""
import json
import sys
import pynvml as nv


def apply(handle, pct):
    nfans = 1
    try:
        nfans = nv.nvmlDeviceGetNumFans(handle)
    except Exception:
        pass
    try:
        nv.nvmlDeviceSetFanControlPolicy(handle, 0, nv.NVML_FAN_POLICY_MANUAL)
    except Exception as e:
        print("  设置策略失败:", e)
    for f in range(max(1, nfans)):
        nv.nvmlDeviceSetFanSpeed_v2(handle, f, pct)


def main():
    args = sys.argv[1:]
    if not args:
        print(__doc__)
        return 2

    cfg = None
    if "--config" in args:
        i = args.index("--config")
        with open(args[i + 1], encoding="utf-8") as fh:
            cfg = json.load(fh)
        mode = "config"
    else:
        mode = args[0].strip().lower()

    only_bus = None
    if "--bus" in args:
        i = args.index("--bus")
        if i + 1 < len(args):
            only_bus = args[i + 1].strip()

    nv.nvmlInit()
    try:
        for i in range(nv.nvmlDeviceGetCount()):
            h = nv.nvmlDeviceGetHandleByIndex(i)
            pci = nv.nvmlDeviceGetPciInfo(h)
            bus = pci.busId.decode() if isinstance(pci.busId, bytes) else str(pci.busId)
            if only_bus and bus.lower() != only_bus.lower():
                continue
            name = nv.nvmlDeviceGetName(h)
            if isinstance(name, bytes):
                name = name.decode()
            before = nv.nvmlDeviceGetFanSpeed(h)

            if mode == "auto":
                nv.nvmlDeviceSetFanControlPolicy(h, 0, nv.NVML_FAN_POLICY_AUTO)
                print("GPU%d %s %s: 恢复自动（之前 %d%%）" % (i, bus, name, before))
                continue

            if mode == "config":
                pct = int(cfg.get("by_bus", {}).get(bus, cfg.get("default", 70)))
            else:
                pct = int(mode)
            pct = max(0, min(100, pct))
            apply(h, pct)
            after = nv.nvmlDeviceGetFanSpeed(h)
            print("GPU%d %s %s: %d%% -> 目标 %d%% -> 实际 %d%%" % (i, bus, name, before, pct, after))
    finally:
        nv.nvmlShutdown()
    return 0


if __name__ == "__main__":
    sys.exit(main())
PYEOF

sudo chmod +x /usr/local/bin/pearl-fan.py
```

### 为什么用 PCI 槽位而不是序号

`nvidia-smi` 的序号（0,1,2…）在**改变插槽顺序后会变**，但 PCI 槽位（`00000000:02:00.0`）不会。

```bash
# 查看每张卡的槽位
nvidia-smi --query-gpu=index,pci.bus_id,name --format=csv
```

```
index, pci.bus_id, name
0, 00000000:02:00.0, NVIDIA GeForce 8GB 级显卡
1, 00000000:03:00.0, NVIDIA GeForce 8GB 级显卡
2, 00000000:04:00.0, NVIDIA GeForce 8GB 级显卡
```

---

## 6.5 配置文件

```bash
sudo tee /etc/pearl-fans.json > /dev/null <<'EOF'
{
  "default": 70,
  "by_bus": {
    "00000000:02:00.0": 90,
    "00000000:03:00.0": 70,
    "00000000:04:00.0": 70
  }
}
EOF
```

- `default`：所有卡的默认转速
- `by_bus`：单独指定某张卡

**怎么定值**：看每张卡的满载温度，最热的那张给高一点。

```
65°C 左右 → 70% 够了
70°C 以上 → 80-90%
```

---

## 6.6 systemd 服务 + 定时器

### 服务（矿工启动 45 秒后应用一次）

```bash
sudo tee /etc/systemd/system/pearl-fan.service > /dev/null <<'EOF'
[Unit]
Description=Pearl fixed fan speed (NVML, independent of miner)
After=pearl-miner.service

[Service]
Type=oneshot
ExecStartPre=/bin/sleep 45
ExecStart=/usr/bin/python3 /usr/local/bin/pearl-fan.py --config /etc/pearl-fans.json
EOF
```

### 定时器（每 2 分钟重设，防止驱动重置）

```bash
sudo tee /etc/systemd/system/pearl-fan.timer > /dev/null <<'EOF'
[Unit]
Description=Re-apply Pearl fan speed every 2 minutes

[Timer]
OnBootSec=120
OnUnitActiveSec=120
AccuracySec=10s

[Install]
WantedBy=timers.target
EOF

sudo systemctl daemon-reload
sudo systemctl enable --now pearl-fan.timer
```

**为什么要定时重设**：显卡驱动在某些情况下（重启、休眠、驱动异常）会把风扇控制权还给 BIOS，定时器能自动纠正。

---

## 6.7 验证

```bash
# 手动跑一次
sudo python3 /usr/local/bin/pearl-fan.py --config /etc/pearl-fans.json

# 等 20 秒看实际转速
nvidia-smi --query-gpu=index,fan.speed,temperature.gpu --format=csv
```

输出示例：

```
GPU0 00000000:02:00.0 ... : 51% -> 目标 90% -> 实际 51%
GPU1 00000000:03:00.0 ... : 41% -> 目标 70% -> 实际 41%
```

> `实际` 那一栏是**设置后立刻读的**，可能还没变。等 15-30 秒再用 `nvidia-smi` 看才是真实值。

---

## 6.8 远程调整（可选）

如果想在网页上改转速，可以加一个"改配置 + 立即生效"的脚本，并给普通用户免密 sudo 权限：

```bash
sudo tee /usr/local/bin/pearl-fan-set > /dev/null <<'SHEOF'
#!/bin/bash
# 用法: pearl-fan-set <0-100> [PCI槽位]
set -e
PCT="${1:?need pct}"
BUS="${2:-}"
CFG=/etc/pearl-fans.json

python3 - "$PCT" "$BUS" "$CFG" <<'PY'
import json, pathlib, sys
pct = int(sys.argv[1]); bus = sys.argv[2]; cfg = pathlib.Path(sys.argv[3])
try:
    d = json.loads(cfg.read_text(encoding="utf-8"))
except Exception:
    d = {"default": 70, "by_bus": {}}
if not isinstance(d.get("by_bus"), dict):
    d["by_bus"] = {}
if bus:
    d["by_bus"][bus] = pct
else:
    d["default"] = pct
    d["by_bus"] = {}
cfg.write_text(json.dumps(d, ensure_ascii=False, indent=2), encoding="utf-8")
print("配置已更新:", json.dumps(d, ensure_ascii=False))
PY

exec /usr/bin/python3 /usr/local/bin/pearl-fan.py --config "$CFG"
SHEOF

sudo chmod +x /usr/local/bin/pearl-fan-set

# 只允许普通用户（比如 miner）免密执行这一个脚本
echo 'miner ALL=(root) NOPASSWD: /usr/local/bin/pearl-fan-set' | sudo tee /etc/sudoers.d/pearl-fan-set
sudo chmod 440 /etc/sudoers.d/pearl-fan-set
sudo visudo -c -f /etc/sudoers.d/pearl-fan-set
```

然后普通用户就能：

```bash
sudo -n /usr/local/bin/pearl-fan-set 75                    # 全部 75%
sudo -n /usr/local/bin/pearl-fan-set 85 00000000:02:00.0   # 单卡 85%
```

配合 [09 章](09-remote-control.md) 的远程控制，就能在网页上改风扇。

---

## 6.9 关于噪音和热量

**必须理解一件事**：

```
风扇转速不减少总发热量，只降低芯片温度
```

400W 的功耗最终全部变成房间的热量。风扇从 70% 提到 100%：

- 芯片温度降 2-5°C
- 房间温度**一点不变**
- 噪音明显变大

**想降低房间温度只有两条路**：

1. 降低功耗墙（会降算力）
2. 改善通风（开窗、排风扇、移到别的房间）

---

## 常见问题

**Q：设了 90% 但 nvidia-smi 显示还是 50%**

- 等 20-30 秒再看（驱动应用有延迟）
- 检查是否用 root 运行（普通用户会 `Insufficient Permissions`）
- 检查定时器是否覆盖了你的手动设置（配置文件的优先级最高）

**Q：风扇转速忽高忽低**

- 说明手动控制没生效，显卡还在用 BIOS 曲线
- 检查 `nvmlDeviceSetFanControlPolicy` 是否报错

**Q：能不能只设某一张卡**

可以：`pearl-fan.py 90 --bus 00000000:02:00.0`

**Q：显卡风扇不转了**

- 设成 0% 会停转（故意的）
- 如果是 BIOS 曲线，低温时会停转（正常）
- 满载还不转 = 风扇坏了或接口松了

**Q：8 卡都要固定转速，会不会很吵**

会。8 张卡 70% 的噪音不适合放卧室。矿机一般放阳台、杂物间、车库。
