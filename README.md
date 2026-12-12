# PICO Smartype+

让 PICO Smartype 键盘的触控板在 macOS 上支持指针、点击、滚动和多指手势。

> 这是一个面向 PICO Smartype 硬件的 macOS 菜单栏应用，不是 PICO 官方软件。

## 功能

- 单指移动指针。
- 实体按压、轻触点击、双指右键。
- 双指连续滚动和可中断的惯性滚动。
- 三指、四指滑动的可配置快捷键。
- 四指捏合，用于调度中心和显示桌面等系统操作。
- 退出时自动将 PICO 触控板交还给 macOS 的原生鼠标驱动。
- 菜单栏内显示版本号，并可手动检查 GitHub 上的最新稳定版本。

## 兼容性

- macOS 14 或更高版本。
- 已针对 PICO Smartype 键盘验证；开发和真机验收使用 macOS 26.5.2。
- 应用显示名称为 **PICO Smartype+**。为兼容已安装版本，当前 bundle ID 暂保留为 `com.ryanzhao.smartypegestures`。

## 安装和权限

从 [Releases](../../releases) 下载最新版 `PICO-Smartype-Plus-*-macOS.zip`，解压后将 `PICO Smartype+.app` 放入“应用程序”。

首次启动后，在“系统设置 → 隐私与安全性”中为应用打开：

1. “输入监控”
2. “辅助功能”

应用只在已获得两项权限且检测到 PICO Smartype 后接管触点。若更新后 macOS 显示权限未生效，请从这两项列表移除旧条目，再重新添加当前的 `PICO Smartype+.app`。

## 使用

启动后从菜单栏键盘图标打开设置。应用默认启用手势；可在菜单中配置三指、四指滑动、四指捏合、滚动方向、轻触点击、指针灵敏度和滚动速度。

选择“关于 PICO Smartype+…”可查看当前版本、仓库地址和 MIT 许可证。“检查更新…”只会查询 GitHub 的最新稳定 Release；如有更新，应用会打开下载页面，由你手动下载、核验和安装。

退出应用时，PICO 会短暂断开并自动重新连接。这是必要的恢复步骤：PICO 在应用读取其 Feature Report 8 后会从原生鼠标报告切换为触点报告。重连会让设备重新发布原生鼠标接口，从而把移动、点击和双指滚动交回 macOS。

如果自动恢复失败，请在“系统设置 → 蓝牙”中手动断开并重新连接 PICO Smartype，或开合键盘让它重新连接。

## 构建

本项目不依赖第三方包。需要安装 Xcode Command Line Tools：

```sh
xcode-select --install
./Scripts/test.sh
./Scripts/build.sh
```

构建结果位于：

```text
dist/PICO-Smartype-Plus-0.2.18-macOS.zip
dist/SHA256SUMS.txt
```

压缩包内包含 `PICO Smartype+.app`。发布包使用 ad-hoc 签名，便于本地验证和开源构建，但不包含 Apple Developer ID 公证。下载后请检查 `SHA256SUMS.txt`，并按 macOS 的提示完成首次打开。

## 为什么退出时会打开蓝牙设置

我们测试过 `IOBluetoothDevice.closeConnection()`、`blueutil` 以及 CoreBluetooth 的断连路径。前两者对该 BLE 设备不会真正断开；CoreBluetooth 的有效断连接口需要 `com.apple.bluetooth.system` 私有 entitlement，第三方应用无法合法获得。

因此，当前可靠方案是通过“辅助功能”自动操作 macOS 的蓝牙设置，只断开对应的 PICO Smartype，再等待它自动重连。这个方案会短暂显示系统蓝牙设置页面，并依赖 macOS 设置界面的可访问性结构；重大 macOS 更新后应重新验证。

## 隐私与安全

- 除非用户点击“检查更新…”，否则不联网，也不上传触控板数据。
- 手动检查更新时，仅向 GitHub 的公开 Release API 发送包含应用版本的请求；不发送设备标识、触控板数据或遥测数据。
- 只匹配 PICO Smartype 的 HID 接口。
- “输入监控”用于读取 PICO 触点；“辅助功能”用于发送配置的系统快捷键，以及在退出时恢复蓝牙连接。
- 默认测试不访问真实硬件，也不会写入 PICO。

漏洞报告请参阅 [SECURITY.md](SECURITY.md)。

## 贡献

欢迎提交 Issue 和 Pull Request。提交前请运行：

```sh
./Scripts/test.sh
```

详细约定见 [CONTRIBUTING.md](CONTRIBUTING.md)。

## 许可证

本项目采用 [MIT License](LICENSE)。
