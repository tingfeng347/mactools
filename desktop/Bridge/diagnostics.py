"""Localized checklist summaries alongside the complete CLI report."""

from types import SimpleNamespace

from mactools_runtime import text
from mactools_system import doctor


def diagnose(channel):
    labels = {
        'dependency: python3': text('内置运行环境', 'Python runtime'),
        'dependency: fzf': text('可选搜索工具 fzf', 'Optional search tool fzf'),
        'dependency: curl': text('下载工具 curl', 'Download tool curl'),
        'dependency: brew': 'Homebrew',
        'platform / architecture': text('系统与处理器', 'System and processor'),
        'Homebrew prefix': text('Homebrew 安装路径', 'Homebrew location'),
        'Homebrew prefix / CPU': text('Homebrew 路径与架构', 'Homebrew architecture'),
        'Xcode Command Line Tools': text('Xcode 命令行工具', 'Xcode Command Line Tools'),
        'Homebrew doctor': text('Homebrew 环境', 'Homebrew environment'),
        'Homebrew list: formula': text('命令行工具列表', 'Command-line tools'),
        'Homebrew list: cask': text('应用列表', 'Applications'),
        'mactools catalog cache': text('软件目录缓存', 'Catalog cache'),
        'Homebrew cache path': text('Homebrew 缓存目录', 'Homebrew cache location'),
        'Homebrew API': text('网络连接 · 软件目录', 'Network · Catalog'),
        'Homebrew registry': text('网络连接 · 下载服务', 'Network · Downloads'),
    }
    checks = []

    def record(status, label):
        hint = ''
        if status in ('WARN', 'FAIL'):
            if label in ('Homebrew API', 'Homebrew registry'):
                hint = text('请检查网络连接后重试。', 'Check your network connection and retry.')
            elif label == 'dependency: brew':
                hint = text('软件管理需要 Homebrew，其他功能仍可使用。',
                            'Software management requires Homebrew. Other features remain available.')
            elif label == 'Xcode Command Line Tools':
                hint = text('编译开发工具可能需要安装 Xcode 命令行工具。',
                            'Building software may require Xcode Command Line Tools.')
            elif label == 'mactools catalog cache':
                hint = text('目录缓存尚未建立或已过期。', 'The catalog cache is missing or outdated.')
            else:
                hint = text('请展开详细报告查看原因。', 'See the detailed report for the cause.')
        checks.append(dict(id=label, title=labels.get(label, label), status=status, detail=hint))

    status = doctor(SimpleNamespace(timeout=10, offline=False, formula=False, cask=False),
                    reporter=record)
    priority = {'FAIL': 0, 'WARN': 1, 'OK': 2, 'SKIP': 3}
    checks.sort(key=lambda row: priority[row['status']])
    channel.send(dict(success=status == 0, output=channel.output(), checks=checks))
