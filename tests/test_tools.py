"""Read-only file tools and time-limited wakefulness. Use disposable fixtures."""
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / 'bin'))


class Tools(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.home = Path(temp.name).resolve()
        self.folder = self.home / '我的 文件'
        self.folder.mkdir()
        self.env = dict(os.environ, HOME=str(self.home), XDG_CONFIG_HOME=str(self.home / 'config'),
                        XDG_CACHE_HOME=str(self.home / 'cache'), MACTOOLS_LANG='zh')

    def cli(self, *args):
        return subprocess.run([str(ROOT / 'bin' / 'ma'), *map(str, args)], env=self.env, text=True,
                              stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=10)

    def results(self, mode, *options):
        result = self.cli('files', mode, self.folder, '--json', *options)
        self.assertEqual(result.returncode, 0, result.stderr)
        return json.loads(result.stdout)

    def test_large_files_sorted_threshold_limit_and_safe_display(self):
        (self.folder / 'line\n\x1b[2J').write_bytes(b'1234567')
        (self.folder / 'utf8 🌔').write_bytes(b'123456')
        (self.folder / 'other').write_bytes(b'123')
        result = self.results('large', '--min-size', '6B', '--limit', '1')
        self.assertEqual((result['scanned'], result['total'], result['bytes']), (3, 2, 13))
        self.assertEqual(result['groups'], [{'paths': [str(self.folder / 'line\n\x1b[2J')], 'size': 7, 'count': 1}])
        self.assertEqual(self.results('large')['total'], 0)
        human = self.cli('files', 'large', self.folder, '--min-size', '1B')
        self.assertNotIn('\033', human.stdout)
        self.assertIn('utf8 🌔', human.stdout)
        self.assertIn('大文件', human.stdout)

    def test_duplicates_by_contents_across_names_and_directories(self):
        other = self.folder / 'backup'
        other.mkdir()
        original = self.folder / 'a.mov'
        body = b'q' * 75000
        original.write_bytes(body + b'1' + body)
        (other / 'same.mp4').write_bytes(original.read_bytes())
        (other / 'different.mov').write_bytes(body + b'2' + body)
        (other / '3.mov').write_bytes(original.read_bytes())
        (other / 'empty').touch()
        (self.folder / 'empty2').touch()
        res = self.results('duplicates')
        self.assertEqual(res['total'], 1)
        self.assertEqual(res['bytes'], original.stat().st_size * 2)
        self.assertEqual(res['groups'][0]['count'], 3)
        self.assertNotIn(str(other / 'different.mov'), res['groups'][0]['paths'])
        self.assertEqual(self.results('duplicates', '--min-size', '1MB')['total'], 0)
        self.assertEqual(original.read_bytes(), body + b'1' + body)
        self.assertEqual(len(list(other.iterdir())), 4)

    def test_no_hidden_packages_links_pipes_or_outside_files(self):
        outside = self.home / 'outside'
        outside.mkdir()
        (outside / 'private').write_bytes(b'secret')
        for name in ('.git', 'Example.app', 'Library.photoslibrary', 'User.sparsebundle'):
            package = self.folder / name
            package.mkdir()
            (package / 'data').write_bytes(b'secret')
        (self.folder / 'link').symlink_to(outside, target_is_directory=True)
        (self.folder / 'link file').symlink_to(outside / 'private')
        (self.folder / 'loop').symlink_to(self.folder)
        (self.folder / '.hidden').write_bytes(b'secret')
        os.mkfifo(self.folder / 'pipe')
        f = self.folder / 'regular'
        f.write_bytes(b'secret')
        os.link(f, self.folder / 'alias')
        self.assertEqual(self.results('duplicates')['total'], 0)
        self.assertEqual(self.results('large', '--min-size', '1')['total'], 1)
        self.assertNotEqual(self.cli('files', 'duplicates', self.folder / 'link').returncode, 0)

    def test_lost_reference_does_not_hide_other_duplicates(self):
        import mactools_tools as tools
        for name in 'abcd':
            (self.folder / name).write_bytes(b'same')
        original = tools._same
        def changed(root, first, second):
            if first.path == 'a':
                (self.folder / 'a').write_bytes(b'changed')
            return original(root, first, second)
        with patch.object(tools, '_same', side_effect=changed):
            data = tools.scan('duplicates', self.folder)
        self.assertEqual((data['total'], data['skipped']), (1, 1))
        self.assertEqual([Path(p).name for p in data['groups'][0]['paths']], list('bcd'))

    def test_top_k_uses_stable_ties_and_stream_exports_every_path(self):
        import mactools_tools as tools
        for i in reversed(range(422)):
            (self.folder / f'{i:04}').write_bytes(b'same')
        data = tools.scan('large', self.folder, 1, 5)
        self.assertEqual((data['total'], data['bytes']), (422, 1688))
        self.assertEqual([Path(g['paths'][0]).name for g in data['groups']], [f'{i:04}' for i in range(5)])
        for mode in ('large', 'duplicates'):
            events = []
            tools.scan(mode, self.folder, 1, emit=events.append)
            self.assertEqual(events[0]['phase'], 'scan')
            self.assertEqual(events[-1]['phase'], 'done')
            self.assertEqual(events[-1]['total'], 422 if mode == 'large' else 1)
            self.assertEqual(sum(len(g['paths']) for e in events for g in e.get('groups', [])), 422)

    def test_duplicate_read_error_is_partial_not_a_false_match(self):
        import mactools_tools as tools
        for name in ('ok', 'other', 'busy'):
            (self.folder / name).write_bytes(b'identical')
        real_open = os.open

        def denied(path, *args, **kwargs):
            if os.path.basename(path) == 'busy':
                raise PermissionError()
            return real_open(path, *args, **kwargs)

        with patch.object(tools.os, 'open', side_effect=denied):
            data = tools.scan('duplicates', self.folder)
        self.assertEqual(data['skipped'], 1)
        self.assertEqual(data['groups'][0]['count'], 2)
        self.assertNotIn(str(self.folder / 'busy'), data['groups'][0]['paths'])

    def test_no_implicit_folder_or_invalid_options(self):
        for args in [('files', 'large'), ('files', 'delete', self.folder), ('files', 'large', '/'),
                     ('files', 'duplicates', self.home / 'missing'),
                     ('files', 'large', self.folder, '--limit', '-1'),
                     ('files', 'large', self.folder, '--min-size', 'abc'),
                     ('awake', '0'), ('awake', '0.5'), ('awake', '9999999')]:
            result = self.cli(*args)
            self.assertNotEqual(result.returncode, 0, args)
            self.assertNotIn('Traceback', result.stderr)

    def test_public_help_and_completion(self):
        for lang in ('en', 'zh'):
            self.env['MACTOOLS_LANG'] = lang
            self.assertIn('files', self.cli('--help').stdout)
            self.assertIn('awake', self.cli('--help').stdout)
            self.assertIn('duplicates', self.cli('files', '--help').stdout)
            self.assertEqual(self.cli('awake', '--help').returncode, 0)
        for shell in ['bash', 'zsh', 'fish']:
            completion = self.cli('completion', shell).stdout
            for candidate in ['duplicates', 'large', 'min-size', 'awake']:
                self.assertIn(candidate, completion)

    def test_awake_only_inhibits_idle_sleep_for_requested_duration(self):
        import mactools_tools as tools
        with patch.object(tools.os, 'execv') as execv:
            tools.main(['awake', '30'])
        execv.assert_called_once_with('/usr/bin/caffeinate', ['/usr/bin/caffeinate', '-i', '-t', '1800'])

    def test_desktop_and_cli_share_identical_scan(self):
        for name in ('document', 'draft'):
            (self.folder / name).write_bytes(b'hello')
        command = [sys.executable, '-I', '-B', str(ROOT / 'desktop/Bridge/mactools_desktop.py'),
                   'files', 'duplicates', str(self.folder), '1']
        result = subprocess.run(command, text=True, capture_output=True, env=self.env, timeout=10)
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertEqual(json.loads(result.stdout)['data'], self.results('duplicates'))

    def test_wide_folder_is_bounded_and_group_count_is_not_truncated(self):
        import mactools_tools as tools
        for i in range(24):
            (self.folder / f'photo-{i:02}').write_bytes(b'copy')
        data = tools.scan('duplicates', self.folder)
        self.assertEqual(data['total'], 1)
        self.assertEqual(data['groups'][0]['count'], 24)
        self.assertEqual(len(data['groups'][0]['paths']), 20)
        self.assertEqual(data['bytes'], 23 * 4)
        with patch.object(tools, 'MAX_ENTRIES', 10):
            partial = tools.scan('large', self.folder, 1)
            self.assertTrue(partial['limited'])
            self.assertEqual(partial['total'], 10)

    def test_never_probes_the_destination_of_a_nested_link(self):
        import mactools_tools as tools
        elsewhere = self.home / 'elsewhere'
        elsewhere.mkdir()
        (self.folder / 'shortcut').symlink_to(elsewhere)
        real_scandir = os.scandir

        class Entry:
            def __init__(self, entry):
                self.entry = entry
                self.name = entry.name

            def is_dir(self, *, follow_symlinks=True):
                if follow_symlinks:
                    raise AssertionError('Probing the linked directory may cause an access request')
                return self.entry.is_dir(follow_symlinks=False)

            def stat(self, *, follow_symlinks=True):
                if follow_symlinks:
                    raise AssertionError('Access beyond the selected folder')
                return self.entry.stat(follow_symlinks=False)

        class GuardedEntries:
            def __init__(self, fd):
                self.entries = real_scandir(fd)

            def __enter__(self):
                return self

            def __exit__(self, *args):
                self.entries.close()

            def __iter__(self):
                return (Entry(entry) for entry in self.entries)

        with patch.object(tools.os, 'scandir', GuardedEntries):
            self.assertEqual(tools.scan('large', self.folder)['scanned'], 0)

    def test_duplicate_candidates_changed_before_read_are_not_opened_through_links(self):
        import mactools_tools as tools
        parent = self.folder / 'nested'
        parent.mkdir()
        a, b = self.folder / 'original', parent / 'copy'
        a.write_bytes(b'demo')
        b.write_bytes(a.read_bytes())
        before = tools._duplicates

        def swap(root, by_size, skipped):
            parent.rename(self.home / 'outside')
            parent.symlink_to(self.home / 'outside')
            return before(root, by_size, skipped)

        with patch.object(tools, '_duplicates', side_effect=swap):
            result = tools.scan('duplicates', self.folder)
        self.assertEqual(result['total'], 0)
        self.assertGreater(result['skipped'], 0)

    def test_shell_completion_offers_each_new_action_and_real_options(self):
        import shutil
        for shell, executable in [('bash', '/bin/bash'), ('zsh', '/bin/zsh'), ('fish', 'fish')]:
            if not shutil.which(executable):
                continue
            source = self.cli('completion', shell).stdout
            for cmd, expected in [('ma awake ', '30'), ('ma files ', 'duplicates'), ('ma files large --', '--min-size')]:
                with self.subTest(shell=shell, cmd=cmd):
                    if shell == 'fish':
                        invocation = [executable, '--no-config']
                        script = source + '\ncomplete -C "' + cmd + '"'
                    elif shell == 'zsh':
                        invocation = [executable, '-f']
                        script = 'compdef() { :; }\ncompadd() { print -rl -- "$@"; }\n' + source
                        script += '\nwords=(' + cmd + '""); CURRENT=$#words; _mactools_complete'
                    else:
                        invocation = [executable, '--noprofile', '--norc']
                        script = source + '\nCOMP_WORDS=(' + cmd + '""); COMP_CWORD=$((${#COMP_WORDS[@]}-1)); '
                        script += '_mactools_complete; printf "%s\\n" "${COMPREPLY[@]}"'
                    probe = subprocess.run(invocation, env=self.env, input=script, text=True,
                                           capture_output=True, timeout=10)
                    self.assertEqual(probe.returncode, 0, probe.stderr)
                    self.assertIn(expected, probe.stdout.split())
