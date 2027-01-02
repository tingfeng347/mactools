"""Shared bounded I/O and confirmation for the mirror and AI commands."""

import json
import os
import shlex
import signal
import socket
import subprocess
import tempfile
import time
import threading
from concurrent.futures import Future, TimeoutError as FutureTimeout
import urllib.parse
import urllib.request
from contextvars import ContextVar
from pathlib import Path


def text(zh, en):
    lang = os.environ.get("MACTOOLS_LANG", "zh")
    return en if lang == "en" else zh


def fetch(url, timeout=10, limit=4 * 1024 * 1024, headers=None, partial=False):
    """Bound DNS, redirects and slow HTTP headers as well as body reads."""
    deadline = time.monotonic() + timeout
    result = Future()
    connection = None

    class DeadlineHandler(urllib.request.HTTPSHandler, urllib.request.HTTPHandler):
        def do_open(self, factory, request, **kwargs):
            def connect(host, **options):
                nonlocal connection
                budget = deadline - time.monotonic()
                if budget <= 0:
                    raise TimeoutError('download timed out')
                options['timeout'] = budget
                connection = factory(host, **options)
                return connection
            return super().do_open(connect, request, **kwargs)

    def worker():
        try:
            opener = urllib.request.build_opener(DeadlineHandler())
            data = _download(opener, url, deadline, limit, headers, partial)
        except Exception as error:
            result.set_exception(error)
        else:
            result.set_result(data)

    # DNS resolution itself cannot be interrupted portably. A daemon thread
    # cannot hold up shutdown, and each redirect uses only the remaining time.
    threading.Thread(target=worker, daemon=True).start()
    try:
        return result.result(timeout=max(0, deadline - time.monotonic()))
    except FutureTimeout:
        raise TimeoutError('download timed out') from None
    finally:
        if not result.done():
            sock = getattr(connection, 'sock', None)
            if sock:
                try:
                    sock.shutdown(socket.SHUT_RDWR)
                except OSError:
                    pass


def _download(opener, url, deadline, limit, headers, partial):
    parsed = urllib.parse.urlsplit(url)
    if (
        parsed.scheme not in {"https", "http"}
        or not parsed.hostname
        or parsed.username
        or parsed.password
    ):
        raise ValueError("Expected an HTTP(S) URL without credentials")
    request = urllib.request.Request(
        url, headers={"User-Agent": "mactools/1", **(headers or {})}
    )

    def remaining():
        seconds = deadline - time.monotonic()
        if seconds <= 0:
            raise TimeoutError('download timed out')
        return seconds

    with opener.open(request, timeout=remaining()) as response:
        if (
            parsed.scheme == "https"
            and urllib.parse.urlsplit(response.url).scheme != "https"
        ):
            raise ValueError("HTTPS download redirected to insecure transport")
        # HTTPResponse.read(n) can wait for n bytes while a slow peer keeps
        # resetting the socket's inactivity timer. read1 yields after one
        # buffered read. Limit each blocking read to the remaining budget.
        read_once = getattr(response, 'read1', response.read)

        def read(size):
            budget = remaining()
            raw = getattr(getattr(response, 'fp', None), 'raw', None)
            sock = getattr(raw, '_sock', None)
            if sock is not None:
                sock.settimeout(budget)
            try:
                chunk = read_once(size)
            except socket.timeout as error:
                raise TimeoutError('download timed out') from error
            remaining()
            return chunk

        data = bytearray()
        while len(data) < limit:
            chunk = read(min(65536, limit - len(data)))
            if not chunk:
                break
            data.extend(chunk)
        if not partial and len(data) == limit and read(1):
            raise ValueError("download exceeded size limit")
        if not partial and getattr(response, 'length', None):
            raise OSError('incomplete download')
        remaining()
        return bytes(data)


def signal_group(process, signum):
    try:
        os.killpg(process.pid, signum)
    except ProcessLookupError:
        pass
    except PermissionError:
        # Darwin can report EPERM for an exited, unreaped group leader. Reap
        # before deciding it is a real permissions problem. Still signal the
        # group above: a live descendant may remain after its leader exits.
        if process.poll() is None:
            raise


def stop_group(process):
    """Stop an owned process group, including children of an exited leader."""
    signal_group(process, signal.SIGTERM)
    try:
        process.wait(timeout=2)
    except subprocess.TimeoutExpired:
        pass
    signal_group(process, signal.SIGKILL)
    process.wait()


# Desktop scans are cancellable from a window with no controlling terminal.
# Interactive CLI calls keep subprocess.run's normal signal and TTY handling.
isolated_commands = ContextVar('isolated_commands', default=False)


def run(argv, timeout=10, **kwargs):
    args = [str(x) for x in argv]
    if not isolated_commands.get():
        return subprocess.run(args, timeout=timeout, **kwargs)
    check = kwargs.pop('check', False)
    if kwargs.pop('capture_output', False):
        kwargs.update(stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    with subprocess.Popen(args, stdin=subprocess.DEVNULL, start_new_session=True, **kwargs) as process:
        try:
            stdout, stderr = process.communicate(timeout=timeout)
        except BaseException:
            stop_group(process)
            raise
        result = subprocess.CompletedProcess(args, process.returncode, stdout, stderr)
        if check:
            result.check_returncode()
        return result


def command(argv):
    print("> " + shlex.join([str(x) for x in argv]), flush=True)


def confirm(message, yes=False, *, allow_pipe=True):
    if yes:
        return True
    try:
        if os.isatty(0):
            answer = input(message + " [y/N] ")
        else:
            try:
                # A terminal cannot seek, so buffered read/write mode fails.
                with open("/dev/tty", "r+b", buffering=0) as tty:
                    tty.write((message + " [y/N] ").encode("utf-8"))
                    answer = tty.readline().decode("utf-8").strip()
            except OSError:
                if not allow_pipe:
                    raise ValueError(text('需要交互终端。自动执行请明确指定 --yes。',
                                          'A terminal is required. Use --yes for unattended operation.'))
                answer = input(message + " [y/N] ")
        return answer.lower() == "y"
    except (EOFError, KeyboardInterrupt):
        return False


def atomic_write(path, data, mode=0o600):
    path = Path(path)
    fd, name = tempfile.mkstemp(prefix=".mactools-", dir=path.parent)
    try:
        with os.fdopen(fd, "wb") as file:
            file.write(data)
            file.flush()
            os.fsync(file.fileno())
            os.fchmod(file.fileno(), mode)
        os.replace(name, path)
    finally:
        if os.path.exists(name):
            os.unlink(name)


def save_json(path, payload):
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    atomic_write(path, json.dumps(payload, ensure_ascii=False, indent=2).encode())


def within(path, root):
    try:
        Path(path).relative_to(root)
        return True
    except ValueError:
        return False


def brew_path():
    import shutil
    found = shutil.which("brew")
    if found:
        return found
    for candidate in ("/opt/homebrew/bin/brew", "/usr/local/bin/brew"):
        if os.path.isfile(candidate) and os.access(candidate, os.X_OK):
            return candidate
    raise ValueError(text("未找到 Homebrew，请先安装：https://brew.sh", "Homebrew not found. Install it from https://brew.sh"))


def brew_env():
    env = dict(os.environ)
    env["HOMEBREW_NO_AUTO_UPDATE"] = "1"
    env.setdefault("HOMEBREW_NO_ANALYTICS", "1")
    return env


def cache_dir():
    return Path(os.environ.get("XDG_CACHE_HOME", str(Path.home() / "Library/Caches"))) / "mactools"


def config_dir():
    return Path(os.environ.get("XDG_CONFIG_HOME", str(Path.home() / ".config"))) / "mactools"


def state_dir():
    return Path(os.environ.get("XDG_STATE_HOME", str(Path.home() / "Library/Application Support"))) / "mactools"
