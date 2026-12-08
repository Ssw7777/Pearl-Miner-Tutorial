# 风扇

先确认驱动与 NVML 支持读取和设置转速。用 `nvidia-smi --query-gpu=pci.bus_id,fan.speed,temperature.gpu --format=csv` 取得本机槽位。设置前核对槽位和实际显卡。

`pearl-fan-set` 接受目标百分比和可选 PCI 槽位。不带槽位会影响所有已登记设备。目标值保存在本机配置，实测转速由驱动报告。遇到缺测时检查驱动和权限。
