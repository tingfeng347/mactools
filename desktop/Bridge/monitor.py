"""Project the native ma top collector onto the desktop's small wire schema."""

import json
import math
import os
import re
import signal
import subprocess
import time
from contextlib import closing
from types import SimpleNamespace

from mactools_runtime import text
from mactools_top_native import MacCollector, signal_process


def machine_name():
    # hw.model is often only a product code. Only return the marketing name,
    # never the serial number or other identifying hardware information.
    try:
        raw = subprocess.check_output(
            ['/usr/sbin/system_profiler', 'SPHardwareDataType', '-json', '-detailLevel', 'mini'],
            timeout=3, stderr=subprocess.DEVNULL)
        return json.loads(raw)['SPHardwareDataType'][0]['machine_name'] or 'Mac'
    except (OSError, ValueError, KeyError, TypeError, IndexError, subprocess.TimeoutExpired):
        return 'Mac'


def snapshot(model, sample):
    memory = sample['memory'] or {}
    volumes = sample['volumes']
    volume = next((v for v in volumes if v['mount'] == '/System/Volumes/Data'),
                  next((v for v in volumes if v['mount'] == '/'), {}))
    net = sample['network']
    interfaces = [key for key in net if key.startswith('en')] or list(net)
    def active(devices, choices):
        return max(choices, key=lambda key: ((devices[key]['read'] or 0) + (devices[key]['write'] or 0),
                                             devices[key]['received'] + devices[key]['sent']), default='')

    def rates(devices):
        return {k: dict(read=v['read'], write=v['write']) for k, v in devices.items()}

    interface = active(net, interfaces)
    network = net.get(interface, {})
    disks = sample['disks']
    disk = active(disks, disks)
    io = disks.get(disk, {})
    rows = [dict(pid=p.pid, ppid=p.ppid, started=p.started, name=p.name, user=p.user,
                 rss=p.rss, cpu=p.cpu, threads=p.threads) for p in sample['processes']]
    return dict(model=model, brand=sample['brand'], cpu=sample['cpu'],
                gpu=(sample['gpu'] or {}).get('utilization'),
                memoryUsed=memory.get('used'), memoryTotal=memory.get('total'),
                diskUsed=volume.get('used'), diskTotal=volume.get('total'), diskFree=volume.get('free'),
                download=network.get('read'), upload=network.get('write'), interface=interface,
                interfaces=rates(net), disks=rates(disks), disk=disk,
                diskRead=io.get('read'), diskWrite=io.get('write'), processes=rows, errors=sample['errors'])


def monitor(channel, args):
    if len(args) != 1:
        raise ValueError('Expected a sampling interval')
    interval = float(args[0])
    if not math.isfinite(interval) or not 0.5 <= interval <= 60:
        raise ValueError('Invalid sampling interval')
    model = machine_name()
    with closing(MacCollector()) as collector:
        while True:
            start = time.monotonic()
            channel.send(snapshot(model, collector.sample(False)))
            if channel.disconnected(max(0, interval - (time.monotonic() - start))):
                return


def process_action(action, args):
    if len(args) != (4 if action == 'terminate' else 3) or any(
            not re.fullmatch(r'[0-9]{1,12}', v) for v in args[:3]):
        raise ValueError('Invalid process identity')
    pid, sec, usec = map(int, args[:3])
    if not (0 < pid < 2**31 and 0 < sec and 0 <= usec < 1000000):
        raise ValueError('Invalid process identity')
    identity = pid, (sec, usec)
    with closing(MacCollector()) as collector:
        if action == 'detail':
            result = collector.command(identity, refresh=True)
            if collector.identity(pid) != identity:
                raise ProcessLookupError(text('进程已改变。', 'Process changed.'))
            return result or text('无法读取此进程的命令行。', 'Command line unavailable.')
        sig = {'TERM': signal.SIGTERM, 'KILL': signal.SIGKILL}.get(args[3])
        if sig is None:
            raise ValueError('Invalid process signal')
        # The GUI, its sampler and every other in-flight preview must survive
        # process management. The CLI checks start time again before os.kill.
        parent = os.getppid()
        if pid in (1, os.getpid(), parent) or collector.process(pid).bsd.ppid == parent:
            raise PermissionError(text('不能结束 MacTools 或受保护的进程。',
                                       'Cannot terminate MacTools or a protected process.'))
        signal_process(SimpleNamespace(pid=pid, identity=identity), sig, collector)
        return dict(success=True, output=text('信号已发送。', 'Signal sent.'))
