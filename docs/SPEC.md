# mactools 功能与开发规格

入口 ma，缩写 maci/macr/macu/macd/macc/maco/macm/maca/mato。maci = ma install。
Python 3.9+ 标准库，启动器兼容系统 Bash 3.2；支持 Intel 和 Apple Silicon 的 brew 路径。
包源为 Homebrew formula/cask，--brew 是 --formula 别名，不保留无效 apt/snap/flatpak 参数。
执行包管理器时不使用 sudo；默认不自动刷新索引，update --refresh-index 才显式 brew update。
只读/预览命令不修改包、缓存清理目标或镜像配置；--yes 仅跳过本工具确认。
卸载和清理不使用 --zap。macr 单独预览个人数据，专门的数据清理类别按需选择。网络查询有超时，失败明确非零退出。
清理扩展复用 third_party/mole 源码（GPL-3.0），按菜单类别运行；管理员操作仅在已预览并确认执行后按需授权，检查类项目不自动删除。
project-artifacts 经预览确认可删除至少闲置 7 天且通过项目保护检查的项目依赖及构建产物。
Mole 清理与卸载只能处理当前计划已预览的目标；新目标或身份变化的目标跳过。规则与归属见 docs/MOLE.md。
镜像配置为专属 shell 片段，用户 source 后生效；备份、并发测速、回滚与精确恢复，不修改用户 shell 配置。
AI 工具管理识别 macOS 原生/Homebrew/npm/pnpm/Bun 来源，保留多副本和登录数据。
Homebrew 安装由 formula 管理；脚本安装/卸载默认 ~/.local/bin，支持 BIN_DIR/--bin-dir，完整暂存校验后部署，无需 sudo。

## 可选桌面端

SwiftUI 应用以 macOS 14 为最低运行版本，构建入口为 `scripts/build_desktop.sh`。桌面设置由应用单独保存。默认 2 秒采集一次，首轮无差值的速率显示为不可用。命令行安装、升级及卸载范围不变。

安装和更新通过应用内后台任务依次执行，点击即提交。每次执行前复核软件名称、来源和版本，排队时允许继续选择其他软件。卸载和清理需单独确认。每个预览由独立的 Python 进程持有，界面只能确认当前会话的项目。应用卸载在详情页内确认，按需扫描和选择残留。个人资料默认不勾选。清理展示所选分类，详细输出默认收起。关闭预览或离开页面不会执行未确认的操作。桌面版不启动终端，不接受管理员密码。

实用工具在用户选定文件夹后开始查找，文件结果可在访达中定位。桌面版和命令行共用只读扫描逻辑。保持唤醒仅阻止闲置导致的系统休眠，计时结束、手动结束或退出时释放。

在本机 Mac 上运行 `scripts/test_macos.sh` 检查 Bash 语法并执行 Python 和 Swift 测试。可加 `--release` 验证应用包、内置命令和签名。真实监控允许只读采样，卸载、清理、结束进程及授权交互使用临时夹具。详见[桌面版文档](../desktop/README.md)。

## 卸载残留

应用卸载先扫描并展示应用本体与残留。执行前由用户选择，或通过参数明确指定：

- `--clean-leftovers`：确认后清理预览中的残留。
- `--keep-leftovers`：只卸载应用，保留所有残留。
- 交互模式未指定时询问；默认保留。
- `--yes` 只跳过确认，不会替用户清理残留；脚本需要清理时必须显式传入 `--clean-leftovers`。
- `--with-data`（别名 `--app-data`）预选更多个人数据，与 `--keep-leftovers`、`--keep-data` 互斥。
- `--keep-data` 保留个人偏好与支持数据，仍可清理普通缓存、日志。

交互预览默认勾选与应用或专属扩展标识精确匹配的数据。有可选残留时自动进入 fzf 菜单，缓存、日志和个人数据均可按路径调整，空选保留全部残留，Esc 取消卸载，保存后须重新展示计划并确认。识别出的浏览器资料与共享组容器等不自动勾选。无人值守清理个人数据要求同时指定 `--with-data --yes --clean-leftovers`。移到废纸篓按应用父目录写入权限判断授权需求。

残留菜单按路径显示普通文件总大小，跨搜索结果汇总当前选择。`Ctrl+D` 清空所有勾选，`Ctrl+L` 只选缓存和日志，`Ctrl+P` 只选个人数据，`Ctrl+R` 恢复初始选择。未预选的路径也须在打开菜单前记录身份，无法核验的路径不允许勾选。卸载后只读复查本次扫描到的用户残留路径，结果和选择不一致或无法核实时列明路径，返回非零状态。

## 清理与安装保护

自动清理须指定一个完整类别 ID，交互模式以用户明确选择为准。孤立的自动化浏览器进程单列为 `orphan-browsers`。清理前核对预览目标身份，执行失败返回非零状态。

脚本安装按 `.mactools-install.json` 核对目录、文件身份和摘要。覆盖冲突需显式传入 `--replace-existing`。卸载仅移除清单内可验证的受管文件。管道安装从下载源获取文件。

## 缓存刷新

`--list` 和 `--dry-run` 实时查询名称目录，不更新缓存。合并应用以唯一匹配的绝对路径为依据。安装或升级后用 `brew list --versions` 核实版本，查询失败或同名来源不明确时让相关快照失效。

maci、macu、macr 的列表快照只用于缩短首次显示时间。安装、卸载、更新实际执行后原地更新相关 selector 快照：
从卸载选择器中删除本次卸载的行，把本次安装/升级的版本写入对应行，其他行与原时间戳保持不变，下次打开继续命中缓存。
快照已过期、损坏或无法安全更新时才删除该文件并回退到实时读取；`--refresh-index` 成功刷新 Homebrew 索引后整体失效。缓存从不授权修改软件。
应用卸载（含 `--apps`）按应用 ID 更新本机应用快照，并按实际归属的 Homebrew 路径及 cask token 更新包快照，不依赖当前选中的 Homebrew。
卸载后的软件仍可出现在 `maci` 的可安装目录中，但版本显示为未安装、不带已安装勾号。
`macr` 识别 Homebrew 应用归属时，同时支持 `brew list --cask` 的普通路径输出与带文件数的显示格式；Caskroom 中的应用符号链接按解析后的真实路径匹配，卸载由归属的 Homebrew 执行以清除安装记录。

## 开发契约

包选择器的名称列填充宽度最多 40 个终端字符，避免宽窗口中名称与版本相距过远；保留完整名称用于搜索。
名称、已安装版本及可更新版本的表头与内容统一左对齐；绿色勾号紧跟版本号，末列不填充空格，更新列表仍对齐可更新版本。
包选择器的右侧详情面板占宽度 30%；不足 30 字符时才移到底部显示。

bin/ma -> python3 bin/mactools.py。mactools.py 设置 MACTOOLS_LANG 并按功能导入模块。
包功能模块 bin/mactools_packages.py: main(argv)，argv 包含 action install/remove/update。
本机应用模块 bin/mactools_apps.py: installed_apps/resolve_apps/AppUninstallPlan，复用 Mole 卸载源码。
macr 默认将黄色 app 排在 Homebrew cask/formula 前，明确类型选项可限制来源。cask artifact 的绝对 app target 与已发现应用路径完全一致时，只保留 app 行（支持残留选择），隐藏对应 cask 行，并把该 token 作为 app 行的灰色搜索别名保留，输入 cask 名仍可命中；仅名称相同但路径不同或归属有歧义时不去重。
本机工具模块 `bin/mactools_tools.py` 提供 `ma files large`、`ma files duplicates` 和 `ma awake`，不依赖 Homebrew。
维护模块 bin/mactools_system.py: main(argv)，argv 包含 action doctor/clean。
优化模块 bin/mactools_optimize.py: main(argv)，argv 不包含 optimize；复用 Mole 19 项任务，先预览、确认后仅运行所选任务。
镜像模块 bin/mactools_mirror.py: main(argv)，argv 不包含 mirror。
AI 模块 bin/mactools_ai.py: main(argv)，argv 不包含 ai。
运行时 bin/mactools_runtime.py 提供 brew_path()/brew_env()/cache_dir()/config_dir()/state_dir()。
main 返回退出状态整数；入口统一捕获 OSError/ValueError/TimeoutExpired/KeyboardInterrupt。
每个功能模块只修改自身范围及独有测试文件；禁止真实安装/卸载机器软件或切源。

## 实时资源监控

`ma top` / `mato` 由 `mactools_top.py` 调度，`mactools_top_native.py` 采集，`mactools_top_ui.py` 绘制。具体行为、指标口径和性能证据维护在 [TOP.md](TOP.md)。使用 Python 标准库，macmon 为可选外部采集器；不自动安装依赖或提升权限。
