"""Private, single-operation bridge from SwiftUI to the bundled ma modules.

JSON is never multiplexed with terminal output. Only a child holding the
original preview can apply it, and only after a separate confirmation message.
"""
import json
import os
import re
import select
import signal
import sys
import tempfile
from contextlib import closing
from pathlib import Path


# The bridge starts with -I -B, but flags do not propagate to subprocesses.
# A .pyc under Resources invalidates the signature of a writable app bundle.
os.environ.update(PYTHONDONTWRITEBYTECODE='1', PYTHONNOUSERSITE='1')

HERE = Path(__file__).resolve().parent
BIN = HERE.parent / 'bin'
if HERE.parent.name == 'desktop':  # swift run from a source checkout
    BIN = HERE.parent.parent / 'bin'
sys.path[:0] = [str(HERE), str(BIN)]

from mactools_runtime import brew_path, isolated_commands, text


class Channel:
    LIMIT = 1024 * 1024

    def __init__(self):
        # Child processes must not consume UI messages or forge JSON replies.
        # Python opens these duplicate descriptors non-inheritable.
        self.reader = os.fdopen(os.dup(0), 'rb')
        self.writer = os.fdopen(os.dup(1), 'wb')
        self.log = tempfile.TemporaryFile()
        with open(os.devnull, 'rb') as empty:
            os.dup2(empty.fileno(), 0)
        for fd in (1, 2):
            os.dup2(self.log.fileno(), fd)

    def close(self):
        signal.setitimer(signal.ITIMER_REAL, 0)
        self.reader.close()
        self.writer.close()
        self.log.close()

    def watch_window(self):
        # A hard quit may bypass the Swift cancellation handler. Only watch
        # the output pipe: queued input may contain a valid confirmation.
        watcher = select.poll()
        watcher.register(self.writer, select.POLLHUP | select.POLLERR)

        def disconnected(_signum, _frame):
            if watcher.poll(0):
                signal.setitimer(signal.ITIMER_REAL, 0)
                raise EOFError

        signal.signal(signal.SIGALRM, disconnected)
        signal.setitimer(signal.ITIMER_REAL, 0.25, 0.25)

    def send(self, value, *, error=False):
        packet = {'error' if error else 'data': value}
        self.writer.write(json.dumps(packet, allow_nan=False, separators=(',', ':')).encode() + b'\n')
        self.writer.flush()

    def disconnected(self, timeout):
        # Monitor mode accepts no commands. Readability signals EOF or misuse.
        return bool(select.select([self.reader], [], [], timeout)[0])

    def read(self, command):
        raw = self.reader.readline(self.LIMIT + 1)
        if not raw:
            raise EOFError
        if not raw.endswith(b'\n') or len(raw) > self.LIMIT:
            raise ValueError('Invalid desktop request size')
        data = json.loads(raw)
        keys = {'command', 'paths'} if command == 'choose' else {'command'}
        if command == 'packages':
            keys = {'command', 'items'}
        if not isinstance(data, dict) or set(data) != keys or data.get('command') != command:
            raise ValueError(text('确认步骤无效，请重新预览。', 'Invalid confirmation. Preview again.'))
        if command == 'apply':
            # A confirmed operation must finish its own cleanup/verification.
            signal.setitimer(signal.ITIMER_REAL, 0)
        return data

    def output(self, *, review=False):
        sys.stdout.flush()
        sys.stderr.flush()
        self.log.seek(0)
        raw = self.log.read(self.LIMIT + 1)
        self.log.seek(0)
        self.log.truncate()
        if len(raw) > self.LIMIT:
            if review:
                raise ValueError(text('一次选择的内容太多，请减少选择后重试。',
                                      'Select fewer items and try again.'))
            raw = raw[:self.LIMIT] + b'\n...'
        output = re.sub(r'\x1b\[[0-?]*[ -/]*[@-~]', '', raw.decode('utf-8', errors='replace'))
        return re.sub(r'[\x00-\x08\x0b-\x1f\x7f]', '', output).strip()

    def result(self, status):
        output = self.output()
        if not output:
            output = text('操作完成。', 'Completed.') if not status else text('操作失败。', 'Operation failed.')
        self.send(dict(success=status == 0, output=output))


def dispatch(channel, argv):
    action, *args = argv
    extended = action in ('apps', 'uninstall', 'estimate', 'clean') and args[:1] == ['--extended']
    if extended:
        args.pop(0)
    if action == 'monitor':
        from monitor import monitor
        monitor(channel, args)
    elif action in ('detail', 'terminate'):
        from monitor import process_action
        channel.send(process_action(action, args))
    elif action == 'files-stream' and len(args) == 3:
        from mactools_tools import scan
        scan(args[0], args[1], int(args[2]), emit=channel.send)
    elif action == 'files' and len(args) == 3:
        from mactools_tools import scan
        channel.send(scan(args[0], args[1], int(args[2])))
    elif action == 'apps' and not args:
        from plans import applications
        channel.send(applications(extended=extended))
    elif action == 'uninstall' and len(args) == 1:
        from plans import uninstall
        uninstall(channel, args[0], extended=extended)
    elif action == 'categories' and not args:
        from plans import categories
        channel.send(categories())
    elif action in ('clean', 'estimate') and args:
        from plans import cleanup
        cleanup(channel, args, estimate=action == 'estimate', extended=extended)
    elif action == 'updates' and not args:
        from software import listing
        channel.send(listing('update'))
    elif action == 'package-info' and len(args) == 2:
        from software import package_info
        channel.send(package_info(*args))
    elif action == 'packages-list' and len(args) == 1:
        from software import listing
        channel.send(listing(args[0]))
    elif action == 'pin-install' and not args:
        from software import pin_install
        pin_install(channel)
    elif action == 'packages' and len(args) == 1:
        from software import review
        review(channel, args[0])
    elif action == 'doctor' and not args:
        from diagnostics import diagnose
        diagnose(channel)
    else:
        raise ValueError('Invalid desktop operation')


def cancel(signum, _frame):
    raise SystemExit(128 + signum)


def main():
    signal.signal(signal.SIGTERM, cancel)
    isolated_commands.set(True)
    with closing(Channel()) as channel:
        try:
            if len(sys.argv) > 1 and sys.argv[1] in ('uninstall', 'apps', 'estimate', 'clean', 'updates', 'packages', 'packages-list', 'package-info', 'doctor', 'files', 'files-stream', 'pin-install'):
                channel.watch_window()
            dispatch(channel, sys.argv[1:])
        except (EOFError, BrokenPipeError):
            return 0
        except Exception as exc:
            detail = channel.output()
            message = str(exc).strip() or type(exc).__name__
            channel.send(message + ('\n\n' + detail if detail else ''), error=True)
            return 1
    return 0


if __name__ == '__main__':
    sys.exit(main())
