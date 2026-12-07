# 03 · 矿池与隧道

> 目标：让矿机稳定连上矿池。
>
> 如果你的机器能直连矿池，本章只需要看 3.2；如果不能（国内绝大多数情况），需要按 3.3 搭隧道。

---

## 3.1 矿池信息

| 项目 | 值 |
|---|---|
| 矿池地址 | `global.pearlfortune.org` |
| 普通端口 | `8888`（stratum） |
| TLS 代理端口 | `443`（部分矿工支持） |
| 结算方式 | PPS（按份额即时结算） |
| 费率 | 约 5% |

**你的 worker 名**：随便起，用于在矿池后台区分多台机器，例如 `rig1`。

---

## 3.2 先测试能不能直连

```bash
# 方法 1：bash 内置 tcp（不用装东西）
timeout 5 bash -c '</dev/tcp/global.pearlfortune.org/8888' && echo "8888 OK" || echo "8888 FAIL"
timeout 5 bash -c '</dev/tcp/global.pearlfortune.org/443'  && echo "443 OK"  || echo "443 FAIL"

# 方法 2：nc（需要装 netcat-openbsd）
nc -zv -w5 global.pearlfortune.org 8888
```

| 结果 | 说明 |
|---|---|
| 8888 OK | 可以直连，跳过 3.3，直接进 [04 章](04-miner-setup.md) |
| 443 OK 但 8888 FAIL | 用 443（如果矿工支持 TLS） |
| 两个都 FAIL/超时 | **需要隧道**（国内常见） |

> 国内实测：443 端口完全阻断，8888 端口握手多数超时。所以基本都要隧道。

---

## 3.3 搭 SSH 隧道（国内必看）

### 原理

```
矿机 ──SSH 加密──► 海外 VPS ──内网──► 矿池
      (隧道)          (转发)       (1-3ms)
```

VPS 只做端口转发，**不挖矿、不占带宽**（挖矿流量每秒只有几 KB）。

### 买什么 VPS

| 项目 | 要求 | 说明 |
|---|---|---|
| 配置 | 1 核 / 512MB 内存 / 10GB 硬盘 | 最便宜的即可 |
| 带宽 | 1Mbps 都够 | 挖矿流量极小 |
| **位置** | **离矿池近**（东京/新加坡） | 决定延迟，见下表 |
| 系统 | Ubuntu 22.04 / 24.04 | 和矿机一致好维护 |
| 价格 | ¥30-60/月 | 一般够用 |

**位置很重要**：

```
矿机 → VPS → 矿池
      ↑        ↑
   这一段是     这一段越小越好
   物理距离     （矿池在东京时，东京 VPS 只要 1-3ms）
```

实测：矿池 `global.pearlfortune.org` 解析到东京机房，东京 VPS 到矿池 **1.3ms**。

### 准备工作

**① 在矿机生成密钥**

```bash
ssh-keygen -t ed25519 -N "" -f ~/.ssh/id_ed25519
```

**② 把公钥装到 VPS**

```bash
ssh-copy-id ubuntu@<你的VPS_IP>
# 输入一次 VPS 密码，之后就能免密登录
```

**③ 测试免密**

```bash
ssh -o BatchMode=yes ubuntu@<你的VPS_IP> echo ok
# 输出 ok 就成功
```

> `BatchMode=yes` 很关键：它禁止密码交互。不然后台运行时 ssh 会卡在密码提示，隧道反复重启。

### 手动测试隧道

```bash
ssh -N \
    -o StrictHostKeyChecking=no \
    -o BatchMode=yes \
    -o ServerAliveInterval=10 \
    -o ServerAliveCountMax=6 \
    -o ExitOnForwardFailure=yes \
    -L 127.0.0.1:18888:global.pearlfortune.org:8888 \
    ubuntu@<你的VPS_IP>
```

这个命令的意思是：

```
在本机 127.0.0.1:18888 开一个监听
所有进这个端口的数据 → 通过 SSH 加密送到 VPS
VPS 再帮你转发到 global.pearlfortune.org:8888
```

**另开一个终端验证**：

```bash
ss -tlnp | grep 18888          # 应该看到 ssh 在监听
timeout 5 bash -c '</dev/tcp/127.0.0.1/18888' && echo "隧道通"
```

隧道通之后，矿工的矿池地址要写 `127.0.0.1:18888`（不是真实矿池地址）。

### 做成 systemd 服务（开机自启 + 断线重连）

```bash
sudo tee /etc/systemd/system/pearl-tunnel.service > /dev/null <<'EOF'
[Unit]
Description=Pearl pool SSH tunnel
After=network-online.target
Wants=network-online.target

[Service]
User=miner
ExecStart=/usr/bin/ssh -i /home/miner/.ssh/id_ed25519 -N \
    -o StrictHostKeyChecking=no \
    -o BatchMode=yes \
    -o ServerAliveInterval=10 \
    -o ServerAliveCountMax=6 \
    -o TCPKeepAlive=yes \
    -o ConnectTimeout=10 \
    -o ExitOnForwardFailure=yes \
    -L 127.0.0.1:18888:global.pearlfortune.org:8888 \
    ubuntu@YOUR_VPS_IP
Restart=always
RestartSec=3

[Install]
WantedBy=multi-user.target
EOF

sudo systemctl daemon-reload
sudo systemctl enable --now pearl-tunnel
systemctl status pearl-tunnel
```

### 参数解释（每个都有用）

| 参数 | 作用 | 不加会怎样 |
|---|---|---|
| `-N` | 不执行远程命令，只做转发 | 会开个 shell 占着 |
| `BatchMode=yes` | 禁止密码交互 | 后台卡在密码提示，隧道反复重启 |
| `ServerAliveInterval=10` | 每 10 秒发心跳 | 网络静默断开时不知道 |
| `ServerAliveCountMax=6` | 6 次没响应才断（60 秒容忍） | 网络抖一下就重连 |
| `TCPKeepAlive=yes` | 开 TCP 层保活 | NAT 超时后连接被丢弃 |
| `ExitOnForwardFailure=yes` | 端口绑定失败就退出 | 静默失败，你以为通了其实没通 |
| `Restart=always` | systemd 自动重启 | 断了不会恢复 |

---

## 3.4 验证整条链路

```bash
# 1. 隧道在跑
systemctl is-active pearl-tunnel     # active

# 2. 端口在听
ss -tlnp | grep 18888

# 3. 隧道能通到矿池
timeout 5 bash -c '</dev/tcp/127.0.0.1/18888' && echo OK

# 4. 延迟（可选）
ping -c 5 <VPS_IP>
```

全部正常就可以配矿工了 → [04 章](04-miner-setup.md)。

---

## 常见问题

**Q：隧道反复重启（Restart 计数器一直涨）**

```bash
journalctl -u pearl-tunnel -n 30 --no-pager
```

看错误：

| 错误 | 原因 | 解决 |
|---|---|---|
| `Permission denied (publickey)` | 密钥没装好 | 重新 `ssh-copy-id` |
| `Host key verification failed` | 第一次连没确认 | 加 `StrictHostKeyChecking=no` 或先手动连一次 |
| `Connection timed out` | VPS 连不上（网络问题） | 换时段/换 VPS |
| `bind: Address already in use` | 18888 被占 | `ss -tlnp \| grep 18888` 找占用进程 |

**Q：SSH 连矿机报 `banner exchange timeout`**

不是隧道问题，是矿机 CPU 被吃满。见 [04 章](04-miner-setup.md) 的 `CPUQuota`。

**Q：能不能不用 VPS？**

可以试这些（成功率依次降低）：
- 换矿池的备用端口
- 用 SOCKS5 代理（矿工支持 `--socks5` 的话）
- 用别人的中转服务（不推荐，信任问题）

**Q：VPS 挂了怎么办？**

矿机会自动重连，等 VPS 恢复就行。如果长期用，建议准备第二台 VPS 做备用（改 systemd 里的 IP 就能切换）。

**Q：隧道会不会被墙？**

SSH 是加密流量，通常没问题。如果被干扰，可以把 VPS 的 SSH 端口从 22 改成 443（很多防火墙对 443 更宽容）。
