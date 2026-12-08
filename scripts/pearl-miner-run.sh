#!/bin/bash
# Runtime configuration is installed on the host and stays outside the repository.
set -euo pipefail
source /etc/pearl-miner.conf
: "${WALLET:?}" "${WORKER:?}" "${POOL:?}"
bin=/opt/pearl/srbminer/SRBMiner-MULTI
gpus=$(nvidia-smi --query-gpu=index --format=csv,noheader,nounits)
opts=()
for index in $gpus; do
  [[ "$index" =~ ^[0-9]+$ ]] || exit 1
  if [[ -n "${CORE:-}" ]]; then opts+=("--gpu-coffset$index" "$CORE"); fi
done
[[ -n "$gpus" ]] || exit 1
for index in $gpus; do
  if [[ -n "${MEMC:-}" ]]; then opts+=("--gpu-mclock$index" "$MEMC"); fi
done
exec /usr/bin/stdbuf -oL -eL "$bin" --algorithm pearlhash --hashrate-report-interval 10 \
  --pool "$POOL" --wallet "$WALLET" --worker "$WORKER" --disable-cpu "${opts[@]}"
