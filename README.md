# 千问输入法 Windows 首次语音输入延迟修复

> 现象：按下右 Alt 后语音浮窗立刻出现，但 Windows 麦克风图标要等 1～2 秒才亮，甚至完全不亮，导致开头的话丢失。只要麦克风图标还亮着、紧接着再次按右 Alt，就很快。

在实测机器上，最终解决方案是：

1. 把 Realtek 音频的两个空闲超时改为 **`FF FF FF FF`**，阻止麦克风空闲后进入 D3 低功耗；这是**重启后仍生效**的关键。
2. 关闭内置麦克风的 Windows 系统音效链（`PKEY_AudioEndpoint_Disable_SysFx=1`）。
3. 安装适用于本机的官方音频驱动组件更新。

**不需要重装千问输入法，也不需要修改千问的快捷键或安装虚拟麦克风。**

## 相关驱动版本

- Realtek High Definition Audio `6.0.10016.1`

其他 Realtek 机器可能使用不同驱动版本、不同 class 实例编号，或没有相同问题。脚本会查找当前活动的 `Realtek High Definition Audio` 实例，而不是写死 `0002`。

## 根因：不是快捷键，是麦克风录音流冷启动

实测发现：

- 右 Alt 到千问语音输入栏出现约 **0～40 ms**，快捷键和浮窗不慢。
- 慢的是“真正打开麦克风录音流”。Windows 隐私麦克风图标只有在应用开始采音时才亮，所以它出现得晚，浮窗却不能说明已经能录。
- Realtek 音频设备的注册表 `PowerSettings` 里：
  - `ConservationIdleTime = 0a 00 00 00`（10 秒）
  - `PerformanceIdleTime = 0a 00 00 00`（10 秒）
  - `IdlePowerState = 03 00 00 00`（D3）
- 设备的 INF 本来声明两个 idle timeout 为 `00 00 00 00`，但实际被驱动/服务写成了 10 秒。设备空闲后进入 D3；下一次采音需要唤醒音频链路，首次就慢或失败。
- 如果把两个超时设为 `0`，当次启动内有效，但**重启后又被写回 10 秒**。
- 改为 `FF FF FF FF` 后，经历了一次**真实重启**，值仍保持；设备保持 D0，重启后的第一次语音输入立即采音成功。

这不是“某个进程占用右 Alt”。重装千问无效，因为问题位于 Windows/Realtek 麦克风电源路径。

证据与完整时间线见 [docs/diagnosis-and-evidence.md](docs/diagnosis-and-evidence.md)。

## 快速使用

### 0. 准备

- 建议先创建一个 Windows 还原点。
- 下面的命令在仓库根目录的**管理员 PowerShell** 中运行。
- 脚本默认只读取/修改本机音频注册表和当前默认采集端点，不联网、不录麦克风、不收集数据。
- 修改前备份保存在仓库的 `backups/` 下（已加入 `.gitignore`）。

### 1. 先更新官方音频驱动（建议）

在 Windows 更新 → 高级选项 → 可选更新 → 驱动程序更新，或电脑厂商提供的更新工具中，安装适用于本机的官方音频驱动更新。

**只安装 Windows 更新或电脑厂商提供的音频驱动**，不要为了这个问题下载来路不明的“通用 Realtek 驱动”。本仓库不记录测试机器的其它硬件、系统版本、软件版本或其它组件版本。

### 2. 修正 Realtek 空闲超时

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\apply-realtek-idle-fix.ps1
```

默认写入 `FF FF FF FF`。脚本会查找 `DriverDesc = Realtek High Definition Audio` 的 class 实例，导出备份并回读验证。

如果机器上有多个 Realtek 实例，先看 `scripts\verify-mic-optimization.ps1` 的输出，再用 `-ClassInstance 0002` 明确指定。

### 3. 关闭内置麦克风的系统音效

先确认 **设置 → 系统 → 声音 → 输入** 的默认输入是内置 Realtek 麦克风，然后：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\disable-mic-effects.ps1
```

该脚本通过 Core Audio 属性存储设置当前默认采集端点的 `PKEY_AudioEndpoint_Disable_SysFx=1`。若提示访问被拒绝，请在管理员 PowerShell 中运行。

### 4. 重启并验证

从开始菜单点**重启**（不是“关机”）。重启后：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\verify-mic-optimization.ps1
```

应看到：

- `ConservationIdleTime = ff ff ff ff`
- `PerformanceIdleTime = ff ff ff ff`
- `Default capture endpoint: Disable_SysFx: present, value=1`
- 空闲一段时间后 Realtek 设备仍为 `D0 (active)`

然后做一次重启后的**第一次**右 Alt 语音输入：Windows 麦克风图标应立即出现，文字应完整，开头不丢。

## 为什么是 `FF FF FF FF`，不是微软文档里的 0？

微软 PortCls 文档说明两个 idle timeout 为 `0` 表示禁用空闲计时；这套 Realtek 驱动的 INF 也写了 `0`。但在实测机器上：

| 写入值 | 当次启动 | 重启后 |
|---|---|---|
| `00 00 00 00` | 设备保持 D0，首次采音正常 | 被写回 `0a 00 00 00`，问题复发 |
| `ff ff ff ff` | 设备保持 D0，首次采音正常 | **值保持；首次采音直接成功** |

`FFFFFFFF` 相当于极长的等待时间，是让 Realtek 不再自动空闲断电的变通做法；`IdlePowerState` 保持 `03`。如果未来驱动更新后又把值改回 10 秒，重新运行第 2 步并重启即可。

## 回滚

恢复 Realtek 原来的空闲超时（参考机器的原值为 10 秒）并重新启用麦克风系统音效：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\restore-mic-optimization.ps1
```

如原值不是 10 秒，先查看 `backups\realtek-idle-*\before.json`，再传入 `-IdleTimeoutSeconds <秒数>`。驱动组件可在设备管理器 → 对应设备 → 属性 → 驱动程序 → 回退驱动程序；是否可回退取决于 Windows 是否保留旧驱动包。

## 仓库内容

| 文件 | 作用 |
|---|---|
| [`scripts/apply-realtek-idle-fix.ps1`](scripts/apply-realtek-idle-fix.ps1) | 备份后写入 Realtek 空闲超时（默认 Extended = `FF FF FF FF`） |
| [`scripts/disable-mic-effects.ps1`](scripts/disable-mic-effects.ps1) | 关闭/重新启用默认采集端点的系统音效 |
| [`scripts/verify-mic-optimization.ps1`](scripts/verify-mic-optimization.ps1) | 只读检查驱动、超时、音效、电源状态、待重启标记 |
| [`scripts/restore-mic-optimization.ps1`](scripts/restore-mic-optimization.ps1) | 回滚空闲超时并重新启用音效 |
| [`lib/MicFxInterop.cs`](lib/MicFxInterop.cs) | Core Audio `IPropertyStore` 互操作辅助 |
| [`docs/diagnosis-and-evidence.md`](docs/diagnosis-and-evidence.md) | 诊断过程、对照实验与重启验证的脱敏记录 |

仓库**不安装**常驻后台程序或计划任务；最终修复只依赖 Realtek 的两个空闲超时值、麦克风音效开关和官方驱动。

## 注意事项与限制

- 这是针对 Realtek 音频链路的一组可逆配置，不是通用“所有电脑麦克风慢”的保证。
- 修改 `HKLM` 需要管理员权限；请保留 `backups/`，以便驱动更新或日后需要时回滚。
- 更新驱动后 Windows 可能重建采集端点 GUID，所以应在驱动更新之后运行关闭系统音效的脚本。
- 如果你的默认输入不是内置 Realtek 麦克风，或使用的是 USB/蓝牙麦克风，这套方案不适用。
- 如果 `FFFFFFFF` 在你的 Realtek 版本上也被写回，或者 D0 已保持但首次采音仍失败，请附上 `verify-mic-optimization.ps1` 的输出和 `pnputil /enum-drivers` 中 Realtek 驱动版本开 issue。

## 参考

- Microsoft Learn：[Audio Device Class Inactivity Timer Implementation](https://learn.microsoft.com/en-us/windows-hardware/drivers/audio/audio-device-class-inactivity-timer-implementation)
- Microsoft Learn：[PoRegisterDeviceForIdleDetection](https://learn.microsoft.com/en-us/windows-hardware/drivers/ddi/wdm/nf-wdm-poregisterdeviceforidledetection)

## License

[MIT](LICENSE)
