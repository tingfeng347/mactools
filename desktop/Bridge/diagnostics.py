"""Localized checklist summaries alongside the complete CLI report."""

from types import SimpleNamespace

from mactools_runtime import text
from mactools_system import doctor


def diagnose(channel):
    labels = {
        'dependency: python3': text('内置运行环境', 'Python runtime'),
        'dependency: fzf': text('可选搜索工具 fzf', 'Optional search tool fzf'),
        'dependency: curl': text('下载工具 curl', 'Download tool curl'),
        'dependency: brew': text('软件安装服务', 'Software installation'),
        'platform / architecture': text('系统与处理器', 'System and processor'),
        'Homebrew prefix': text('软件安装位置', 'Installation folder'),
        'Xcode Command Line Tools': text('开发工具', 'Developer tools'),
        'Homebrew doctor': text('软件安装检查', 'Installation check'),
        'Homebrew list: formula': text('已安装的工具', 'Installed tools'),
        'Homebrew list: cask': text('应用列表', 'Applications'),
        'Homebrew cache path': text('下载位置', 'Download location'),
        'Homebrew API': text('网络连接 · 软件目录', 'Network · Catalog'),
        'Homebrew registry': text('网络连接 · 下载服务', 'Network · Downloads'),
    }
    checks = []

    def record(status, label):
        # Desktop searches use a live catalog, not the terminal selector cache.
        # Optional CLI components and custom prefixes remain in the full report.
        if label in ('mactools catalog cache', 'dependency: fzf', 'Homebrew prefix / CPU'):
            return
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
            elif label in ('Homebrew list: formula', 'Homebrew list: cask'):
                hint = text('暂时无法读取已安装的软件。请等安装或更新结束后再刷新。',
                            'Can’t read installed software. Wait for installs or updates to finish, then refresh.')
            elif label == 'Homebrew doctor':
                hint = text('如果安装和更新正常，可以忽略此提示。遇到问题时可展开检查详情。',
                            'If installs and updates work, you can ignore this notice. See check details if they fail.')
            else:
                hint = text('请稍后重新检查。如仍有问题，可展开检查详情。', 'Try again later. Expand the details if the problem persists.')
        checks.append(dict(id=label, title=labels.get(label, label), status=status, detail=hint))

    status = doctor(SimpleNamespace(timeout=10, offline=False, formula=False, cask=False),
                    reporter=record)
    priority = {'FAIL': 0, 'WARN': 1, 'OK': 2, 'SKIP': 3}
    checks.sort(key=lambda row: priority[row['status']])
    channel.send(dict(success=status == 0, output=channel.output(), checks=checks))
