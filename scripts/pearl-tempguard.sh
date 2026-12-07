#!/bin/bash
# Pearl 温度保护：>=80°C 停矿工，全部 <70°C 恢复
# 由 pearl-tempguard.timer 每 30 秒调用一次
#
# 状态标记 /run/pearl-temp.pause 的作用：
#   存在 = 当前是因温度保护停机的（区别于手动暂停）
#   上报端读这个文件，可以把状态上报成 "paused (thermal)"

HOT=80
COOL=70
FLAG=/run/pearl-temp.pause

max=$(nvidia-smi --query-gpu=temperature.gpu --format=csv,noheader,nounits 2>/dev/null | sort -n | tail -1)
[ -z "$max" ] && exit 0

if [ "$max" -ge "$HOT" ] && [ ! -f "$FLAG" ]; then
  touch "$FLAG"
  systemctl stop pearl-miner
  logger -t pearl-tempguard "温度 ${max}C >= ${HOT}C，已停止挖矿"
elif [ -f "$FLAG" ] && [ "$max" -lt "$COOL" ]; then
  rm -f "$FLAG"
  systemctl start pearl-miner
  logger -t pearl-tempguard "温度降至 ${max}C，已恢复挖矿"
fi
