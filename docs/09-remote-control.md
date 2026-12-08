# 09 · 远程控制

> 目标：人在外面，也能暂停、恢复、调风扇，**不需要 SSH**，也不会因为矿机 CPU 卡死而失效。

---

## 9.1 为什么不用 SSH 直接控制

| 方式 | 问题 |
|---|---|
| 手机 SSH 到矿机 | 装 App、记命令，麻烦 |
| SSH 到矿机执行 systemctl | **矿机 CPU 被吃满时 SSH 连不上** |
| 网页点按钮 → 服务器写命令 → 矿机拉取 | ✅ 最可靠 |

核心思路：**矿机主动来取命令**，不依赖服务器能连上矿机。

---

## 9.2 架构

```
网页点「暂停」
    │ POST /api/cmd {worker, action}
    ▼
看板服务器  写 data/cmd/<worker>.json
    {"seq": 12, "action": "stop", "ts": ...}
    ▲
    │ 矿机 agent 每 5 秒轮询 GET /api/cmd?w=rig1
    │ 发现 seq 变大 → 执行 → 记录已执行到 12
```

**关键点**：

1. 矿机是主动方（拉），服务器不需要能连矿机
2. `seq` 单调递增，避免重复执行
3. 矿机本地记录"已执行到第几条"，重启后不会重放旧命令

---

## 9.3 服务端

### 写命令

```python
def write_cmd(worker, action, extra=None):
    cur = read_cmd(worker)
    obj = {"seq": int(cur.get("seq") or 0) + 1,
           "action": action,
           "ts": int(time.time()),
           "by": "web"}
    if extra:
        obj.update(extra)
    tmp = CMDS / (worker + ".json.tmp")
    tmp.write_text(json.dumps(obj), encoding="utf-8")
    os.replace(tmp, CMDS / (worker + ".json"))     # 原子替换
    return obj
```

### HTTP 接口

```python
# POST /api/cmd
# Header: X-Ctl-Key: <控制密码>
# Body: {"worker":"rig1","action":"stop"}  或
#       {"worker":"rig1","action":"fan","pct":75,"bus":"00000000:02:00.0"}
```

**必须校验控制密码**，否则任何人都能停你的矿机。

---

## 9.4 矿机端

```python
def apply_cmd(cfg):
    try:
        with OPENER.open(cmd_url(cfg), timeout=10) as r:
            d = json.loads(r.read().decode())
    except Exception:
        return

    seq = int(d.get("seq") or 0)
    seq_file = os.path.join(BASE, "cmd.seq")
    try:
        done = int(open(seq_file).read().strip() or 0)
    except Exception:
        done = 0

    if seq <= done:
        return                      # 已经执行过

    # 过期命令不执行（防止 cmd.seq 丢失后重放旧命令）
    ts = int(d.get("ts") or 0)
    if ts and (time.time() - ts) > 3600:
        open(seq_file, "w").write(str(seq))
        print("忽略过期命令 seq=%s" % seq)
        return

    act = d.get("action")
    unit = cfg.get("miner_unit", "pearl-miner")

    if act in ("stop", "start", "restart"):
        subprocess.run(["sudo", "-n", "systemctl", act, unit], timeout=30)
    elif act == "fan":
        pct = int(d.get("pct") or 0)
        bus = d.get("bus") or ""
        args = ["sudo", "-n", "/usr/local/bin/pearl-fan-set", str(pct)]
        if bus:
            args.append(bus)
        subprocess.run(args, timeout=30)
    else:
        return

    open(seq_file, "w").write(str(seq))
```

### ⚠️ 两个必须注意的点

**① `cmd.seq` 千万不能删**

删了之后序号归零，服务器上一条**几周前**的命令会被当成新命令执行，可能导致矿机莫名暂停。

**② 过期命令防护**

即使 seq 丢了，`ts` 超过 1 小时的命令直接忽略（见上面代码）。

---

## 9.5 授权（最小权限）

矿机 agent 用普通用户 `miner` 跑，但它需要执行 `systemctl` 和 `pearl-fan-set`。**不要给它 ALL 权限**，只放行这几个命令：

```bash
sudo tee /etc/sudoers.d/pearl-miner-ctl > /dev/null <<'EOF'
miner ALL=(root) NOPASSWD: /bin/systemctl start pearl-miner, \
                           /bin/systemctl stop pearl-miner, \
                           /bin/systemctl restart pearl-miner, \
                           /bin/systemctl is-active pearl-miner, \
                           /usr/local/bin/pearl-fan-set
EOF

sudo chmod 440 /etc/sudoers.d/pearl-miner-ctl
sudo visudo -c -f /etc/sudoers.d/pearl-miner-ctl
```

> `sudo -n` 表示不交互（禁止密码提示），配合这条白名单才能正常执行。

---

## 9.6 网页端

### 按钮

```html
<select id="ctlW"><!-- 机器列表 --></select>
<select id="fanCard">
  <option value="">全部卡</option>
  <option value="00000000:02:00.0">卡 0</option>
</select>
<input id="fanPct" type="number" min="0" max="100" value="70">
<button id="fanApply">应用</button>
<input id="ctlK" type="password" placeholder="控制密码">
<button id="ctlStop">暂停</button>
<button id="ctlStart">恢复</button>
```

### 发送命令

```javascript
async function send(action, extra = {}) {
  const key = document.getElementById("ctlK").value.trim();
  if (!key) { alert("先填控制密码"); return; }
  const r = await fetch("/api/cmd", {
    method: "POST",
    headers: { "Content-Type": "application/json", "X-Ctl-Key": key },
    body: JSON.stringify({ worker: curWorker, action, ...extra })
  });
  const d = await r.json();
  if (r.ok) alert("已下发，矿机约 5-10 秒内执行");
  else alert(r.status === 401 ? "控制密码错误" : "失败：" + (d.err || r.status));
}
```

### 反馈

网页上要显示"命令已下发，等待矿机执行"——因为命令是异步的，矿机最多 5 秒后才执行。

---

## 9.7 验证

```bash
# 1. 网页点暂停
# 2. 等 10 秒
ssh miner@<矿机IP> 'systemctl is-active pearl-miner'
# 应该输出 inactive

# 3. 看 agent 日志
journalctl -u pearl-agent -n 20 | grep remote
# remote: STOP

# 4. 点恢复，再等 10 秒
ssh miner@<矿机IP> 'systemctl is-active pearl-miner'
# active
```

---

## 9.8 安全建议

| 项目 | 要求 |
|---|---|
| 控制密码 | 至少 8 位，不要用 123/666 这类 |
| 传输 | 必须 HTTPS（明文 HTTP 会泄露密码） |
| 网页本身 | 加登录（basic auth 或 cookie），别公开 |
| 令牌 | 上报令牌和控制密码分开，不要复用 |
| 日志 | 每次命令都记录（谁、什么时候、做了什么） |

---

## 9.9 其他远程方案对比

| 方案 | 优点 | 缺点 |
|---|---|---|
| **命令队列（本文）** | 不依赖矿机可达性、可审计 | 需要自己写 agent |
| 服务器 SSH 到矿机 | 简单 | 矿机 CPU 卡死时失效；需要公网/IP |
| Tailscale/ZeroTier | 组网简单 | 需要装客户端；矿机上多一个常驻进程 |
| 智能插座 | 能断电重启 | 只能开关机，不能暂停/调风扇 |
| 路由器端口转发 | 直连 | 暴露端口有风险 |

**推荐**：命令队列（控制）+ 智能插座（兜底硬件重启）。
