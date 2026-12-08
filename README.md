# Pearl GPU 挖矿部署指南

本教程使用 Linux、NVIDIA 显卡、systemd 和 SRBMiner。钱包、worker、网络参数及硬件清单由操作者在本机填写。安装器在已安装驱动的机器上部署服务，默认保留显卡出厂时钟。

## 安装

1. 按 [硬件检查](docs/01-hardware.md) 和 [系统与驱动](docs/02-system-driver.md) 确认所有预期设备可见。
2. 按 [矿工安装](docs/04-miner-setup.md) 核对上游发行文件，把矿工安装到受保护的目录。
3. 下载本仓库并检查脚本。运行 `sudo bash scripts/install.sh`，按提示在本机填写钱包、worker 和矿池。需要 SSH 转发时按 [矿池连接](docs/03-pool-tunnel.md) 先准备跳板。
4. 安装器返回 0 表示当前服务已记录正算力和矿池接受份额。返回 2 表示仍待确认，可运行 `journalctl -u pearl-miner -b -f`。安装前置检查失败时按输出处理。

## 运行与维护

[超频验收](docs/05-overclock.md) · [独立风扇设置](docs/06-fans.md) · [温控](docs/07-thermal.md) · [监控与记账](docs/08-monitoring.md) · [远程控制](docs/09-remote-control.md) · [故障排查](docs/10-troubleshooting.md) · [命令速查](docs/11-cheatsheet.md)

