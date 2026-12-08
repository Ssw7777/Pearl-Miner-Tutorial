# 安装矿工与启动服务

从 SRBMiner 上游的正式发行页取得适用于本机的 Linux 包。核对发布来源和提供的校验值，解压后先用普通用户运行 `./SRBMiner-MULTI --help`，确认算法与统计周期选项受支持。

```sh
sudo install -d -o root -g root -m 0755 /opt/pearl/srbminer
sudo install -o root -g root -m 0755 ./SRBMiner-MULTI /opt/pearl/srbminer/SRBMiner-MULTI
```

从教程仓库运行 `sudo bash scripts/install.sh`。脚本检查程序及父目录所有权和写权限，把本机输入写入仅 root 可读的配置。安装器不包含矿工发行文件。启动脚本按运行时发现的设备生成参数。

检查 `systemctl is-active pearl-miner`。用本次服务的 InvocationID 筛选 journal，核对正算力和接受份额。服务启动与矿池接受份额是两个独立的验收步骤。
