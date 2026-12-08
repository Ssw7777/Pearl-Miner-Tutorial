#!/usr/bin/env python3
"""Pearl 风扇控制（NVML 直接设置，独立于矿工）

用法:
  pearl-fan.py 70                          所有卡 70%
  pearl-fan.py 90 --bus 00000000:02:00.0   只设某一张（按 PCI 槽位）
  pearl-fan.py --config /etc/pearl-fans.json  按卡配置
  pearl-fan.py auto                        恢复驱动自动曲线

配置文件格式:
  {"default": 70, "by_bus": {"00000000:02:00.0": 90}}

注意：必须以 root 运行，否则 NVML 会返回 Insufficient Permissions。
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
