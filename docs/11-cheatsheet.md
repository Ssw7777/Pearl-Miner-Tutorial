# 本机命令速查

```sh
nvidia-smi -L
nvidia-smi --query-gpu=pci.bus_id,clocks.sm,temperature.gpu,fan.speed,power.draw --format=csv
systemctl is-active pearl-miner pearl-pm
systemctl list-timers 'pearl-*'
run=$(systemctl show pearl-miner -p InvocationID --value)
journalctl -b "_SYSTEMD_INVOCATION_ID=$run" -n 80 --no-pager
journalctl -k -b --no-pager | grep -i 'NVRM: Xid'
```

分享诊断结果前，删除本机标识、地址、钱包、凭据和能还原设备清单或产出的日志行。
