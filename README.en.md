<p align="center">
  <img src="docs/images/logo.svg" width="96" height="96" alt="mactools logo">
</p>

<h1 align="center">mactools</h1>

<p align="center">
  <strong>A macOS terminal toolkit — packages, app removal, cleanup, optimization, and live monitoring</strong>
</p>

<p align="center">
  <a href="https://github.com/tingfeng347/mactools"><img src="https://img.shields.io/badge/macOS-Intel%20%7C%20Apple%20Silicon-111827" alt="macOS: Intel and Apple Silicon"></a>
  <a href="https://brew.sh/"><img src="https://img.shields.io/badge/Homebrew-supported-FBB040?logo=homebrew&amp;logoColor=white" alt="Homebrew supported"></a>
  <a href="https://www.python.org/"><img src="https://img.shields.io/badge/Python-3.9%2B-3776AB?logo=python&amp;logoColor=white" alt="Python 3.9+"></a>
  <a href="https://www.gnu.org/software/bash/"><img src="https://img.shields.io/badge/Bash-3.2%2B-4EAA25?logo=gnubash&amp;logoColor=white" alt="Bash 3.2+"></a>
</p>

<p align="center">
  <a href="README.md">简体中文</a> · <strong>English</strong>
</p>

Use `ma` with an action, or shortcuts such as `maci`, to manage Homebrew packages, native apps and leftovers, disk cleanup, system optimization, mirrors, AI coding tools, and live resource monitoring.

```bash
ma install firefox
maci firefox                 # Same as ma install
macr                         # Remove apps and leftovers
macc                         # Clean up disk space
maco                         # Optimize the system
ma ai install --all --dry-run
mato                         # Monitor resources and manage processes
```

## SwiftUI desktop app

Download the [universal DMG](https://github.com/tingfeng347/mactools/releases/latest) for macOS 14 or later on Apple Silicon or Intel. Open it and drag **MacTools** into **Applications**. You can also install the app with Homebrew.

```bash
brew install --cask tingfeng347/tap/mactools-gui
```

The app includes Python. Use [the desktop guide](desktop/README.en.md) for permissions, building from source and screenshots. The local build uses an ad hoc signature and is not notarized by Apple. Install the command-line tools separately with the formula below.

## Terminal interface

**Command overview**

![ma help including the mato live monitor](docs/images/commands-color-en.png)

**Search and install packages**

![maci searching for fish with installed versions and package details](docs/images/install-status-en.png)

**App removal and leftover cleanup**

![macr searching for Google Chrome with native app and removal details](docs/images/remove-color-en.png)

**System optimization**

![maco optimization selector showing available tasks, scope, and required permissions](docs/images/optimize-color-en.png)

**Live resource and process monitoring**

![mato showing CPU, GPU, memory, disk, network, and processes sorted by memory](docs/images/top-color-en.png)

## Install and uninstall

> **Prerequisite**: install [Homebrew](https://brew.sh) first. If it is not installed yet:
>
> ```bash
> /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
> ```

Homebrew:

```bash
brew install tingfeng347/tap/mactools
brew uninstall mactools
```

From a checkout (installs to `~/.local/bin`, no sudo):

```bash
git clone https://github.com/tingfeng347/mactools.git
cd mactools && bash install.sh
bash uninstall.sh
```

Keep `.mactools-install.json` in the install directory. Check conflicts with `bash install.sh --dry-run` before upgrading. Back up unmanaged or modified files before using `--replace-existing`.

## Commands

| Task | Command | Shortcut |
|---|---|---|
| Search and install packages | `ma install` | `maci` |
| Remove packages, apps, and leftovers | `ma remove` | `macr` |
| List and install updates | `ma update` | `macu` |
| Check environment, caches, and connectivity | `ma doctor` | `macd` |
| Preview and reclaim space | `ma clean` | `macc` |
| Find large or duplicate files in a folder | `ma files large DIR` / `ma files duplicates DIR` | — |
| Keep your Mac awake for 30 minutes | `ma awake 30` | — |
| Refresh caches and services, system optimization | `ma optimize` | `maco` |
| Benchmark, switch, and restore mirrors | `ma mirror` | `macm` |
| Manage AI coding tools | `ma ai` | `maca` |
| Monitor resources and manage processes | `ma top` | `mato` |

Run `ma --help` or `ma help <command>` for options.

## Documentation

- [Usage guide](docs/USAGE.en.md): install details, search and selection, removal and leftovers, cleanup scopes, optimization, mirrors, AI tools, shell completion
- [Live monitoring](docs/TOP.md): shortcuts, filters, metric definitions, and performance verification
- [Functional specification](docs/SPEC.md)
- [Run tests on your Mac](docs/USAGE.en.md#development-and-validation)
- [Mole integration notes](docs/MOLE.md)
- [Review report](docs/REVIEW.md)

## License

[GPL-3.0](LICENSE). Cleanup, app removal, and optimization reuse [Mole](https://github.com/tw93/Mole); see [NOTICE](NOTICE.md).
