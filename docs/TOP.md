# ma top / mato

状态：首版实现完成，本机短时验收通过；一小时稳定性和 Intel 实机验证待执行。任务基线：`b6d947a5c3eccc4938f321970b3439ae40c3429f`，开始时工作区干净。

## 用户要求与采用方案

用户要求增加 `mato`（全称 `ma top`），采用 btop 类似界面，持续监测 CPU、GPU、磁盘、网络、内存；支持进程搜索、结束进程、按内存大小过滤、切换主题。后补要求：“内存占用要少，界面要流畅”，已授权开始实现。

沿用 Python 3.9+ 标准库；curses 局部重绘，原生 Mach/libproc/IOKit/sysctl 采集，不逐进程启动命令。GPU 利用率优先直接读 IOKit；已安装 macmon 时，单个有界 JSON 采集流补充频率、功耗及温度。无指标显示不可用，不用 0 冒充。

采集线程只发布最新快照；界面输入不等待采集；历史最多 120 个点。默认每 2 秒采样，已保存的间隔优先，命令行 `--interval` 可覆盖。完整进程命令按搜索/详情需要缓存，进程消失后回收缓存；搜索缓存 5 秒过期，详情强制重读；命令缓存限制 4 MiB，长命令换行不缓存重叠后缀。使用 PID + 启动时间保持选择及核对结束目标；确认默认取消，普通/强制结束分别确认。系统权限不自动提升。

宽屏顶部并排显示 CPU 和 GPU，内存/磁盘/网络左栏，进程表右栏，底部快捷键；窄屏按 Tab 切换概览/进程。终端默认、深色、浅色、Nord、Gruvbox 主题。主题、布局和刷新间隔保存，搜索/过滤不保存。界面使用项目中英文设置。

## 验收与性能目标

- CLI：`ma top`/`mato` 等价，帮助、补全、脚本安装/卸载完整接入。
- 监控：各类资源可用，速率基于单调时间差；首个速率采样、缺失或重置的计数明确处理。网络选择具体网卡避免 VPN 重复统计。APFS 容量不按卷相加。
- 进程：名称/PID/命令搜索与内存上下限/用户过滤组合；排序保持选择；固定顺序不冻结值；目标已退出/身份变化/权限不足可见。
- 界面：宽/窄屏、无结果、采集失败、详情、确认、主题和退出恢复终端。
- 目标（非已测结果）：主进程及采集子进程合计 RSS ≤ 50 MiB，静置平均 CPU ≤ 单核 2%，通常按键反馈 ≤ 50 ms，连续 1 小时内存无持续增长。
- 测试边界：公开 CLI、采集快照/过滤/信号 API、伪终端真实交互。只结束本次测试创建的进程；不真实安装/卸载宿主软件。

## 任务

- [x] 原生采集与进程身份/信号操作
- [x] curses 界面、过滤、详情、主题、自适应
- [x] CLI、补全、安装/卸载、使用文档
- [x] 行为测试、真实终端检查、资源开销测量

## 数据来源

- 本机 Apple SDK：`libproc.h`、`sys/proc_info.h`、`mach/processor_info.h`、`mach/vm_statistics.h`、`net/if.h`、`net/if_var.h`、`sys/mount.h`；本机 IOKit 注册表 `PerformanceStatistics`/`Statistics`。
- [macmon](https://github.com/vladkens/macmon)：可选的 Apple Silicon JSON GPU 指标。

## 验证结果

当前默认配置的[60 秒测量](top-default-performance.json)使用 arm64、Python 3.9.6、
160×44 真实 curses 界面、终端主题和 2 秒间隔，关闭 macmon。期间同时运行了隔离回归测试。
RSS 峰值 22.52 MiB，平均 CPU 占单核 0.43%，5 次按键响应最大 0.86 ms。
此结果仅覆盖短时运行，未获得完整的一小时记录。

以下为调整默认间隔前的历史数据。本机 macOS 27.2 / Apple M5 / Python 3.9.6，真实 curses 160×44 界面、测试时每秒采样、原生 GPU，连续测量 60 秒（启动后预热 2 秒）。

| 指标 | 实测 |
|---|---|
| 主进程与采集子进程合计 RSS | 23.86–24.34 MiB |
| 平均 CPU，占一个核心 | 1.62% |
| 5 次按键到帮助弹窗输出 | 2.80–4.67 ms |
| 本次采集子进程 | 0 个 |

见[原始测量 JSON](top-performance.json)。60 秒首尾 RSS 从 23.86 到 24.34 MiB，不能据此断言一小时无增长。

运行 `python3 scripts/benchmark_top.py --seconds 60 --no-macmon --output /tmp/mato-benchmark.json` 可测量当前版本。脚本使用独立配置目录和 Nord 主题，采样间隔随版本默认值变化，当前为 2 秒。一小时测试可改用 `--seconds 3600`。

- Python 3.9.6 全仓库 305 项测试通过；最终受影响监控测试 25 项通过。Python 3.14.10 的监控测试 25 项通过。覆盖真实 macOS 采集、CPU 单核负载、exec 参数变化、身份核对、TERM/KILL、搜索/过滤/主题、窗口缩放、终端恢复、长命令内存及采集唤醒。
- 宽屏 160×44、窄屏 80×24，主题选择弹窗已实际操作并查看；终端截图转图仅用于布局检查，不用于证明终端真实配色。
- 两个独立审查视角发现并修复长命令缓存增长、长采样间隔未唤醒、exec 后命令缓存陈旧，以及 Intel `getmntinfo$INODE64` ABI 选择。修复有针对性回归。
- macmon 本机未安装；其 JSON 流与退出回收用专用替身验证，真实 GPU 频率/功耗/温度未验证。macmon 采样间隔为启动时的设置，界面 `+/-` 改变原生采样间隔。
- Intel ABI 依据本机 Apple SDK 核对；本机未做 Intel 实测，远端 Intel/Python 3.9 和 Apple Silicon/Python 3.13 结果见仓库 macOS CI。磁盘/GPU 无可读硬件计数时面板显示不可用。
- 未执行一小时稳定性测试，未将其列为通过。脚本安装/卸载在临时目录的生命周期测试通过，已通过本地脚本安装，并验证安装后的 kitty 终端输出与刷新设置。


## 使用

仓库目录运行 `./bin/mato` 或 `./bin/ma top`。例如：

```bash
./bin/mato --theme nord
./bin/mato --sort memory --min-memory 500MiB
./bin/mato --search chrome --min-memory 200MiB --max-memory 2GiB
./bin/mato --interface en0 --disk disk0
./bin/mato --json --samples 2
```

`/` 搜索；`f` 内存/用户过滤；`m/c/p/a` 内存/CPU/PID/名称排序，重复反向；方向键选择，PgUp/PgDn 翻页；`Enter` 详情，详情用方向键滚动完整命令；`Space` 固定顺序、继续更新数值；`k` 发送 SIGTERM，`K` 发送 SIGKILL，均只在确认框按 `y` 后执行。`t` 主题；`Tab` 窄屏切换页面；`n` 网卡，`d` 物理磁盘，`v` 容量卷；`-/+` 缩短/延长采样间隔（每次 100 ms）；`?` 帮助，`q` 退出。支持鼠标选行；滚轮事件取决于终端/ncurses 支持。

内存大小参数以 1024 为进制，`500M`、`500MB`、`500MiB` 均为 500 MiB。上下限含边界，和搜索、用户条件取交集。搜索按完整输入做不区分大小写的子串匹配。权限限制的完整命令不可搜索，仍能按 PID 和名称搜索。

进程内存为 RSS，包含共享驻留页，不表示结束后必然释放同等大小。系统“已用”为总量减空闲页和非活跃页，与活动监视器的应用内存/压力口径不同。CPU 总占用为 0–100%，进程 CPU 以单核 100% 计，可超过 100%。首次速率样本为 `--`；计数回退或设备新出现时重新建立基线。

磁盘容量按所选挂载卷展示，不累加 APFS 共享容量；读写速度按标题中的物理磁盘展示，容量卷和物理磁盘分别由 `v/d` 选择。网络只展示标题中的单个网卡，累计流量为该网卡系统计数，不叠加 VPN 与底层链路。历史保留 120 个采样点，默认 2 秒时约为 4 分钟。

交互正常退出后保存主题、采样间隔、窄屏页面到项目配置目录的 `top.json`；搜索/过滤不保存。JSON 模式不保存设置。未安装 macmon 时原生 GPU 利用率仍可使用；`--no-macmon` 禁用可选采集器。

### 默认主题配色

在支持 256 色的终端中，`terminal` 主题保留终端原有的文字和背景色，使用四种受中国传统色启发的近似色。宽屏面板和窄屏摘要沿用同一套颜色。

| 色调 | 用途 |
| --- | --- |
| 玉绿 | CPU、各核心负载和进程 CPU 条 |
| 丁香紫 | GPU 利用率和趋势 |
| 杏黄 | 内存、Swap 和进程 RSS |
| 天青蓝 | 磁盘、网络和快捷键 |

选中行用深青底和浅色字。按 `c` 或 `m` 排序时，对应表头与指标同色。未选中行中，CPU 达到 20% 或 RSS 达到 512 MiB 时会突出显示数值。宽屏单核 CPU 条在 100% 时填满，数值列保留超过 100% 的读数。GPU 平均值和峰值只统计当前图中的有效样本。

基础色终端使用系统色，单色终端用反显标记选中行。浅色背景可按 `t` 预览 `light` 主题。具体色号见 [theme_pairs](../bin/mactools_top_ui.py)。

## Homebrew 发布接入

源码安装器已包含 `mato` 和三个监控模块。[Homebrew 公式补丁](homebrew-top.patch)面向本分支的公开 CLI，基于 [tap 的 fb43002](https://github.com/tingfeng347/homebrew-tap/blob/fb43002b16f1849a60d9f022e476d41faa4da07d/Formula/mactools.rb)。此公式指向的 [v0.1.20](https://github.com/tingfeng347/mactools/blob/v0.1.20/bin/mactools_packages.py) 还提供桌面端所需的 `--list-json` 和 `--pick`，本分支没有这两个接口。发布前需合并桌面端兼容改动、保留对应的行为测试，更新版本包 URL 和校验值，再运行公式测试。单独应用补丁不会更新源码包。

## 2026-11-08 kitty 刷新修复与控件

用户反馈：界面重复数字、残影；希望右上角像 btop 一样调节刷新间隔，并按信息含义丰富颜色。

最小复现在原生 `TERM=xterm-kitty` 的 PTY 中直接运行 curses 绘制长横线/图表：本机 Apple ncurses 6.0（20150808）的 REP 字符重复能力将 U+2501 截断为控制字节 0x01、U+2582 截断为无效 UTF-8 字节 0x82，再发送重复指令。结果会重复上一数字、丢失边框、出现替代字符。此前 tmux 检查使用的终端描述没有触发这条路径。

修复：仅当老版本 ncurses（6.0 及更早）与 `xterm-kitty` 组合时，在本进程 curses 会话中使用兼容的 `xterm-256color` 终端描述；退出恢复原环境，不修改 kitty 或 shell 配置。现代 ncurses 与其他终端保留原终端类型。回归直接验证 kitty 类型的真实 PTY 字节流，覆盖连续刷新、Unicode 图表/边框，原错误测试修复前失败、修复后通过。另用终端模拟器解析输出，检查宽/窄屏标题位置和完整边框。GUI 抓图工具不允许访问 kitty，未将这些检查描述为真实 GUI 截图验收。

右上角 `[-] 2 s [+]` 可点击；`-` 缩短、`+` 延长采样间隔，每次 100 ms。点击间隔或按 `i` 可直接输入 500–60000 ms，Enter 应用，Esc 取消；修改立即唤醒采集，正常退出后保存。用键盘、鼠标调整及精确输入/无效输入的真实 PTY 测试验证。

修复后以 `TERM=xterm-kitty` 真实 PTY、160×44、1 秒采样，测量 30 秒：RSS 24.09–24.38 MiB，CPU 平均占单核 0.70%，5 次按键反馈最大 0.85 ms。[本轮原始数据](top-refresh-performance.json)。这是短时性能证据，一小时验证仍未完成。

### macOS CI 终端描述兼容

提交 `c005436` 的 [macOS CI](https://github.com/tingfeng347/mactools/actions/runs/42438956988) 中，Intel/Python 3.9 通过，Apple Silicon/Python 3.13 的两个 kitty PTY 测试因 `setupterm: could not find terminal` 失败。原兼容分支只处理老版本 ncurses，新版在缺少 `xterm-kitty` 描述时仍会启动失败。

现在新版 ncurses 先检查 kitty 描述能否加载，缺失时在当前 curses 会话使用 `xterm-256color`；描述可用时保留 kitty，退出时恢复原 `TERM`。回归测试用终端查找替身覆盖新版描述缺失、描述可用与普通 xterm 三种情形；真实 PTY 测试继续验证绘制与交互。
