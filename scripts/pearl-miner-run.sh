#!/bin/bash
# Pearl 矿工启动器（模板）
#
# 需要修改的地方：
#   WALLET  → 你的钱包地址
#   WORKER  → worker 名
#   POOL    → 直连写 global.pearlfortune.org:8888；走隧道写 127.0.0.1:18888
#   CORE    → 核心偏移 MHz（先保守，按 docs/05 测）
#   MEMC    → 显存频率
#
# ⚠️ 关键：所有 --gpu-coffsetN 必须集中在前面，--gpu-mclockN 集中在后面。
#    交错传入会被 SRBMiner 静默忽略（不报错，但超频完全不生效）。
#
# ⚠️ 必须以 root 运行（systemd 里 User=root），否则 NVML 设置频率会被拒绝。

set -u

WALLET="YOUR_WALLET_ADDRESS"
WORKER="rig1"
POOL="127.0.0.1:18888"
CORE=499
MEMC=810
BIN="/home/miner/pearl/srbminer/SRBMiner-MULTI"

# 1) 等 NVIDIA 驱动就绪（最多 90 秒）
for i in $(seq 1 90); do
  [ -e /dev/nvidia0 ] && break
  sleep 1
done

# 2) 走隧道时，等隧道端口（最多 90 秒）
case "$POOL" in
  127.0.0.1:*)
    port="${POOL##*:}"
    for i in $(seq 1 90); do
      if (exec 3<>/dev/tcp/127.0.0.1/"$port") 2>/dev/null; then exec 3<&-; break; fi
      sleep 1
    done
    ;;
esac

# 3) 自动数卡
N=$(nvidia-smi -L 2>/dev/null | wc -l)
[ "$N" -ge 1 ] || { echo "no GPU detected"; exit 1; }

# 4) 生成分组超频参数
COFF=""; MCLK=""
for i in $(seq 0 $((N-1))); do
  COFF="$COFF --gpu-coffset$i $CORE"
  MCLK="$MCLK --gpu-mclock$i $MEMC"
done

echo "starting SRBMiner: $N GPUs | core+$CORE | mem $MEMC"
exec "$BIN" --algorithm pearlhash --pool "$POOL" --wallet "$WALLET" \
     --worker "$WORKER" --disable-cpu $COFF $MCLK
