# Disable Face-Down Auto Sleep

一个面向 Android 的 KernelSU / Magisk 模块，用于关闭系统自带的“屏幕朝下自动息屏”逻辑。

模块在开机完成后以 root 执行：

```sh
cmd power set-face-down-detector false
```

这条命令只修改当前开机周期内的电源服务运行状态，不修改 `settings`、`DeviceConfig` 或系统分区文件。重启后模块会自动重新应用；移除模块并重启即可恢复系统默认行为。

## 适用范围

- 主要验证环境：realme RMX5200，Android 17，KernelSU。
- 模块适用于提供 `cmd power set-face-down-detector` 接口的 Android 系统。
- 如果你的系统没有这个命令，或厂商替换了电源层实现，模块会在日志中记录失败，不会修改其他系统配置。
- Magisk 也可以直接安装同一个 ZIP。

## 结论摘要

屏幕朝下自动息屏来自 Android 框架的电源模块，不是摄像头、眼睛检测、环境光传感器或 ColorOS 的注意力检测。

关键类是：

```text
com.android.server.power.FaceDownDetector
```

它位于系统文件：

```text
/system/framework/services.jar!/classes3.dex
```

设备的加速度传感器向 `FaceDownDetector` 提供数据。检测器确认手机稳定朝下并满足时间和用户交互条件后，通过回调通知 `PowerManagerService`，随后进入朝下状态对应的屏幕超时计算路径。

## 研究分析流程

下面记录的是这套机制在设备上的确认过程。整个过程只读分析系统和读取运行状态，没有修改系统分区。

### 1. 从症状定位到电源服务

首先确认现象与普通“屏幕超时时间”设置无关：即使系统设置中的息屏时间较长，手机朝下放置一段时间后仍会提前息屏。这组迹象把范围缩小到：

- 电源管理服务；
- 加速度传感器及其姿态判断；
- 厂商额外叠加的电源策略。

在 root shell 中读取电源服务运行状态：

```sh
dumpsys power
```

其中可以直接看到与朝下检测有关的状态字段：

```text
mEnabledOverride=false
mActive=false
mFaceDown=false
```

同时查看电源服务暴露的命令接口：

```sh
cmd power help
```

可以找到与 `face-down` 相关的控制命令，特别是：

```sh
cmd power set-face-down-detector <true|false>
```

### 2. 解包并分析系统框架代码

把 `/system/framework/services.jar` 解包，取出其中的 `classes3.dex`，再使用 DEX 反汇编工具导出类和方法的字节码，例如 `dexdump`、`baksmali` 或同类只读分析工具。

重点查看：

```text
com.android.server.power.FaceDownDetector
```

以及：

```text
com.android.server.power.PowerManagerService
```

分析 `FaceDownDetector` 中的字段、构造参数、传感器回调、状态更新逻辑，以及 `PowerManagerService` 中接收 `onFlip(...)` 回调后的处理路径。

### 3. 核对实际注册的传感器

读取传感器服务状态：

```sh
dumpsys sensorservice
```

确认 `FaceDownDetector` 注册的是设备上的加速度传感器。本机实际使用的传感器信息为：

```text
icm456xx Accelerometer Non-wakeup
type = android.sensor.accelerometer (type 1)
```

运行时可以看到监听参数：

```text
samplingPeriod = 200000 us      # 约 5 Hz
batchingPeriod = 2000000 us     # 最长约 2 秒批量上报
```

因此物理姿态已经朝下后，系统真正收到并处理数据的时间还可能再晚约 2 秒。

### 4. 用运行时状态做前后验证

在恢复功能时观察：

```text
mEnabledOverride=true
mActive=true
mFaceDown=true
```

在执行关闭命令后再次读取：

```sh
cmd power set-face-down-detector false
```

应当看到：

```text
mEnabledOverride=false
mActive=false
mFaceDown=false
```

这证明命令确实作用到了 `FaceDownDetector` 的开关，而不是只改了一个与行为无关的设置项。

## 完整触发链路

整体调用链可以概括为：

```text
加速度传感器
→ FaceDownDetector.onSensorChanged()
→ 计算平稳程度和朝下持续时间
→ faceDownDetected()
→ PowerManagerService.onFlip(true)
→ 进入朝下状态对应的电源超时计算
→ 屏幕进入息屏流程
```

### 1. 功能必须处于开启状态

检测器内部字段：

```text
mEnabledOverride=true
```

还要求系统策略允许该功能，包括：

- `DeviceConfig` 命名空间 `attention_manager_service` 中的 `enable_flip_to_screen_off` 为 `true`；
- 对应的系统资源配置值为 `true`。

只有在 `mEnabledOverride=false` 时，`isEnabled()` 才会直接返回关闭，绕过后续系统策略判断。

### 2. 屏幕必须处于点亮和可交互状态

`updateActiveState()` 会根据屏幕状态、功能开关和最近交互时间计算 `mActive`：

```text
mInteractive=true
mIsEnabled=true
最近不是用户交互后的 60 秒冷却期
```

三者同时满足时，`mActive=true`，检测器才注册加速度传感器监听。屏幕熄灭、功能关闭或处于冷却期时，检测器会注销监听，不再处理传感器数据。

### 3. 最近 60 秒内不能有用户交互

检测器使用以下默认参数：

```text
DEFAULT_INTERACTION_BACKOFF = 60000 ms
DEFAULT_TIME_THRESHOLD_MILLIS = 1000 ms
DEFAULT_ACCELERATION_THRESHOLD = 0.2
DEFAULT_Z_ACCELERATION_THRESHOLD = -9.5
```

如果最近一次结果类型是 `USER_INTERACTION`，并且距离该次交互不足 60 秒，`updateActiveState()` 会判定当前处于交互冷却期，令 `mActive=false`。

这也是“触摸一下手机后，短时间内不会再自动息屏”的原因。

### 4. 水平方向不能有明显运动

`onSensorChanged()` 会读取 X、Y、Z 三个轴的数据。水平运动量使用：

```text
x * x + y * y
```

并送入指数移动平均（EMA）平滑窗口。当前水平加速度 EMA 与上一次记录值相比，变化绝对值超过 `0.2` 时，会被视为发生了一次明显运动，并更新最近运动时间。

如果最近 1 秒内仍有明显水平运动，检测器不会认为手机已经稳定放下。

### 5. 手机必须稳定朝下

Z 轴数据同样经过 EMA 平滑。初始朝下判定阈值为：

```text
z < -9.5 m/s²
```

已经进入朝下状态后，为避免轻微抖动导致状态反复，使用更宽松的迟滞阈值：

```text
z < -8.5 m/s²
```

朝下状态需要持续超过约 1 秒，才会被判定为 `faceDownForPeriod`。

### 6. 满足条件后触发电源回调

当以下条件同时成立时：

- 最近 1 秒没有明显水平移动；
- Z 轴平滑值低于朝下阈值；
- 朝下状态已经持续超过约 1 秒；
- 当前尚未标记为 `mFaceDown=true`；

`FaceDownDetector` 会调用 `faceDownDetected()`，记录翻转时间，将 `mFaceDown` 置为 `true`，并通过 `mOnFlip.accept(true)` 通知 `PowerManagerService`。

`PowerManagerService.onFlip(true)` 随后更新朝下状态，并进入朝下状态对应的有效屏幕超时计算。具体多久进入息屏还会受当前屏幕状态、剩余超时和系统电源策略影响，所以它不是“放下去 1 秒立即熄灭”的固定秒数。

反过来，拿起、触摸、翻转或出现明显移动时，检测器会调用退出路径，将 `mFaceDown` 置回 `false`，并记录一次用户交互。

## 为什么“看着它”反而不容易息屏

这并不表示设备通过摄像头检测到了注视。真正的原因是“看手机”通常伴随以下动作：

- 拿起手机；
- 触摸屏幕；
- 移动手机；
- 翻转手机；
- 点亮或操作屏幕。

这些动作会触发系统用户交互事件。`FaceDownDetector.userActivity()` 收到事件后，如果当时处于朝下状态，会退出朝下状态并记录 `USER_INTERACTION`，同时进入 60 秒冷却期，注销传感器监听。

因此会出现这种主观感受：

- 你盯着它、操作它时，它不断被打断，所以不容易息屏；
- 你一不留神、放下不动后，60 秒冷却结束，传感器重新开始监听；
- 手机保持朝下超过约 1 秒，再叠加传感器约最多 2 秒的批量上报延迟，就可能触发朝下自动息屏。

所以这并不是“量子力学式的观测效应”，而是用户交互重置了检测状态和冷却计时。

## 关闭方案的原理

### 直接命令

```sh
cmd power set-face-down-detector false
```

这条命令通过电源服务的 Binder 接口设置 `FaceDownDetector` 的运行状态，最终使 `mEnabledOverride=false`。

关闭后，`isEnabled()` 直接返回 `false`；`updateActiveState()` 因此令 `mActive=false`；检测器注销加速度传感器监听；即使系统后续产生传感器事件，`onSensorChanged()` 也会因为功能未启用而提前返回。

这不是通过修改系统设置页的普通息屏时间来实现的，也不会覆盖用户的 `settings` 或 `DeviceConfig`。它直接关闭朝下检测器这一层，因此无论普通息屏时间设置为多少，这条朝下自动息屏路径都不会再被触发。

### 开机后自动应用

模块的 `service.sh` 在 `sys.boot_completed=1` 后开始执行命令。考虑到电源服务可能尚未就绪，脚本最多重试 30 次：

```sh
cmd power set-face-down-detector false
```

每次执行后都会检查：

```sh
dumpsys power | grep -q 'mEnabledOverride=false'
```

检查成功后把结果写入模块日志：

```text
/data/adb/modules/disable_face_down_autosleep/face_down.log
```

### 恢复默认行为

不重启时，可以临时恢复：

```sh
cmd power set-face-down-detector true
```

恢复后，`mEnabledOverride=true`，是否真正运行朝下检测还会重新受到系统策略、屏幕状态和 60 秒用户交互冷却期的约束。

长期恢复方式是在 KernelSU 或 Magisk 管理器中删除模块并重启。模块本身不修改系统文件；删除模块并重启后，系统回到默认策略。

## 复现原始功能

如果想验证系统原本的触发行为，可以先恢复检测器：

```sh
cmd power set-face-down-detector true
```

然后按以下步骤复现：

1. 确认屏幕处于点亮、可交互状态。
2. 放下手机前不要在最近 60 秒内触摸或移动它。
3. 将手机屏幕朝下平稳放在桌面上。
4. 保持不动，不要拿起、触摸或翻转手机。
5. 等待超过 60 秒冷却期，并让朝下姿态持续超过约 1 秒。
6. 再计入传感器最长约 2 秒的批量上报延迟。

可用以下命令查看状态：

```sh
dumpsys power | grep -E 'mEnabledOverride|mActive=|mFaceDown='
```

正常复现时应看到：

```text
mEnabledOverride=true
mActive=true
mFaceDown=true
```

如果在朝下状态下触摸或拿起手机，通常会看到 `mFaceDown=false`，并暂时回到 60 秒交互冷却期。这也是“刚看一眼就不睡”的直接原因。

## 安装与验证

### KernelSU

1. 从 [Releases](../../releases/latest) 下载 `DisableFaceDownAutoSleep-v1.0.zip`。
2. 在 KernelSU 管理器中安装模块。
3. 重启设备。

### Magisk

Magisk 也可以直接安装同一个 ZIP。安装后重启设备。

### 验证

重启完成后，在 root shell 中运行：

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

### 不重启立即测试

如果不想先重启，可以在 root shell 中直接执行：

```sh
cmd power set-face-down-detector false
```

再运行上面的 `dumpsys power` 命令确认 `mEnabledOverride=false`。这个操作只影响当前开机周期。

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
