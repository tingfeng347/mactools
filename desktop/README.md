# MacTools 桌面版

[English](README.en.md) · [命令行使用说明](../docs/USAGE.md)

SwiftUI 桌面端提供总览、实时监控、软件管理、应用卸载、系统清理、实用工具和设置。以下截图来自使用隔离演示数据的原生窗口。实际机型、软件和资源用量取自本机。

| 浅色 | 深色 |
| --- | --- |
| ![浅色总览](../docs/images/desktop/dashboard-light.png) | ![深色总览](../docs/images/desktop/dashboard-dark.png) |

## 下载与升级

下载 [通用版 DMG](https://github.com/tingfeng347/mactools/releases/latest)，将 MacTools 拖入「应用程序」，或运行 `brew install --cask tingfeng347/tap/mactools-gui`。已通过 Homebrew 安装的用户，请先退出应用，再运行 `brew update` 和 `brew upgrade --cask tingfeng347/tap/mactools-gui`。原生版使用新的应用标识，首次打开时可能需要重新选择偏好设置。

应用使用本地临时签名，尚未通过 Apple 公证，macOS 可能会阻止首次启动。请核对发布页上的 SHA-256 校验值，并参考 [Apple 的安全打开说明](https://support.apple.com/zh-cn/102445)。

## 在本机运行

运行需要 macOS 14 或更高版本。构建需要 Swift 6 工具链。软件管理和 Homebrew 清理需要安装 Homebrew。部分终端选择器需要 fzf。请从仓库根目录运行以下命令。

```bash
scripts/build_desktop.sh
open desktop/.build/MacTools.app
```

脚本以当前架构构建 Release 应用，复制同一版本的命令行模块、Mole 源码包和许可文件，并验证本地临时签名。它只更新 `desktop/.build/MacTools.app`，不会安装到应用程序目录，也不会替换已有的 `ma`。该应用未做公证。Release 版自带 Python，无需用户另行安装。首次构建下载 [CPython 3.12.16](https://github.com/astral-sh/python-build-standalone/releases/tag/20261110)，按架构校验 SHA-256 并缓存。调试构建和源码测试仍需本机 Python 3.9+。

用 ⌘, 打开设置，通过预览图选择跟随系统、浅色或深色，语言可跟随系统或指定简体中文、英文。页面与外观切换会响应 macOS 的“减少动态效果”。监控默认每 2 秒采样一次，可从菜单选常用间隔，也可用加减按钮在 0.5 到 60 秒之间按半秒调节。桌面偏好与命令行配置分开。按 ⌘1 到 ⌘7 依次切换总览、实时监控、软件管理、应用卸载、系统清理、实用工具和设置。在可搜索的页面用 ⌘F 打开搜索，用 ⌘R 刷新。窄窗口可以从左上角重新打开侧栏。

## 页面和操作

| 监控 | 应用卸载 |
| --- | --- |
| ![监控与进程列表](../docs/images/desktop/monitor-light.png) | ![卸载范围与确认](../docs/images/desktop/uninstall-light.png) |
| 系统清理 | 设置 |
| ![清理扫描](../docs/images/desktop/cleanup.png) | ![浅色中文设置](../docs/images/desktop/settings-zh.png) |

- **总览** 显示最近一分钟内的 CPU 负载趋势，以及当前 GPU、内存、网速和磁盘用量。初次采样缺少差值时显示短横线。底部提供软件更新、清理和实用工具快捷入口。
- **监控** 在 CPU、内存、磁盘和网络之间切换底部趋势图。磁盘与网络图标明当前设备。点击图表上方的设备名可手动切换，自动模式优先选择活跃的物理网卡和磁盘。切换时重新绘制对应设备的趋势。首次采样无法计算的进程 CPU 显示为短横线。进程表独立保留，支持暂停、按进程名、PID 或用户搜索、列排序和查看详情。仅在打开详情时读取命令行。发送退出或强制退出信号前会核对 PID 和启动时间。强制退出可能丢失未保存的工作。
- **卸载** 默认只检查本机应用本身，确认区在应用详情内。同名应用会显示所在目录。如果 Homebrew 套件包含多个应用，单应用卸载会停止，请从“软件管理 → 已安装”核对整个套件。开启“扫描残留”后检查外接卷、其他安装副本及应用数据，可展开分类逐项核对路径。个人数据默认不勾选。无法核验的软链接或不可读目录会单独列在“保留”中，可展开查看路径。可用项仍能预览，应用本体或已选文件无法通过核验时会中止，可展开“错误详情”并重试。确认前请保存工作，应用可能被强制退出。Homebrew 管理的应用交由对应 Homebrew 卸载，其他应用按原有引擎规则移至废纸篓。
- **清理** 默认显示常用缓存项目。开启“扩展扫描”可查看废纸篓、下载和沙盒等更多类别。切换范围会清空本页选择。扫描数字表示当前内容大小，实际回收量取决于工具和文件状态。扫描会区分未找到缓存、工具未安装、扫描失败和仅支持预览。可取消勾选失败项并重新预览，确认时会标明跳过的类别。容量可能重叠。执行前核对所选项目，详细输出按需展开，部分操作不可撤销。
- **软件管理** 在“更新”中点击行尾按钮可单独更新这一项。批量更新时勾选多个项目，或用“全选结果”选择当前搜索结果，最后点“更新所选”。切换搜索词会保留选择，提交前可用“查看已选”检查完整列表。切换页签或刷新会清空选择。“安装”支持搜索 Homebrew 目录、查看软件详情、单独安装和加入清单。窄窗口从详情返回时保留清单。“已安装”管理 Homebrew 包，其他本机应用可从“卸载”页管理。
- **实用工具** 选择文件夹查找大文件或内容相同的副本，点击“在访达中显示”定位文件。查找过程中可以取消，结果每页 100 项，支持复制路径和展开更多副本。点击“导出清单”可把本次已扫描的全部结果写入自选位置的 JSON 文件，包含完整路径。分享前请核对隐私信息。查找不会移动或删除文件。大文件默认从 100 MB 起算，可在结果页调整。下载大文件时可以开启“保持唤醒”，选择 15、30、60 或 120 分钟，切换页面后计时继续。点击“结束”或退出应用即可提前停止。安装和更新遇到问题时可以主动检查连接和软件列表，报告默认收起。

| 选择更新 | 搜索安装 |
| --- | --- |
| ![勾选软件](../docs/images/desktop/software-updates.png) | ![搜索软件](../docs/images/desktop/software-install.png) |

在搜索结果旁点击“安装”就会开始后台安装。点击名称可先查看详情或加入清单。多选时点击“安装所选”。卸载仍需确认。当前版本只显示可从 Homebrew 获取的更新。已安装的应用尽量使用本地图标，其他项目使用分类图标。Homebrew 可能同时处理依赖，较早完成的操作不会因后续失败而自动回滚。出错后请先刷新确认实际状态。

| 深色更新 | 窄窗口 |
| --- | --- |
| ![深色软件列表](../docs/images/desktop/software-dark.png) | ![紧凑软件列表](../docs/images/desktop/software-compact.png) |

| 实用工具 | 重复文件 |
| --- | --- |
| ![实用工具](../docs/images/desktop/tools-light.png) | ![查找重复文件](../docs/images/desktop/duplicates.png) |

终端可用 `ma files large 目录`、`ma files duplicates 目录` 和 `ma awake 30`。详见[查找文件与保持唤醒](../docs/USAGE.md#查找文件与保持唤醒)。

## 后台安装与更新

软件名和 Homebrew 包名都可以用来搜索已安装的软件。正在运行的 MacTools 本身不参与批量更新和卸载。点击“安装”或“更新”即提交任务，右上角显示进度。后台按提交顺序执行，每批开始前重新核对名称、来源和版本。已变化的批次会停止并显示原因，后续批次仍会继续。安装时只查询所选软件，已打开详情的版本会随任务一起核对。上游标记为 latest 的包没有固定版本。任务结束后逐项核验，右上角保留未读失败数。打开进度可查看已核验、未生效、失败、未执行和未能核验的项目，点击“复核并重试失败项”只重新提交失败或未生效的项目。

执行期间仍可选择其他软件安装或更新。全选更新会排除正在处理和等待中的项目。点击右上角可查看进度、取消未开始的批次或查看本次会话最近 10 批结果。可以切换页面或最小化，完成前请保持 MacTools 运行。卸载和清理需等后台任务结束。

![后台更新队列](../docs/images/desktop/update-queue.png)

安装和更新结果只在窗口右上角提醒，应用不申请系统通知权限。如果 macOS 提示 MacTools 想要管理其他应用，这是修改其他应用的系统授权。请按需决定是否允许。可在[系统设置 → 隐私与安全 → App 管理](https://support.apple.com/zh-cn/guide/mac-help/mchl211c911f/mac)中检查。检测到相关拒绝时，失败详情会提供直达入口。软件运行中、目录不可写和需要管理员密码的情况会分别提示，MacTools 不会自动提权。

![后台更新完成通知](../docs/images/desktop/update-notice.png)

## 确认和权限

两个扩展选项只在当前页面生效，离开后自动关闭。扩展扫描和实际操作可能触发 macOS 权限提示。基础扫描无需预先开启完全磁盘访问权限。

每个预览都由独立 Python 进程持有。关闭预览、离开页面或退出应用会取消未确认的计划。卸载会复核应用身份、归属和残留清单，清理仅执行已经复核的命令或计划对象。确认执行期间禁止重复提交和关闭窗口。桌面版不会打开终端，也不收集管理员密码。需要交互授权的清理项目仅在命令行提供。

卸载涉及退出选中的应用或调用访达时，macOS 可能会请求自动化权限。应用提供了[中英文用途说明](Resources/Info.plist)，用途字段见 [Apple 文档](https://developer.apple.com/documentation/bundleresources/information-property-list/nsappleeventsusagedescription)。拒绝授权或执行出错后，请先刷新并核对现状，再决定是否重试。

## 开发与验证

运行 `scripts/package_desktop.sh` 可在 `desktop/.build/` 生成通用版 DMG 及其 SHA-256 文件。脚本会构建两种架构的 Swift 可执行文件，分别校验 Python 运行时，再合并各原生模块。

```bash
scripts/test_macos.sh
scripts/build_desktop.sh debug
desktop/.build/MacTools.app/Contents/MacOS/MacTools --page dashboard --language zh --appearance light
```

[本机测试说明](../docs/USAGE.md#开发与验证)列出依赖和可选的 Release 检查。只测 Swift 可运行 `scripts/test_desktop.sh`。启动页可选 `dashboard`、`monitor`、`uninstall`、`clean`、`software`、`tools`、`settings`。传入语言或外观参数的预览不会覆盖个人偏好。仅 Debug 构建支持用 `MACTOOLS_TEST_BRIDGE` 指定绝对路径的测试替身。只使用可信的本地脚本。

[桥接入口](Bridge/mactools_desktop.py)通过独立文件描述符交换逐行 JSON。子命令的原始输出与请求管道隔离。[Swift 测试](Tests/MacToolsTests)和[桥接测试](../tests/test_desktop.py)覆盖选择、复核、取消、错误及只读采样。变更系统状态的验证遵循[仓库的隔离测试要求](../docs/SPEC.md)。
