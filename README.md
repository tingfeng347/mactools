<p align="center">
  <img src="docs/images/logo.svg" width="96" height="96" alt="mactools logo">
</p>

<h1 align="center">mactools</h1>

<p align="center">
  <strong>macOS 终端工具集 — 软件管理、应用卸载、空间清理、系统优化与实时监控</strong>
</p>

<p align="center">
  <a href="https://github.com/tingfeng347/mactools"><img src="https://img.shields.io/badge/macOS-Intel%20%7C%20Apple%20Silicon-111827" alt="macOS: Intel and Apple Silicon"></a>
  <a href="https://brew.sh/"><img src="https://img.shields.io/badge/Homebrew-supported-FBB040?logo=homebrew&amp;logoColor=white" alt="Homebrew supported"></a>
  <a href="https://www.python.org/"><img src="https://img.shields.io/badge/Python-3.9%2B-3776AB?logo=python&amp;logoColor=white" alt="Python 3.9+"></a>
  <a href="https://www.gnu.org/software/bash/"><img src="https://img.shields.io/badge/Bash-3.2%2B-4EAA25?logo=gnubash&amp;logoColor=white" alt="Bash 3.2+"></a>
</p>

<p align="center">
  <strong>简体中文</strong> · <a href="README.en.md">English</a>
</p>

使用 `ma + 动作` 和 `maci` 等快捷命令，统一管理 Homebrew、本机应用与残留、空间清理、系统优化、镜像源、AI 编程工具与实时资源监控。

```bash
ma install firefox
maci firefox                 # 与 ma install 相同
macr                         # 应用及残留卸载
macc                         # 空间清理
maco                         # 系统优化
ma ai install --all --dry-run
mato                         # 实时监控与进程管理
```

## SwiftUI 桌面版

从 [GitHub Releases](https://github.com/tingfeng347/mactools/releases/latest) 下载通用版 DMG，支持 macOS 14 及以上的 Apple Silicon 和 Intel Mac。打开镜像，将 **MacTools** 拖入「应用程序」。也可以用 Homebrew 安装桌面版。

```bash
brew install --cask tingfeng347/tap/mactools-gui
```

应用自带 Python，使用本地临时签名，尚未通过 Apple 公证。页面截图、权限说明与源码构建方式见[桌面版指南](desktop/README.md)。命令行工具可按下方说明单独安装。

## 终端界面

**命令总览**

![ma 帮助列表，包含实时监控命令 mato](docs/images/commands-color.png)

**搜索与安装软件**

![maci 搜索 fish，显示已安装版本和软件详情](docs/images/install-status.png)

**应用卸载与残留清理**

![macr 搜索 Google Chrome，展示本机应用及卸载详情](docs/images/remove-color.png)

**系统优化**

![maco 系统优化界面，展示可选任务、影响范围与所需权限](docs/images/optimize-color.png)

**实时资源监控与进程管理**

![mato 显示 CPU、GPU、内存、磁盘、网络与按内存排序的进程列表](docs/images/top-color.png)

## 安装与卸载

> **前置要求**：请先安装 [Homebrew](https://brew.sh)。尚未安装时执行：
>
> ```bash
> /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
> ```

Homebrew 安装/卸载：

```bash
brew install tingfeng347/tap/mactools
brew uninstall mactools
```

也可以从源码安装/卸载（部署到 `~/.local/bin`，不需要 sudo）：

```bash
git clone https://github.com/tingfeng347/mactools.git
cd mactools && bash install.sh
bash uninstall.sh
```

请保留安装目录下的 `.mactools-install.json`。升级前先运行 `bash install.sh --dry-run` 查看冲突，核对并备份未托管或已修改的文件后再按需使用 `--replace-existing`。

## 命令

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

运行 `ma --help` 或 `ma help <命令>` 查看选项。

## 文档

- [使用说明](docs/USAGE.md)：安装细节、搜索与选择、卸载与残留、清理范围、系统优化、镜像源、AI 工具、Shell 补全
- [实时监控](docs/TOP.md)：快捷键、过滤、指标口径与性能验证
- [功能规格](docs/SPEC.md)
- [在本机 Mac 上运行测试](docs/USAGE.md#开发与验证)
- [Mole 接入说明](docs/MOLE.md)
- [审查报告](docs/REVIEW.md)

## 许可

[GPL-3.0](LICENSE)。清理、应用卸载与系统优化复用 [Mole](https://github.com/tw93/Mole)，上游归属见 [NOTICE](NOTICE.md)。
