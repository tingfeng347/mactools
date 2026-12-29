#!/usr/bin/env python3
"""Unified macOS command entry and shell completions."""

import importlib
import os
import subprocess
import sys
from pathlib import Path

# The launcher may be invoked through a symlink or from a directory off PATH.
sys.path.insert(0, str(Path(__file__).resolve().parent))
from mactools_runtime import atomic_write, config_dir, text

VERSION = "0.1.17"
COMMANDS = {
    "install": "maci", "remove": "macr", "update": "macu", "doctor": "macd",
    "clean": "macc", "optimize": "maco", "mirror": "macm", "ai": "maca",
    "top": "mato",
}


def language():
    value = os.environ.get("MACTOOLS_LANG")
    if value not in {"zh", "en"}:
        try:
            value = (config_dir() / "language").read_text().strip()
        except OSError:
            value = "zh"
    os.environ["MACTOOLS_LANG"] = value if value in {"zh", "en"} else "zh"


def help_text():
    color = sys.stdout.isatty() and os.environ.get("TERM") != "dumb" and not os.environ.get("NO_COLOR")

    def paint(value, code):
        return f"\033[{code}m{value}\033[0m" if color else value

    def command(value):
        return paint(value, "1;36")

    def shortcut(value):
        return paint(value, "33")

    descriptions = {
        "install": text("搜索并安装 Formula / Cask 软件", "Search and install Formula / Cask packages"),
        "remove": text("卸载软件、应用及其残留", "Remove packages, applications and leftovers"),
        "update": text("查看并更新软件", "Review and apply package updates"),
        "doctor": text("环境、缓存与连通性检查", "Check environment, caches and connectivity"),
        "clean": text("清理缓存、旧版本与无用依赖", "Clean caches, old versions and unused dependencies"),
        "files": text("查找大文件或内容相同的文件", "Find large or duplicate files in a folder"),
        "awake": text("临时保持 Mac 唤醒", "Keep your Mac awake temporarily"),
        "optimize": text("刷新系统缓存与服务，检查系统状态", "Refresh system caches and services, review system health"),
        "mirror": text("镜像测速、切换与恢复", "Benchmark, switch and restore mirrors"),
        "ai": text("AI 编程工具管理", "Manage AI coding tools"),
        "top": text("实时资源监控与进程管理", "Monitor resources and manage processes"),
        "setup": text("设置语言：ma setup zh|en", "Set language: ma setup zh|en"),
        "completion": text("输出 bash|zsh|fish 补全", "Print bash|zsh|fish completion"),
    }
    usage = paint(text("用法：", "Usage: "), "1")
    lines = [usage + command("ma") + text(" <命令> [选项]", " <command> [options]"), ""]
    name_width = max(map(len, descriptions))
    alias_width = max(map(len, COMMANDS.values()))
    for name, description in descriptions.items():
        if name in ("doctor", "ai", "setup"):
            lines.append("")
        alias = COMMANDS.get(name, "")
        # Pad before styling so escape sequences never affect alignment.
        label = command(name.ljust(name_width))
        key = shortcut(alias.ljust(alias_width)) if alias else " " * alias_width
        lines.append(f"  {label}  {key}  {description}")

    lines.extend([
        "",
        paint(text("示例", "Examples"), "1"),
        f"  {command('ma install')} firefox",
        f"  {shortcut(COMMANDS['install'])} --formula wget",
        f"  {command('ma files')} large ~/Downloads",
        f"  {command('ma ai')} install --all --dry-run",
        "",
        paint(text("使用 ma <命令> --help 查看帮助。", "Run ma <command> --help for command help."), "2"),
    ])
    return "\n".join(lines)


def completion(shell):
    # All candidates are constants: no subprocess/network/package queries during completion.
    actions = " ".join(COMMANDS) + " files awake setup completion help"
    from mactools_mole import mole_info
    from mactools_optimize import optimize_info
    optimize_actions = ' '.join(optimize_info())
    mirror_options = 'json mirror timeout limit dry-run yes force config-dir state-dir shell help'
    mirror_candidates = 'test auto restore ' + ' '.join('--' + opt for opt in mirror_options.split())
    clean_actions = ('formula-cache cask-cache autoremove brew-cache pip-cache npm-cache '
                     'pnpm-store uv-cache go-cache ccache xcode-derived ' + ' '.join(mole_info()))
    if shell == "bash":
        print('''_mactools_complete() {
    local words cur action
    cur="${COMP_WORDS[COMP_CWORD]}"
    action="${COMP_WORDS[1]:-}"
    case "${COMP_WORDS[0]##*/}" in
        maci) action=install;; macr) action=remove;; macu) action=update;;
        macd) action=doctor;; macc) action=clean;; maco) action=optimize;; macm) action=mirror;; maca) action=ai;; mato) action=top;;
    esac
    words="--help"
    case "$action" in
        install|remove|update) words="--formula --brew --cask --exact --refresh --list --dry-run --yes --timeout --help";;
        doctor) words="--formula --brew --cask --offline --timeout --help";;
        clean) words="''' + clean_actions + ''' --formula --brew --cask --dev --exact --list --dry-run --yes --timeout --help";;
        optimize) words="''' + optimize_actions + ''' --list --dry-run --yes --timeout --help";;
        mirror) words="''' + mirror_candidates + '''";;
        ai) words="install remove uninstall update status doctor codex claude opencode pi qodercn gemini qwen zcode --all --path --dry-run --yes --check --latest --offline --timeout --help";;
        top) words="--sort --search --min-memory --max-memory --user --theme --interval --interface --disk --no-macmon --json --samples --help";;
        setup) words="zh en --help";;
        files)
            words="large duplicates --min-size --limit --json --help"
            if [[ $COMP_CWORD -eq 3 && $cur != -* ]]; then
                local IFS=$'\\n'
                COMPREPLY=( $(compgen -d -- "$cur") )
                return
            fi;;
        awake) words="15 30 60 120 --help";;
        completion) words="bash zsh fish";;
    esac
    if [[ "${COMP_WORDS[0]##*/}" == ma && $COMP_CWORD == 1 ]]; then
        words="''' + actions + ''' --help --version"
    fi
    [[ "$action" == update ]] && words="$words --refresh-index"
    [[ "$action" == remove ]] && words="$words --apps --app-data --with-data --keep-data --clean-leftovers --keep-leftovers --scan-timeout"
    COMPREPLY=( $(compgen -W "$words" -- "$cur") )
}
complete -F _mactools_complete ma maci macr macu macd macc maco macm maca mato''')
    elif shell == "zsh":
        print('''_mactools_complete() {
    local -a candidates
    case "${words[1]:t}:${words[2]}" in
        ma:setup) candidates=(zh en);;
        ma:files)
            if (( CURRENT == 4 )) && [[ "${words[CURRENT]}" != -* ]]; then _files -/; return; fi
            candidates=(large duplicates --min-size --limit --json --help);;
        ma:awake) candidates=(15 30 60 120 --help);;
        ma:completion) candidates=(bash zsh fish);;
        ma:ai|maca:*) candidates=(install remove uninstall update status doctor codex claude opencode pi qodercn gemini qwen zcode --all --path --dry-run --yes --check --latest --offline --timeout --help);;
        ma:top|mato:*) candidates=(--sort --search --min-memory --max-memory --user --theme --interval --interface --disk --no-macmon --json --samples --help);;
        ma:mirror|macm:*) candidates=(''' + mirror_candidates + ''');;
        ma:doctor|macd:*) candidates=(--formula --brew --cask --offline --timeout --help);;
        ma:clean|macc:*) candidates=(''' + clean_actions + ''' --formula --brew --cask --dev --exact --list --dry-run --yes --timeout --help);;
        ma:optimize|maco:*) candidates=(''' + optimize_actions + ''' --list --dry-run --yes --timeout --help);;
        *) candidates=(--formula --brew --cask --exact --refresh --list --dry-run --yes --timeout --help);;
    esac
    if [[ ${words[1]:t} == ma && CURRENT == 2 ]]; then
        candidates=(''' + actions + ''' --help --version)
    fi
    if [[ ${words[1]:t} == macu || ${words[2]} == update ]]; then candidates+=(--refresh-index); fi
    if [[ ${words[1]:t} == macr || ( ${words[1]:t} == ma && ${words[2]} == remove ) ]]; then candidates+=(--apps --app-data --with-data --keep-data --clean-leftovers --keep-leftovers --scan-timeout); fi
    compadd -- "${candidates[@]}"
}
compdef _mactools_complete ma maci macr macu macd macc maco macm maca mato''')
    elif shell == "fish":
        print('complete -c ma -f')
        print(f"complete -c ma -n '__fish_use_subcommand' -a '{actions}'")
        print("complete -c ma -n '__fish_seen_subcommand_from setup' -a 'zh en'")
        print("complete -c ma -n '__fish_seen_subcommand_from completion' -a 'bash zsh fish'")
        print("complete -c ma -n '__fish_seen_subcommand_from files; and not __fish_seen_subcommand_from large duplicates' -a 'large duplicates'")
        print("complete -c ma -n '__fish_seen_subcommand_from files; and __fish_seen_subcommand_from large duplicates' -a '(__fish_complete_directories)'")
        for option in ('min-size', 'limit', 'json', 'help'):
            print(f"complete -c ma -n '__fish_seen_subcommand_from files' -l {option}")
        print("complete -c ma -n '__fish_seen_subcommand_from awake' -a '15 30 60 120'")
        print("complete -c ma -n '__fish_seen_subcommand_from awake' -l help")
        options = {
            "install": "formula brew cask exact refresh list dry-run yes timeout help",
            "remove": "formula brew cask apps app-data with-data keep-data clean-leftovers keep-leftovers exact refresh list dry-run yes timeout scan-timeout help",
            "update": "formula brew cask exact refresh refresh-index list dry-run yes timeout help",
            "doctor": "formula brew cask offline timeout help",
            "clean": "formula brew cask dev exact list dry-run yes timeout help",
            "optimize": "list dry-run yes timeout help",
            "mirror": mirror_options,
            "ai": "all path dry-run yes check latest offline timeout help",
            "top": "sort search min-memory max-memory user theme interval interface disk no-macmon json samples help",
        }
        for action, alias in COMMANDS.items():
            print(f"complete -c {alias} -f")
            condition = f" -n '__fish_seen_subcommand_from {action}'"
            for option in options[action].split():
                print(f"complete -c ma{condition} -l {option}")
                print(f"complete -c {alias} -l {option}")
            choices = {"ai": "install remove uninstall update status doctor codex claude opencode pi qodercn gemini qwen zcode",
                       "mirror": "test auto restore", "clean": clean_actions,
                       "optimize": optimize_actions}.get(action)
            if choices:
                print(f"complete -c ma{condition} -a '{choices}'")
                print(f"complete -c {alias} -a '{choices}'")
    else:
        raise ValueError("Usage: ma completion bash|zsh|fish")


def main(argv=None):
    language()
    argv = list(sys.argv[1:] if argv is None else argv)
    if not argv or argv == ["--help"] or argv == ["-h"]:
        print(help_text())
        return 0
    if argv == ["--version"]:
        print(f"mactools {VERSION}")
        return 0
    if argv[0] == "help":
        if len(argv) > 2:
            raise ValueError("Usage: ma help [command]")
        return main([argv[1], "--help"] if len(argv) == 2 else [])
    action, args = argv[0], argv[1:]
    if action == "setup":
        if args in ([], ["--help"], ["-h"]):
            print("ma setup zh|en")
            return 0
        if len(args) != 1 or args[0] not in {"zh", "en"}:
            raise ValueError("Usage: ma setup zh|en")
        path = config_dir() / "language"
        path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
        atomic_write(path, (args[0] + "\n").encode())
        os.environ["MACTOOLS_LANG"] = args[0]
        print(text("界面语言已设置为简体中文。", "Language set to English."))
        return 0
    if action == "completion":
        if len(args) != 1:
            raise ValueError("Usage: ma completion bash|zsh|fish")
        completion(args[0])
        return 0
    if action in {"files", "awake"}:
        from mactools_tools import main as tools
        return tools([action, *args])
    if action not in COMMANDS:
        raise ValueError(text(f"未知命令：{action}。运行 ma --help。", f"Unknown command: {action}. Run ma --help."))
    if action in {"install", "remove", "update"}:
        module, args = "packages", [action, *args]
    elif action in {"doctor", "clean"}:
        module, args = "system", [action, *args]
    else:
        module = action
    return importlib.import_module("mactools_" + module).main(args) or 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except KeyboardInterrupt:
        sys.exit(130)
    except BrokenPipeError:
        sys.exit(0)
    except (OSError, ValueError, KeyError, RuntimeError, subprocess.TimeoutExpired) as error:
        print(text("错误：", "Error: ") + str(error), file=sys.stderr)
        sys.exit(1)
