# 系统与驱动

安装受支持的 Ubuntu Server 及该显卡对应的 NVIDIA 驱动。用 `ubuntu-drivers devices` 核对发行版推荐版本与内核模块类型。安装后重启，再运行 `nvidia-smi` 与 `uname -r`。

启用持久模式前确认驱动工作正常。若需要冻结已验证的驱动组合，可用 `apt-mark showhold` 检查锁定状态。安排维护窗口测试驱动与内核升级，保留可启动的前一版内核。
