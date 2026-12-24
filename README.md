# Disable Face-Down Auto Sleep

一个面向 Android 的 KernelSU / Magisk 模块，用于关闭系统自带的“屏幕朝下自动息屏”逻辑。

这个模块在开机完成后执行：

```sh
cmd power set-face-down-detector false
```

它不会修改 `settings`、`DeviceConfig` 或系统分区文件；设置只在当前开机周期内生效。重启后模块脚本会重新应用，移除模块并重启即可恢复系统默认行为。

## 功能说明

Android 的 `FaceDownDetector` 会根据加速度传感器判断设备是否朝下，并通过 `PowerManagerService` 调整息屏超时。常见触发条件包括：

- 屏幕处于点亮和交互状态；
- 朝下姿态持续超过约 1 秒；
- 最近 60 秒内没有用户触摸或移动等交互；
- 水平方向没有明显运动。

模块通过关闭 `FaceDownDetector` 的统一开关，避免这套逻辑触发。

## 安装

### KernelSU

1. 从 [Releases](../../releases/latest) 下载 `DisableFaceDownAutoSleep-v1.0.zip`。
2. 在 KernelSU 管理器中安装模块。
3. 重启设备。

### Magisk

Magisk 也可以直接安装同一个 ZIP。安装后重启设备。

## 验证

设备重启完成后，在 root shell 中执行：

```sh
dumpsys power | grep -E 'mEnabledOverride|mActive=|mFaceDown='
```

应看到类似下面的结果：

```text
mFaceDown=false
mActive=false
mEnabledOverride=false
```

也可以查看模块日志：

```sh
tail -n 20 /data/adb/modules/disable_face_down_autosleep/face_down.log
```

正常时日志会包含：

```text
face-down detector disabled
```

## 立即测试

如果不想先重启，可以在 root shell 中直接执行：

```sh
cmd power set-face-down-detector false
```

再运行上面的 `dumpsys power` 命令确认 `mEnabledOverride=false`。

恢复系统默认行为：

```sh
cmd power set-face-down-detector true
```

## 恢复与卸载

在 KernelSU 或 Magisk 管理器中删除本模块，然后重启即可。

也可以在 root shell 中临时恢复：

```sh
cmd power set-face-down-detector true
```

## 兼容性与边界

- 主要验证环境：realme RMX5200，Android 17，KernelSU。
- 该逻辑依赖 Android 系统 `PowerManagerService` 的 `cmd power set-face-down-detector` 接口。
- 如果你的系统没有这个命令或使用了不同的厂商实现，脚本会在日志里报告失败。
- 模块不会重启设备，也不会修改系统应用或系统分区。

## 文件结构

```text
module.prop
service.sh
META-INF/com/google/android/updater-script
META-INF/com/google/android/update-binary
README.md
```

## License

本项目采用 MIT License。
