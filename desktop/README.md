# MacTools 桌面版

[English](README.en.md) · [命令行使用说明](../docs/USAGE.md)

SwiftUI 桌面端提供总览、实时监控、应用卸载和系统清理四个核心页面。下图来自原生窗口，使用隔离的演示数据。实际机型、软件、用量和网络速率取自本机。

| 浅色 | 深色 |
| --- | --- |
| ![浅色总览](../docs/images/desktop/dashboard-light.png) | ![深色总览](../docs/images/desktop/dashboard-dark.png) |

## 在本机运行

运行需要 macOS 14 或更高版本。构建需要 Swift 6 工具链。软件管理和 Homebrew 清理需要安装 Homebrew。部分终端选择器需要 fzf。请从仓库根目录运行以下命令。

```bash
scripts/build_desktop.sh
open desktop/.build/MacTools.app
```

脚本以当前架构构建 Release 应用，复制同一版本的命令行模块、Mole 源码包和许可文件，并验证本地临时签名。它只更新 `desktop/.build/MacTools.app`，不会安装到应用程序目录，也不会替换已有的 `ma`。该应用未做公证。Release 版自带 Python，无需用户另行安装。首次构建下载 [CPython 3.12.16](https://github.com/astral-sh/python-build-standalone/releases/tag/20261110)，按架构校验 SHA-256 并缓存。调试构建和源码测试仍需本机 Python 3.9+。

用 ⌘, 打开设置，通过预览图选择跟随系统、浅色或深色，语言可跟随系统或指定简体中文、英文。页面与外观切换会响应 macOS 的“减少动态效果”。监控默认每 2 秒采样一次，可从菜单选常用间隔，也可用加减按钮在 0.5 到 60 秒之间按半秒调节。桌面偏好与命令行配置分开。按 ⌘1 到 ⌘7 依次切换总览、实时监控、软件管理、应用卸载、系统清理、工具和设置。在可搜索的页面用 ⌘F 打开搜索，用 ⌘R 刷新。窄窗口可以从左上角重新打开侧栏。

## 页面和操作

| 监控 | 应用卸载 |
| --- | --- |
| ![监控与进程列表](../docs/images/desktop/monitor-light.png) | ![应用与残留选择](../docs/images/desktop/uninstall-light.png) |
| 系统清理 | 设置 |
| ![清理扫描](../docs/images/desktop/cleanup.png) | ![浅色中文设置](../docs/images/desktop/settings-zh.png) |

- **总览** 显示最近一分钟内的 CPU 负载趋势，以及当前 GPU、内存、网速和磁盘用量。初次采样缺少差值时显示短横线。底部快捷操作展示当前会话最近一次查询、扫描和诊断的结果。
- **监控** 在 CPU、内存、磁盘和网络之间切换底部趋势图。磁盘与网络显示采样器汇总的读写和传输速率。进程表独立保留，支持暂停、按进程名、PID 或用户搜索、列排序和查看详情。仅在打开详情时读取命令行。发送退出或强制退出信号前会核对 PID 和启动时间。强制退出可能丢失未保存的工作。
- **卸载** 默认只检查本机应用本体。开启“扫描残留”后检查外接卷、其他安装副本及应用数据，可展开分类逐项核对路径。个人数据默认不勾选。无法核验的软链接或不可读目录会单独列在“保留”中，可展开查看路径。可用项仍能预览，应用本体或已选文件无法通过核验时会中止，可展开“错误详情”并重试。确认前请保存工作，应用可能被强制退出。Homebrew 管理的应用交由对应 Homebrew 卸载，其他应用按原有引擎规则移至废纸篓。
- **清理** 默认显示常用缓存项目。开启“扩展扫描”可查看废纸篓、下载和沙盒等更多类别。切换范围会清空本页选择。扫描数字表示当前内容大小，实际回收量取决于工具和文件状态。无法可靠估算的项目不报容量。执行前需再次查看计划并确认，部分操作不可撤销。
- **软件管理** 在“更新”中点击行尾按钮可单独更新这一项。批量更新时勾选多个项目，或用“全选结果”选择当前搜索结果，最后点“更新所选”。切换搜索词会保留选择，提交前可用“查看已选”检查完整列表。切换页签或刷新会清空选择。“安装”支持搜索 Homebrew 目录、查看软件详情、单独安装和加入清单。窄窗口从详情返回时保留清单。“已安装”管理 Homebrew 包，其他本机应用可从“卸载”页管理。
- **工具** 可诊断 Homebrew、缓存和网络。优先展示待处理问题，也可展开详细报告。AI 工具、镜像和优化保留在“高级工具”下，打开前会明确询问。可在工具页查看使用指南。

| 选择更新 | 搜索安装 |
| --- | --- |
| ![勾选软件](../docs/images/desktop/software-updates.png) | ![搜索软件](../docs/images/desktop/software-install.png) |

安装和卸载在窗口内展示清单并再次确认。更新按钮直接提交后台任务。操作前核对名称、来源及可用版本信息。当前版本只显示可从 Homebrew 读取的更新。已安装的应用尽量使用本地图标，其他项目使用分类图标。Homebrew 可能同时处理依赖，分组执行时已完成的操作不会自动回滚。出现错误后应先刷新确认实际状态。

| 深色更新 | 窄窗口 |
| --- | --- |
| ![深色软件列表](../docs/images/desktop/software-dark.png) | ![紧凑软件列表](../docs/images/desktop/software-compact.png) |

[查看分组诊断结果示例](../docs/images/desktop/tools-light.png)

## 后台更新

点击行尾“更新”立即提交这一项，点击“更新所选”提交整批。更新不再弹出确认窗口。后台会按提交顺序执行，每批开始前重新核对名称、来源和版本。已变化的批次会停止并显示原因，后续批次仍会继续。

更新期间仍可点击其他软件旁的“更新”，或勾选多项后点击“更新所选”。已提交的项目会显示“排队中”或“更新中”。全选会排除正在处理和等待中的项目。右上角显示进度，点击可查看清单、移出未开始的批次或查看本次会话最近 10 批结果。可以切换页面或最小化，更新期间请保持 MacTools 运行。安装、卸载和清理操作需等队列结束。

![后台更新队列](../docs/images/desktop/update-queue.png)

更新结果只在窗口右上角提醒，应用不申请系统通知权限。如果 macOS 提示 MacTools 想要管理其他应用，这是修改其他应用的系统授权。请按需决定是否允许。可在[系统设置 → 隐私与安全 → App 管理](https://support.apple.com/zh-cn/guide/mac-help/mchl211c911f/mac)中检查。检测到相关拒绝时，失败详情会提供直达入口。软件运行中、目录不可写和需要管理员密码的情况会分别提示，MacTools 不会自动提权。

![后台更新完成通知](../docs/images/desktop/update-notice.png)

## 确认和权限

两个扩展选项只在当前页面生效，离开后自动关闭。扩展扫描和实际操作可能触发 macOS 权限提示。基础扫描无需预先开启完全磁盘访问权限。

每个预览都由独立 Python 进程持有。关闭预览、离开页面或退出应用会取消未确认的计划。卸载会复核应用身份、归属和残留清单，清理仅执行已经复核的命令或计划对象。确认执行期间禁止重复提交和关闭窗口。需要交互授权的项目可在终端重新选择和确认，桌面端不会接收管理员密码。

卸载涉及退出选中的应用或调用访达时，macOS 可能会请求自动化权限。应用提供了[中英文用途说明](Resources/Info.plist)，用途字段见 [Apple 文档](https://developer.apple.com/documentation/bundleresources/information-property-list/nsappleeventsusagedescription)。拒绝授权或执行出错后，请先刷新并核对现状，再决定是否重试。

## 开发与验证

```bash
scripts/test_desktop.sh
python3 -m unittest discover -s tests -v
scripts/build_desktop.sh debug
desktop/.build/MacTools.app/Contents/MacOS/MacTools --page dashboard --language zh --appearance light
```

完整命令行测试还需要 fzf 和 fish。启动页可选 `dashboard`、`monitor`、`uninstall`、`clean`、`software`、`tools`、`settings`。传入语言或外观参数的预览不会覆盖个人偏好。仅 Debug 构建支持用 `MACTOOLS_TEST_BRIDGE` 指定绝对路径的测试替身，替身模式会禁用真实终端入口。只使用可信的本地脚本。

[桥接入口](Bridge/mactools_desktop.py)通过独立文件描述符交换逐行 JSON。子命令的原始输出与请求管道隔离。[Swift 测试](Tests/MacToolsTests)和[桥接测试](../tests/test_desktop.py)覆盖选择、复核、取消、错误及只读采样。变更系统状态的验证遵循[仓库的隔离测试要求](../docs/SPEC.md)。
