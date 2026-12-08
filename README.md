# Pearl Miner Tutorial

> 一份可以**直接照着做**的 Pearl (PRL) 显卡挖矿教程：从搭 8 卡平台、装系统、配矿池隧道，到超频、控温、远程监控，全部是可复制的配置和脚本。
>
> 写给两类读者：
> - **人**：按章节顺序做，每步都有命令和验证方法。
> - **AI**：把整个仓库丢给 AI，它能直接理解架构、复制脚本、按你的硬件改参数。

---

## 这个仓库解决什么问题

Pearl 挖矿看起来简单（装个矿工连矿池），实际会遇到一连串坑：

| 坑 | 后果 | 本教程对应章节 |
|---|---|---|
| 矿池在国内连不上 | 完全挖不了 | [03 隧道](docs/03-pool-tunnel.md) |
| SRBMiner 超频参数顺序写错 | **不报错，但完全不生效** | [05 超频](docs/05-overclock.md) |
| 矿工用普通用户跑 | **超频静默失效** | [05 超频](docs/05-overclock.md) |
| 用 `--gpu-fan` 设风扇 | **显卡掉卡，必须重启** | [06 风扇](docs/06-fans.md) |
| 低端 CPU 被矿工吃满 | SSH 连不上（banner timeout） | [04 矿工](docs/04-miner-setup.md) |
| 系统自动升级显卡驱动 | 驱动版本不匹配，显卡全掉 | [10 排查](docs/10-troubleshooting.md) |
| 8 卡用 PCIe x1 转接 | 带宽、供电、散热都要算 | [01 硬件](docs/01-hardware-8gpu.md) |

**这些坑我们都踩过**，每条都写了解法。

---

## 目录

### 基础
| 章节 | 内容 |
|---|---|
| [01 八卡平台搭建](docs/01-hardware-8gpu.md) | 主板/CPU/电源/转接板/机架/风道，8 卡怎么插、怎么供电 |
| [02 系统与驱动](docs/02-system-driver.md) | Ubuntu Server 安装、NVIDIA 驱动（含 50 系注意事项）、持久模式 |
| [03 矿池与隧道](docs/03-pool-tunnel.md) | 矿池地址、为什么需要 VPS 中转、SSH 隧道全套配置 |
| [04 矿工安装与配置](docs/04-miner-setup.md) | SRBMiner 安装、启动脚本、systemd 服务、CPU 限流 |

### 调优
| 章节 | 内容 |
|---|---|
| [05 超频](docs/05-overclock.md) | 核心/显存偏移、参数顺序、root 权限、稳定性测试 |
| [06 风扇控制](docs/06-fans.md) | 按卡固定转速、pynvml 脚本、systemd 定时器、为什么不建议自动曲线 |
| [07 温度保护](docs/07-thermal.md) | 高温自动停机、降到阈值自动恢复 |

### 运维
| 章节 | 内容 |
|---|---|
| [08 监控看板](docs/08-monitoring.md) | 上报端设计、看板后端/前端、告警规则、推送分级 |
| [09 远程控制](docs/09-remote-control.md) | 不停机远程 暂停/恢复/调风扇 的实现 |
| [10 故障排查](docs/10-troubleshooting.md) | 18 个真实故障的现象 → 原因 → 解决 |
| [11 命令速查](docs/11-cheatsheet.md) | 日常运维命令，一页纸 |

### 脚本
| 文件 | 用途 |
|---|---|
| [scripts/install.sh](scripts/install.sh) | 一键安装（驱动 + 矿工目录 + systemd 服务） |
| [scripts/pearl-miner-run.sh](scripts/pearl-miner-run.sh) | 矿工启动器（自动数卡 + 分组超频参数） |
| [scripts/pearl-fan.py](scripts/pearl-fan.py) | 风扇控制（NVML 直接设置，按卡配置） |
| [scripts/pearl-fan-set](scripts/pearl-fan-set) | 改风扇配置并立即生效（可给普通用户免密 sudo） |
| [scripts/pearl-tempguard.sh](scripts/pearl-tempguard.sh) | 温度保护 |
| [scripts/pearl-tunnel.service](scripts/pearl-tunnel.service) | SSH 隧道 systemd 单元 |

---

## 5 分钟快速开始

假设你已经装好 Ubuntu、插好显卡、能上网：

```bash
# 1. 装驱动（50 系必须用 open 内核模块）
sudo apt update
sudo apt install -y nvidia-driver-580-open
sudo reboot

# 2. 确认显卡都在
nvidia-smi -L

# 3. 打开持久模式（超频前提）
sudo nvidia-smi -pm 1

# 4. 拉本仓库
git clone <this-repo> ~/pearl-tutorial
cd ~/pearl-tutorial

# 5. 一键安装（会问你钱包地址、worker 名、VPS 地址）
sudo bash scripts/install.sh

# 6. 看状态
systemctl status pearl-miner
journalctl -u pearl-miner -f
```

更详细的每一步见 [docs/02](docs/02-system-driver.md) 之后各章。

---

## 系统架构（一图看懂）

```
              ┌──────────────┐
              │  矿池服务器   │  global.pearlfortune.org:8888
              └──────▲───────┘
                     │ 1.3ms（同机房）
              ┌──────┴───────┐
              │  海外 VPS     │  只做端口转发，不挖矿
              │  ssh -L 隧道  │
              └──────▲───────┘
                     │ 80ms（家庭宽带到海外）
              ┌──────┴───────┐
              │   矿机本机    │
              │  SRBMiner     │──► 127.0.0.1:18888（隧道入口）
              │  agent        │──► 上报看板（HTTP）
              └──────────────┘
```

**为什么要有 VPS**：国内直连矿池 443 端口被阻断、8888 端口握手超时。VPS 只做一层 SSH 端口转发，本身不产生算力。

---

## 硬件最低要求

| 项目 | 最低 | 推荐 |
|---|---|---|
| 显卡 | 任意 NVIDIA 8GB+（CUDA） | 8GB 级显卡 / 4060 Ti |
| CPU | 双核（够用但会卡） | 四核以上，避免 CPU 成瓶颈 |
| 内存 | 4 GB | 8 GB |
| 系统盘 | 32 GB | 64 GB SSD |
| 电源 | 单卡 450W / 八卡 2×1200W | 按 [01 章](docs/01-hardware-8gpu.md) 的功耗表算 |
| 系统 | Ubuntu 22.04 / 24.04 | Ubuntu Server 24.04 |

> **不支持**：AMD 显卡（算法只支持 CUDA）、Apple M 系列、纯 CPU 挖矿。

---

## 给 AI 的使用说明

如果你是把本仓库丢给 AI，让它帮你搭矿机，可以这样开场：

```
这是一个 Pearl (PRL) 挖矿教程仓库。我的硬件是：
- 显卡：<型号> × <数量>
- CPU：<型号>，内存 <大小>
- 系统：<Ubuntu 版本>
- 有/没有 海外 VPS

请按 docs/ 的顺序指导我完成部署。
涉及具体参数时（超频值、风扇转速、功耗墙），
不要照抄教程里的数字，先问我硬件型号，或者告诉我怎么测。
注意 docs/10 里列出的已知坑，尤其是：
矿工必须 root 运行、超频参数顺序、不要用 --gpu-fan、
不要让系统自动升级 NVIDIA 驱动。
```

AI 需要知道的几个关键事实（都在文档里展开）：

1. 矿工必须以 **root** 运行，否则 NVML 设置频率会被拒绝（**不报错**）。
2. 所有 `--gpu-coffsetN` 必须写在所有 `--gpu-mclockN` **之前**，交错写会静默失效。
3. **不要**用 SRBMiner 的 `--gpu-fan`，会和超频冲突导致掉卡。
4. 风扇用独立进程（pynvml）+ systemd timer，每 2 分钟重设一次。
5. NVIDIA 驱动包必须 `apt-mark hold`，否则自动升级后不重启就会出现 NVML 版本不匹配、显卡全部消失。

---

## 免责声明

- 挖矿收益随币价、难度、电价波动，本教程不承诺任何收益。
- 超频、改风扇转速、改功耗墙都可能影响硬件保修，风险自担。
- 显卡长期满载会加速风扇和硅脂老化，请自行评估。
- 请遵守当地关于加密货币挖矿的法律法规。

## License

MIT，见 [LICENSE](LICENSE)。
