# 05 · 超频

> 目标：用最低的功耗拿到最高的算力，并且**确认超频真的生效了**。
>
> ⚠️ 超频会让显卡保修失效，风险自担。别一上来就用别人的数字，先测。

---

## 5.1 超频能带来多少

以 示例：8GB 级显卡 为例（实测）：

| 状态 | 核心频率 | 单卡算力 | 单卡功耗 |
|---|---|---|---|
| 默认 | 约 2.7 GHz | 101 TH/s | 143 W |
| 超频 | **约 3.0 GHz** | **约 110 TH/s** | 130 W |

**注意：功耗反而降低了。** 因为频率被锁在甜点值，避免了显卡在高频高电压区间的浪费。

---

## 5.2 三个参数

| 参数 | 含义 | 常用值 |
|---|---|---|
| `--gpu-coffsetN 499` | 核心偏移 +400~500 MHz | 400-500 |
| `--gpu-mclockN 810` | 显存频率（绝对值） | 800-850 |
| `--gpu-plimitN 130` | 功耗墙（瓦） | 可选，降温用 |

> 不同型号甜点值差异很大。**先用保守值跑 1 小时，确认稳定再往上加。**

---

## 5.3 ⚠️ 两个必须知道的坑

### 坑 1：参数顺序（不报错但无效）

```bash
# ❌ 交错：超频完全没生效，但不报错
--gpu-coffset0 499 --gpu-mclock0 810 --gpu-coffset1 499 --gpu-mclock1 810

# ✅ 分组：先所有 offset，再所有 mclock
--gpu-coffset0 499 --gpu-coffset1 499 --gpu-mclock0 810 --gpu-mclock1 810
```

启动脚本里用两个变量分开拼接就是为了这个：

```bash
COFF=""; MCLK=""
for i in $(seq 0 $((N-1))); do
  COFF="$COFF --gpu-coffset$i $CORE"
  MCLK="$MCLK --gpu-mclock$i $MEMC"
done
exec "$BIN" ... $COFF $MCLK
```

### 坑 2：必须 root 运行

SRBMiner 通过 NVML 设置频率，**需要 root 权限**。用普通用户运行时：

- 不报错
- 日志看起来正常
- 但 `nvidia-smi` 里频率纹丝不动

这就是 `pearl-miner.service` 里 `User=root` 的原因。

**验证方法**：

```bash
# 看频率是不是真的变了
nvidia-smi --query-gpu=index,clocks.sm,clocks.mem --format=csv
# 默认 约 2.7 GHz 级 → 应该看到 约 3.0 GHz 级
```

---

## 5.4 怎么找到自己显卡的甜点值

### 步骤

```bash
# 1. 先跑默认，记录基准
systemctl restart pearl-miner
sleep 300
journalctl -u pearl-miner -n 40 -o cat | grep Hashrate | tail -1

# 2. 加核心偏移（从小开始）
# 编辑 /usr/local/bin/pearl-miner-run.sh，把 CORE 改成 200
sudo systemctl restart pearl-miner
sleep 300
# 记录算力和温度

# 3. 逐步加：200 → 300 → 400 → 500
#    每次跑 10-30 分钟，观察：
#    - 算力是否上升
#    - 硬件错误（HW）是否出现
#    - 是否崩溃重启

# 4. 出现以下任一情况，退回上一个值：
#    - HW 错误 > 0
#    - 矿工崩溃/重启
#    - 算力反而下降
#    - 花屏/驱动报错
```

### 判断标准

| 现象 | 说明 |
|---|---|
| 算力上升，HW=0，温度正常 | ✅ 继续加 |
| 算力不再上升 | 到瓶颈了，停在这个值 |
| HW > 0 | 超频过头，**退 50-100 MHz** |
| 崩溃、重启频繁 | 退 100 MHz，或加一点电压/功耗墙 |
| 温度 > 80°C | 先解决散热，别继续超 |

---

## 5.5 显存频率

`--gpu-mclock` 是**绝对值**（不是偏移），单位 MHz。

```bash
# 查看默认值
nvidia-smi --query-gpu=clocks.mem --format=csv
# 例如 13801 MHz
```

PRL 算法对显存不敏感，**显存超频收益很小**，主要提升来自核心。

建议：显存保持默认，或者只加 200-400，别碰极限（显存超频容易出错且难排查）。

---

## 5.6 多卡单独调速

不同的卡体质不同，可以给每张卡不同的值：

```bash
# 卡 0 体质好，超多点；卡 1 保守
--gpu-coffset0 500 --gpu-coffset1 400 --gpu-mclock0 810 --gpu-mclock1 810
```

启动脚本改造：

```bash
CORE_LIST=(500 400 450)     # 按顺序对应 GPU 0,1,2
COFF=""; MCLK=""
for i in $(seq 0 $((N-1))); do
  c=${CORE_LIST[$i]:-400}   # 超出列表就用默认 400
  COFF="$COFF --gpu-coffset$i $c"
  MCLK="$MCLK --gpu-mclock$i 810"
done
```

---

## 5.7 功耗墙（降温用）

如果温度太高，可以限制功耗：

```bash
--gpu-plimit0 120 --gpu-plimit1 120 --gpu-plimit2 120
```

| 功耗墙 | 算力变化 | 温度变化 |
|---|---|---|
| 不限制（约 135W） | 基准 | 基准 |
| 120W | -3~5% | -4~6°C |
| 110W | -8~10% | -8~10°C |

**权衡**：降功耗会降算力。如果房间太热，这是唯一有效的办法（风扇转速不减少总发热量）。

---

## 5.8 稳定性测试

改完超频后，至少观察 **1 小时**：

```bash
# 盯着看
watch -n 30 'nvidia-smi --query-gpu=index,clocks.sm,temperature.gpu,power.draw --format=csv,noheader; echo; journalctl -u pearl-miner -n 5 -o cat | grep Hashrate | tail -1'
```

**稳定标准**：

```
✅ 算力波动 < 2%
✅ HW 错误 = 0
✅ 温度 < 75°C（长期 < 80°C）
✅ 矿工不重启（systemctl show pearl-miner -p NRestarts）
✅ 连续跑 24 小时无异常
```

---

## 5.9 一键查看超频是否生效

```bash
nvidia-smi --query-gpu=index,clocks.sm,clocks.mem,power.draw,temperature.gpu --format=csv
```

对比默认值：

```
默认: 约 2.7 GHz / mem 13801 / 143W
超频: 约 3.0 GHz / mem 810   / 130W   ← 生效
未生效: 约 2.7 GHz / mem 13801 ← 没生效，检查 root 和参数顺序
```

---

## 常见问题

**Q：改了参数但频率没变**

1. 检查 `User=root`（不是 miner）
2. 检查参数是否分组
3. 检查 `nvidia-smi -pm 1` 是否开启
4. 重启矿工，看启动日志里的参数行

**Q：超频后算力反而降了**

- 温度过高触发了降频：看 `nvidia-smi` 的 `clocks_throttle_reasons`
- 或者核心频率超过了稳定点，退 50 MHz

**Q：一张卡超频后掉卡（nvidia-smi 里消失）**

- 说明这个偏移对它来说太高，退回去
- 也可能是转接板供电不足（见 [01 章](01-hardware-8gpu.md)）

**Q：能不能用 MSI Afterburner 那种曲线超频**

Linux 下没有等价工具。NVML 只支持偏移/锁定两种模式。想要更精细的控制需要写脚本调 `nvidia-settings`，复杂度高收益小。
