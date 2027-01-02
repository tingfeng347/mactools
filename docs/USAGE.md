# mactools 使用说明

本文档收录安装细节、完整命令、清理范围与各功能说明。快速开始见 [README](../README.md)。

## 安装与卸载

| 安装方式 | 判断 | 卸载 |
|---|---|---|
| Homebrew | `brew list --versions mactools` 有版本输出 | `brew uninstall mactools` |
| 脚本 | `command -v ma` 指向 `~/.local/bin/ma` | 在源码目录运行 `bash uninstall.sh` |

### Homebrew 安装与卸载

桌面版使用独立的 [Homebrew Cask](https://github.com/tingfeng347/homebrew-tap/blob/main/Casks/mactools-gui.rb)，需要 macOS 14 或更高版本。安装用 `brew install --cask tingfeng347/tap/mactools-gui`，升级用 `brew upgrade --cask tingfeng347/tap/mactools-gui`。下方公式提供 `ma` 和快捷命令。

推荐使用 Homebrew 安装，自动配置 Python 与 fzf 依赖：

```bash
brew install tingfeng347/tap/mactools
```

也可以先添加软件源，再安装：

```bash
brew tap tingfeng347/tap
brew install mactools
```

升级或卸载：

```bash
brew update
brew upgrade mactools
brew uninstall mactools
```

`brew uninstall mactools` 会移除命令、共享模块和补全。缓存默认保留，如需清理可手动执行：

```bash
rm -rf "${XDG_CACHE_HOME:-$HOME/Library/Caches}/mactools"
```

如果不再使用该软件源，可执行 `brew untap tingfeng347/tap`。

软件源：[tingfeng347/homebrew-tap](https://github.com/tingfeng347/homebrew-tap)。

### 脚本安装

克隆项目并安装：

```bash
git clone https://github.com/tingfeng347/mactools.git
cd mactools
brew install python fzf       # 已安装时可跳过
bash install.sh
```

已有 Homebrew、Python 3.9+ 和 fzf 时，也可以一行安装：

```bash
curl -fsSL https://raw.githubusercontent.com/tingfeng347/mactools/main/install.sh | bash
```

脚本安装默认部署到 `~/.local/bin`，不需要 sudo。如果该目录不在 PATH 中，在当前终端执行，并按需添加到自己的 `~/.zshrc`：

```bash
export PATH="$HOME/.local/bin:$PATH"
```

也可以由安装脚本显式安装依赖，或指定安装目录：

```bash
bash install.sh --install-deps
bash install.sh --bin-dir "$HOME/bin"
bash install.sh --dry-run
```

依赖 Homebrew 需自行按 [官方说明](https://brew.sh)安装。安装器会完整暂存并检查全部文件，再部署入口与共享模块；部署写入失败会尝试恢复旧文件。源码目录中也可以直接使用 `./bin/ma` 或 `./bin/maci`。

安装脚本的独立下载模式按 GitHub Raw、jsDelivr 顺序尝试，完整下载并检查后再部署。下载地址可以用 `MACTOOLS_DOWNLOAD_BASES` 指定（空格分隔）。

请保留安装目录下的 `.mactools-install.json`。升级前先运行 `bash install.sh --dry-run` 查看冲突，核对并备份未托管或已修改的文件后再按需使用 `--replace-existing`。管道安装始终下载安装文件。旧版没有清单时，同名文件也会触发冲突。安装和卸载期间会锁定目标目录。卸载核对文件身份和内容摘要，保留修改过或被替换的文件，缺少清单时保留所有入口。

### 脚本卸载

```bash
bash uninstall.sh --dry-run
bash uninstall.sh
bash uninstall.sh --purge-cache
bash uninstall.sh --bin-dir "$HOME/bin"
```

如果 `brew uninstall mactools` 提示未安装但 `ma` 仍可运行，说明当前是脚本安装。先运行 `command -v ma` 确认路径，再在源码目录执行 `bash uninstall.sh`。未保留源码目录时可直接执行：

```bash
curl -fsSL https://raw.githubusercontent.com/tingfeng347/mactools/main/uninstall.sh | bash
```

卸载只删除 mactools 自己的入口和模块；保留应用、依赖、AI 登录与会话、语言设置、镜像片段和镜像备份。`--purge-cache` 只额外移除已知的 mactools 缓存文件。未识别的文件会保留。若缓存路径为相对路径、符号链接或与配置、状态目录重叠，脚本会跳过清缓存并给出提示。

## 界面演示

搜索与多选安装：白色软件名、右对齐版本，绿色 `✓` 标记已安装。蓝色类型表示 Homebrew 官方源，紫色表示第三方 tap。`Tab` 多选，`Ctrl+A` 全选，`Ctrl+/` 展开详情。

![maci 搜索 fish，显示已安装版本和软件详情](images/install-status.png)

<details>
<summary>更多界面：应用卸载、空间清理与系统优化</summary>

**应用卸载 `macr`**：本机应用使用黄色 `app` 标识并置顶；按 Enter 后扫描残留，自动进入残留多选菜单，最后确认卸载。

![macr 搜索 Google Chrome，展示本机应用及卸载详情](images/remove-color.png)

**空间清理 `macc`**：选择 Homebrew 缓存、无用依赖、构建产物与应用缓存，右侧查看影响范围。

![macc 多选清理界面，展示名称、范围和详情](images/clean-color.png)

**系统优化 `maco`**：选择 DNS、系统缓存与服务等 19 项任务，预览权限与影响后执行。

![maco 系统优化界面，展示任务与所需权限](images/optimize-color.png)

</details>

<details>
<summary>完整命令和快捷入口</summary>

![ma 彩色帮助界面，展示功能及对应缩写](images/commands-color.png)

</details>

## 完整命令与缩写

| 功能 | 完整命令 | 缩写 |
|---|---|---|
| 搜索并安装软件 | `ma install` | `maci` |
| 卸载软件、应用及其残留 | `ma remove` | `macr` |
| 查看并更新软件 | `ma update` | `macu` |
| 环境、缓存和连通性检查 | `ma doctor` | `macd` |
| 预览并清理空间 | `ma clean` | `macc` |
| 查找大文件或重复文件 | `ma files large 目录` / `ma files duplicates 目录` | — |
| 保持 Mac 唤醒 30 分钟 | `ma awake 30` | — |
| 刷新缓存与服务、系统优化 | `ma optimize` | `maco` |
| 镜像源测速、切换和恢复 | `ma mirror` | `macm` |
| AI 编程工具管理 | `ma ai` | `maca` |
| 实时资源监控与进程管理 | `ma top` | `mato` |

```bash
ma --help
ma help mirror
ma update --help
ma --version
ma setup en                  # 保存英文设置
ma setup zh                  # 保存中文设置（默认）
```

`MACTOOLS_LANG=zh|en` 可临时覆盖保存的语言；配置默认位于 `~/.config/mactools`，遵循 `XDG_CONFIG_HOME`。

## 搜索、安装、卸载与更新

```bash
maci firefox                 # Formula + Cask 名称搜索，交互式选择
maci --formula wget          # 命令行工具；--brew 是 --formula 别名
maci --cask firefox          # macOS 应用
maci --formula --cask python # 可以组合来源
maci --exact wget            # 连续子串匹配；默认 fzf 模糊匹配
maci --list firefox          # 只列出匹配项，不进入交互
maci --refresh               # 重新获取名称目录

macr                        # 本机应用排在前面，随后是 Homebrew 软件
macr --apps                 # 只选择本机应用及残留
macr --apps --with-data      # 多选按名称匹配的数据，用 Tab 调整
macr --apps --keep-data      # 保留个人数据，仍可清理缓存和日志
macr --apps --clean-leftovers # 卸载应用并清理预览中的残留
macr --apps --keep-leftovers # 只卸载应用，明确保留预览中的残留
macr --cask firefox          # 仅 Homebrew cask
macr --dry-run firefox      # 选择后只显示卸载计划

macu                        # 新旧版本列表，多选更新
macu --formula
macu --list                 # 只读列出可更新软件
macu --dry-run              # 只预览选中的更新命令
macu --refresh-index        # 先确认并执行 brew update，再查看更新
```

安装、卸载、更新都会显示操作计划并确认；`--yes` 仅跳过 mactools 的确认，保留 Homebrew 自己的事务提示。它不会替你决定是否清理应用残留；脚本需要清理时请显式传入 `--clean-leftovers`。不会使用 `sudo brew`，卸载不传入 `--zap`。

安装界面展示来源、名称和已安装版本，预览区显示 Homebrew 软件详情。更新界面展示已安装版本和目标版本。搜索只匹配名称，来源、版本和安装状态不参与匹配。

界面将操作提示与列标题分行显示，软件类型显示为 `formula` / `cask`，本机应用显示为 `app`。宽终端在右侧展示详情，较窄终端将详情放到底部；预览字段遵循界面语言，软件名称和上游简介保留原文。

| 按键 | 操作 |
|---|---|
| `Tab` / `Shift+Tab` | 多选 / 反向多选 |
| `Ctrl+A` | 全选当前匹配项 |
| `Enter` | 进入操作计划与确认 |
| `Ctrl+R` | 刷新当前列表 |
| `Ctrl+E` | 切换连续子串 / 模糊匹配 |
| `Ctrl+/` | 显示 / 收起软件详情 |
| `Esc` | 退出并终止后台列表查询 |

`macr` 优先显示本机应用。仅当应用包的绝对路径能唯一确认所属 cask 时才合并。实时清单加载后，可按应用名、短 token 或带 tap 的完整名称搜索。`--apps` 可与 `--formula` 或 `--cask` 组合。安装前，`maci` 会跳过已确认的 App Store 重复项，查重失败时给出警告。

本机应用移到废纸篓，预览根据父目录写入权限判断是否需要授权。App Store 收据或 root 所有权本身不会触发提权。Homebrew 管理的应用由所属 Homebrew 卸载一次。预览会说明需要的权限及运行中的应用，确认后才执行。

**卸载时怎样清理个人数据**

1. 用 `macr --apps` 选择应用。预览分开显示已勾选和保留的数据。默认勾选精确匹配应用或其专属扩展标识的偏好、容器、Cookie 和网页存储等路径。仅按名称找到的目录默认保留。
2. 扫描到可选残留后，自动打开第二个 fzf 菜单。按应用名、类别或路径搜索，用 `Tab` 逐项勾选缓存、日志和个人数据。`Ctrl+A` 选中所有匹配项，`Ctrl+D` 清空全部勾选，包括被搜索隐藏的项。按 `Enter` 查看最终计划，确认后才执行。清空后继续只卸载应用，`Esc` 取消整个卸载。
3. `--with-data`（也可用 `--app-data`）会预选更多个人目录。已识别的浏览器资料、共享组容器等仍需手选。确认共享目录已无其他用途后再勾选。`--keep-data` 保留个人数据，`--keep-leftovers` 连缓存和日志也保留。

残留菜单显示每条路径的大小，顶部实时统计全部勾选项的数量和估算大小。估算按普通文件长度相加，不含应用本体。移到废纸篓不会立即释放空间。以下快捷键会清除搜索并重设整个列表的勾选。

| 快捷键 | 勾选范围 |
|---|---|
| `Ctrl+L` | 只选缓存和日志 |
| `Ctrl+P` | 只选全部可选个人数据，可能包括浏览器资料和共享目录。确认其他应用不再需要后再清理 |
| `Ctrl+R` | 恢复本次打开菜单时的默认勾选 |

如果一个 Homebrew cask 包含多个应用，按单个应用卸载会被阻止。要移除整个套件，请在 `macr --cask` 中选择这个包，核对成员后再确认。Homebrew 报错时会保留错误状态，不继续手动删除应用。

卸载后自动复查本次扫描的用户残留路径，统计已移除、按选择保留和需检查的项目。如果已选路径仍存在、未选路径消失或无法核实，命令会列出异常路径并返回非零状态，不会再次删除。复查不搜索新位置。交互菜单已用 fzf 0.75 和 0.76 验证，旧版如提示不支持按键动作，请先升级 fzf。

应用卸载不接受通过管道传入的确认答复。没有交互终端时，单用 `--yes` 保留所有残留。`--yes --clean-leftovers` 保留个人数据，要一并清理须再传 `--with-data`。可先加 `--dry-run` 核对同一组参数。清理范围限于预览列出的本地路径，不清除钥匙串凭据或云端账号。

`maci`、`macu`、`macr` 优先显示最近 24 小时内的列表快照，后台重新查询并动态替换列表；首次使用仍需加载数据。安装、卸载或更新执行后只就地更新本次涉及的行：卸载项从快照中移除，安装/升级项写入实际版本，其余缓存原样复用，因此下次打开仍然很快；只有快照损坏、过期或无法安全更新时才回退为重新读取实时状态。刷新期间可以继续搜索和多选，新版 fzf 会保留已选软件。提前按 Enter 时会等待后台核对完成，已卸载或不再需要更新的软件会跳过；缓存不会直接决定包变更。单独筛选 `--formula` / `--cask` 时也可复用完整列表缓存，实时查询只读取所需类型。切换详情会停止旧的预览查询，避免后台查询积压。名称目录缓存一小时，`Ctrl+R` 会强制刷新目录。缓存默认在 `~/Library/Caches/mactools`，遵循 `XDG_CACHE_HOME`。`--list` 始终读取实时状态，`--list` 与 `--dry-run` 不写工具缓存，也不执行包变更。

包查询默认每项超时 15 秒，可用 `--timeout 30` 调整。应用详情只读取基本信息；按 Enter 后才扫描残留，默认每个应用最多 120 秒，多选时累加，可用 `macr --scan-timeout 240` 调整。扫描超时会取消计划，不执行卸载。仅显式 `ma update --refresh-index` 会刷新 Homebrew 索引；它不能与 `--list` / `--dry-run` 组合。

Cask 的已安装版本优先采用应用自身的版本，无法读取时回退到 Homebrew 安装记录。详情分别列出当前版本、Homebrew 安装记录、Homebrew 可用版本和 tap 来源。应用自更新后，`macu` 会跳过能明确判定为相同或较旧的 Homebrew 版本；带构建号时也会核对构建号，无法可靠比较的格式继续沿用 Homebrew 的更新判断。这里的可用版本属于 Homebrew 渠道，可能落后于应用内更新。

## 查找文件与保持唤醒

```bash
ma files large ~/Downloads
ma files large ~/Downloads --min-size 500MB --limit 20
ma files duplicates ~/Pictures
ma files duplicates ~/Pictures --min-size 1MB --json
ma awake 30
```

[文件查找](../bin/mactools_tools.py)与桌面版共用扫描逻辑。请明确指定一个文件夹，查找过程中不会移动或删除文件。大文件默认从 100 MB 起算。重复文件按内容比较，文件名不同也能找出副本，空文件不计入。副本合计按文件逻辑大小计算，实际可释放空间可能不同。

`--min-size` 支持正整数字节数和 B、KB、MB、GB、TB，按十进制换算。默认按大小显示前 100 项，`--limit` 可设为 1 到 500。每组重复文件最多列出 20 条路径，同时显示整组数量。扫描跳过隐藏项、常见应用和文档包、软链接、标记为未下载的云端占位文件及其他卷，同一文件的硬链接只算一次。目录过大或层级过深时会注明结果不完整，可以选择其中的子文件夹重新查找。

`ma awake` 默认 30 分钟，可设为 1 到 1440 分钟。按 Ctrl+C 可提前结束。它仅防止 Mac 因闲置自动休眠，屏幕仍可关闭。合盖或手动休眠可能中断下载。这些命令无需 Homebrew。

## 诊断与清理

```bash
macd
macd --offline               # 仅本地检查
macd --formula --timeout 5

macc                         # 多选清理入口，先预览再确认
macc --list                  # 只列出清理入口
macc --dry-run               # 预览，不删除文件
macc --cask --dry-run
macc --dev                   # 仅开发工具和构建缓存
macc npm-cache --dry-run     # 只预览 npm 下载缓存
macc autoremove              # 预览并确认移除 Homebrew 无用依赖
macc brew-cache --dry-run    # 预览 Homebrew 深度缓存清理
macc browser-cache --dry-run # 预览 Mole 浏览器缓存规则
macc ai-cache               # AI 工具旧版本和缓存，先预览再确认
macc project-artifacts --dry-run # 闲置项目依赖与构建产物
```

诊断按 `OK` / `WARN` / `FAIL` / `SKIP` 输出依赖、架构、Homebrew 前缀、Xcode Command Line Tools、包列表、缓存年龄与联网结果，并显示耗时。`FAIL` 返回非零状态；缺失的可选工具记为 `SKIP`，Homebrew 自身的建议记为 `WARN`。

清理支持以下项目，确认后执行所选项：

| 项目 ID | 清理范围 |
| --- | --- |
| `formula-cache` / `cask-cache` | 已安装软件的旧版本与 Homebrew 可清理缓存 |
| `autoremove` | Homebrew 判定已不再需要的 Formula 依赖 |
| `brew-cache` | Homebrew 全局深度清理：`cleanup --prune=all --scrub`；仍保留已安装软件的下载缓存 |
| `pip-cache` | pip HTTP 和 wheel 缓存 |
| `npm-cache` | npm 包下载缓存 |
| `pnpm-store` | pnpm store 中无引用的包 |
| `uv-cache` | uv 无引用缓存及缓存环境 |
| `go-cache` | Go 构建缓存，保留模块下载 |
| `ccache` | C/C++ 编译缓存，保留配置 |
| `xcode-derived` | 默认 `~/Library/Developer/Xcode/DerivedData` 构建缓存，保留 Archives 和设备数据 |
| `user-cache` / `app-cache` | 用户 Library 缓存、日志与应用沙盒缓存 |
| `browser-cache` | 浏览器网页、代码和图形缓存 |
| `cloud-cache` / `office-cache` | 云盘及 Office / WPS 可再生缓存 |
| `app-tools` / `vm-cache` / `app-logs` | 常用软件缓存、虚拟化缓存及应用日志；保留虚拟磁盘 |
| `rust-cache` / `jvm-cache` / `frontend-cache` / `ruby-cache` | Rust、Gradle、前端构建及 Ruby / Perl 缓存 |
| `cloud-cli-cache` / `build-tools-cache` / `language-cache` | 云 CLI、构建、CI、Shell 及其他语言工具缓存 |
| `ai-cache` / `editor-cache` | AI 工具旧版本和缓存、编辑器缓存与日志 |
| `orphan-browsers` | 单独处理孤立的 Playwright 浏览器进程。`ai-cache` 不发送进程信号。 |
| `xcode-extra` | 仅处理符合条件的 XCTest 测试设备，跳过系统文档缓存。 |
| `project-cache` | 项目可再生缓存，检查 Git 跟踪文件和嵌套仓库 |
| `project-artifacts` | 至少闲置 7 天、通过活动与内容检查的项目依赖和构建目录 |
| `installers` | 用户目录中的 DMG、PKG、ISO、XIP 等安装包；ZIP 仅识别含安装内容的压缩包 |
| `trash` / `saved-state` | 废纸篓、已关闭应用的窗口恢复状态 |
| `recent-items` / `finder-metadata` | 检查最近记录与 Finder 元数据，保留 Mole 强制保护的记录和 `.DS_Store` |
| `mail-downloads` / `incomplete-downloads` | 旧邮件下载副本、闲置的未完成下载 |
| `old-app-versions` / `orphan-app-data` / `orphan-services` | 应用旧版本、卸载残留及失效的系统服务注册 |
| `system-cache` / `group-cache` / `silicon-cache` | 系统旧缓存、共享容器及 Rosetta / Metal 缓存 |
| `device-firmware` / `failed-backups` | 旧设备固件下载、过期且非活动的未完成备份 |
| `mobile-cache` / `toolbox-cache` / `nix-garbage` | 无效模拟器与设备支持、Toolbox 旧版本、Nix 无引用存储 |
| `local-snapshots` / `system-updates` / `large-files` | 检查快照、更新暂存及大文件，不自动删除 |
| `periodic-maintenance` / `disk-verify` | 系统定期维护、磁盘文件系统检查；磁盘检查需 `MOLE_ENABLE_DISK_VERIFY=1` |

无人值守时请使用一个完整类别 ID，例如 `macc pip-cache --yes`。未明确选择时，空参数或模糊查询不能授权批量清理。缓存目录被替换后需要重新预览。执行失败会返回非零状态。

Homebrew 使用自己的 `--dry-run` 展示预览；开发缓存只查询目录并限时统计大小，不在预览时调用清理命令。显示的是当前缓存总量，并非预计回收量。缺失的可选工具显示 `SKIP`。再次安装或构建时可能重新生成缓存；清理 Xcode 前请停止构建。

`--formula` / `--cask` 仅保留对应 Homebrew 项目；`--dev` 仅保留开发相关项目，不依赖 Homebrew，不能与前两者合用。不使用 `--zap`；普通缓存类别保留应用个人数据、源代码和 Xcode Archives。废纸篓、邮件下载、最近使用记录、保存状态等独立类别会明确列出对应数据，请按需选择。`project-artifacts` 会列出符合规则的闲置 `node_modules`、`.venv`、`target`、`dist` 等目录，确认后删除；以后需要重新安装依赖或构建。

扩展清理直接复用 [Mole](https://github.com/tw93/Mole) 的源码，随 mactools 打包，无需另外安装 Mole。保留上游的白名单、进程、打开文件和路径保护，预览只扫描；执行时还核对预览记录中的目标身份，新出现或被替换的目标会跳过。菜单和确认仍由 mactools 提供，Mole 的详细诊断保留上游英文输出。系统缓存、失效服务等项目在确认后按需申请管理员权限，预览不申请权限。系统快照、系统更新暂存和大文件类别仅检查或列出建议，不自动删除；这与所复用的 Mole 版本一致。

自定义保护路径写入 `~/.config/mactools/mole/whitelist`（每行一个绝对路径，支持 `~`）。清理记录保存在 `~/Library/Logs/mactools/mole/`，与独立安装的 Mole 分开。预览也可能写入本工具的诊断记录及临时扫描文件，但不会删除清理目标。源码固定版本、接入范围与重建方法见 [Mole 接入说明](MOLE.md)。项目采用 [GPL-3.0](../LICENSE)，上游归属见 [NOTICE](../NOTICE.md)。

清理菜单直接打开，选择后才读取对应类型的软件列表；预览只查询当前项目，单独选择 `autoremove` 时无需读取软件列表。执行前生成实时清理计划。

清理界面与 `maci` 保持一致：顶部搜索、对齐的类型/名称/范围列表，右侧展示清理说明和预览。`Ctrl+/` 收起或展开详情，`Ctrl+A` 全选；重复的“尚未安装最新版”提示在详情中合并显示，执行前仍展示完整计划并确认。

## 系统优化

```bash
maco                              # 选择优化任务，先预览再确认
ma optimize --list                # 列出任务，不扫描系统
maco cache-refresh --dry-run      # 预览 QuickLook 和图标缓存刷新
maco network-optimization         # 检查 VPN 后刷新 DNS 缓存
maco sqlite-vacuum --dry-run      # 预览数据库整理，保留运行中应用保护
```

复用 Mole 的 19 项优化任务，无需另外安装 `mo`。列表沿用 `maci` 的搜索、多选与详情布局，按需选择，不在打开界面时执行优化。`--dry-run` 只预览；确认后只运行所选任务，必要时申请管理员权限。非交互环境默认只预览，自动执行需显式 `--yes`。

| 任务 | 操作与影响 |
| --- | --- |
| `cache-refresh` / `saved-state-cleanup` | 刷新 QuickLook、图标缓存；清理超过 30 天的应用保存状态 |
| `fix-broken-configs` / `shared-file-list-repair` | 检查并修复损坏偏好与可修复的 Finder 共享列表，保留最近文件数据 |
| `network-optimization` / `network-stack-optimize` | DNS、路由与 ARP 刷新；网络可能短暂重连，保留 VPN 检查 |
| `sqlite-vacuum` | 整理已退出应用的可用数据库，跳过受保护的 Mail 索引 |
| `prevent-network-dsstore` / `legacy-overrides-audit` | 调整网络与外接卷的 Finder 偏好；检查旧优化工具遗留的隐藏设置 |
| `disk-permissions-repair` | 按上游检测修复用户目录权限 |
| `spotlight-index-optimize` / `spotlight-orphan-rules-cleanup` | 按需重建 Spotlight 索引、移除失效的应用搜索规则 |
| `periodic-maintenance` / `disk-verify` | 系统支持时执行定期维护；显式启用后校验文件系统，不修复磁盘 |
| `login-items-audit` / `launch-agents-cleanup` | 检查失效登录项与 LaunchAgents，保留上游仅报告行为 |
| `quarantine-cleanup` / `notification-cleanup` / `coreduet-cleanup` | 跳过受保护的下载记录，按规则清理旧通知及使用记录。 |

部分任务会修改持久偏好、历史记录或刷新服务，具体影响会在详情和确认前展示。磁盘检查需要 `MOLE_ENABLE_DISK_VERIFY=1`。详细诊断保留 Mole 原文；保护规则与源码说明见 [Mole 接入说明](MOLE.md)。

## 镜像源

```bash
macm                         # 测速后确认是否应用
macm test                    # 只测速
macm test --json
macm auto --dry-run          # 预览最快镜像的配置，不写文件
macm auto                    # 备份、确认并写入最快可用镜像
macm restore                 # 精确恢复最近一次配置
macm restore --dry-run
macm restore --force         # 明确允许覆盖片段中的手动修改
```

默认候选为官方 GHCR、清华、中科大，最多四个并发。根据官方 Homebrew API 取得 `hello` bottle（优先本机架构，缺失时使用其他 macOS 架构；仅下载校验，不执行），验证完整样本的 SHA-256，再比较相同样本的实际下载速度；样本上限 8 MiB，测速结果仅代表当前网络下的小文件表现。应用前同时检查所选镜像的 API。

```bash
macm test --mirror official --mirror tuna --timeout 5 --limit 4
macm test --mirror https://your-mirror.example/homebrew-bottles
```

自定义地址需提供标准 Homebrew bottle 路径；自动切换还需在其 `/api` 下提供 Homebrew API。自动切换按速度顺序核验通过校验的候选镜像。多个候选共用一段 API 验证时间，全部失败时保留原配置。

镜像切换按当前 shell 写入专属片段：bash/zsh 使用 `~/.config/mactools/mirrors.sh`，fish 使用 `~/.config/mactools/mirrors.fish`，不自动编辑 shell 配置文件。命令完成后会显示需要在当前终端执行的 `source` 语句：

```sh
source "$HOME/.config/mactools/mirrors.sh"
```

fish 使用：

```fish
source ~/.config/mactools/mirrors.fish
```

需要新终端继续生效时，将该 `source` 语句加入自己的 shell 配置。备份默认保存在 `~/Library/Application Support/mactools`，遵循 `XDG_STATE_HOME`。`--config-dir` / `--state-dir` 可指定隔离目录。写入带锁，失败回滚；恢复校验备份与当前片段，发现手动修改时拒绝覆盖，除非显式传入 `--force`。

这里切换 bottle/API 下载域名；Homebrew 安装器、第三方 tap Git 远程及 Cask 上游下载地址由各自项目管理。网络无法读取官方参考数据时，测速会失败并保留现有配置。

## AI 编程工具

```bash
maca                         # 安装选择界面
maca install codex claude opencode pi qodercn gemini qwen zcode
maca install --all --dry-run
maca status                  # 本地版本、来源、全部安装副本
maca status --latest          # 同时查询 npm 最新发布版本
maca update                  # 多选已安装工具
maca update codex --check     # 只检查上游新版本，不更新
maca update --all
maca remove                  # 按安装路径分别多选卸载
maca remove codex --path "$HOME/.local/bin/codex"
maca remove --all --dry-run
maca doctor --offline
```

![AI 工具选择界面](images/ai-color.png)

支持 Codex、Claude Code、OpenCode、Pi、Qoder CN、Gemini CLI、Qwen Code 和智谱官方 ZCode CLI。选择界面与 `maci` 一致：名称表头居中、内容左对齐，状态与安装来源分列，右侧显示安装详情，`Ctrl+/` 收起或展开。

Codex、Claude、OpenCode、Pi、Qoder CN 新安装使用官方安装脚本，先下载到临时文件，再单独执行；Gemini、Qwen 使用官方 npm 包。Qoder CN 同时识别 `qodercn` 和旧入口 `qoderclicn`。更新沿用识别到的 Homebrew、npm、pnpm、Bun 或官方原生安装方式。

ZCode CLI 按[智谱官方源码构建流程](https://github.com/zai-org/ZCode#readme)安装，需要 Git、Node.js 24.14+ 和仓库指定的 pnpm（当前为 10.33.2），构建时间较长。构建在临时目录进行，成功后切换 `~/.local/share/mactools/zcode` 内的运行文件，并创建 `~/.local/bin/zcode`；构建失败保留旧版本，卸载保留 `~/.zcode`。可先运行 `maca install zcode --dry-run` 查看步骤。

Homebrew 安装会根据目标文件识别真实的 Formula/Cask 名称及安装目录，避免 Intel 与 Apple Silicon 多套 Homebrew 互相误操作。相同可执行文件的软链合并为一处，多副本分别展示；不明来源拒绝自动更新或删除。卸载保留客户端配置、凭据与会话。

`status --latest` / `update --check` 对 ZCode 比较官方源码版本，其余工具比较 npm 上游 SemVer，可能与 Homebrew 或原生发布渠道不同。没有 fzf 时，可直接指定 AI 客户端名称或 `--all`。AI 界面支持 Tab 多选、Ctrl+A 全选、Ctrl+D 取消、Enter 继续、Esc 退出。

AI 状态、版本和联网诊断最多并行检查 4 个工具，结果仍按请求顺序显示；下载地址诊断只读取前 1 KiB。`status` 和 `doctor --offline` 不联网查询，安装、更新和卸载仍逐项执行。

`--path` 必须提供非空路径和一个工具名，不能与 `--all` 同用。卸载前请核对副本完整路径。同一原生文件的受管入口一同列出。共享运行目录里的其他版本和未知文件会保留。入口、实际文件或所属管理器发生变化时，需要重新预览。

## Shell 补全

```bash
# Bash
eval "$(ma completion bash)"

# Zsh
autoload -Uz compinit && compinit
source <(ma completion zsh)

# Fish
ma completion fish | source
```

补全覆盖 `ma` 和九个缩写入口，不在补全期间联网查询。

## 开发与验证

测试在本机 Mac 上运行。请先准备 Python 3.9 或更高版本、Swift 6 工具链、fzf、fish 和 zsh。从仓库根目录运行[本机测试脚本](../scripts/test_macos.sh)。

```bash
scripts/test_macos.sh
```

脚本依次检查 Bash 语法、运行 Python 测试和 Swift 测试。测试使用临时目录、模拟包管理器、本地 HTTP 服务和伪终端。脚本不会安装依赖或改动已安装的软件。

运行 `scripts/test_macos.sh --release` 还会重新构建 `desktop/.build/MacTools.app`，验证签名、内置命令和桌面接口。首次构建可能需要下载 Python 运行时。只测命令行可用 `python3 -m unittest discover -s tests -v`，只测 Swift 可用 `scripts/test_desktop.sh`。

功能范围与开发契约见 [功能规格](SPEC.md)，初次集成审查记录见 [审查报告](REVIEW.md)。

macOS 适配依据：[Homebrew 命令文档](https://docs.brew.sh/Manpage)、[Homebrew JSON 接口](https://docs.brew.sh/Querying-Brew)、[清华 bottle 镜像](https://mirrors.tuna.tsinghua.edu.cn/help/homebrew-bottles/)、[中科大 bottle 镜像](https://mirrors.ustc.edu.cn/help/homebrew-bottles.html)。

## 实时监控与进程管理

```bash
mato
ma top --sort memory
mato --search chrome --min-memory 500MiB
mato --theme nord --interval 2
mato --json --samples 2
```

`/` 搜索名称、PID 和权限允许读取的命令；`f` 设置 RSS 内存上下限与用户；`m`/`c` 按内存/CPU 排序；`Enter` 查看详情；`k` 请求结束，`K` 强制结束，均需要确认。`t` 切换主题，`Tab` 在窄屏切换概览与进程，`?` 查看全部快捷键。源码目录直接运行 `./bin/mato`。完整指标口径、GPU 限制与性能验证见 [实时监控说明](TOP.md)。
