"""End-to-end CLI and isolated install/uninstall lifecycle tests."""
import os
import pty
import re
import select
import shutil
import subprocess
import tempfile
import time
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


class CLI(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory(prefix='ma-cli-')
        self.addCleanup(self.directory.cleanup)
        self.root = Path(self.directory.name)
        self.env = dict(os.environ, XDG_CONFIG_HOME=str(self.root / 'config'),
                        XDG_CACHE_HOME=str(self.root / 'cache'), MACTOOLS_LANG='zh')

    def invoke(self, *args, executable=None, input=None):
        return subprocess.run([str(executable or ROOT / 'bin/ma'), *args], env=self.env,
                              capture_output=True, text=True, input=input, timeout=20)

    def test_help_unknown_and_version(self):
        self.assertIn('maci', self.invoke('--help').stdout)
        self.assertIn('mactools', self.invoke('--version').stdout)
        result = self.invoke('no-such-command')
        self.assertNotEqual(result.returncode, 0)
        self.assertNotIn('Traceback', result.stderr)

    def test_help_colors_only_in_supported_terminals(self):
        plain = self.invoke('--help').stdout
        self.assertNotIn('\033[', plain)
        for lang in ('zh', 'en'):
            for no_color, term, expected in (('', 'xterm-256color', True),
                                             ('1', 'xterm-256color', False),
                                             ('', 'dumb', False)):
                with self.subTest(lang=lang, no_color=no_color, term=term):
                    master, slave = pty.openpty()
                    try:
                        env = dict(self.env, MACTOOLS_LANG=lang, TERM=term, NO_COLOR=no_color)
                        process = subprocess.Popen([str(ROOT / 'bin/ma')], env=env, stdout=slave,
                                                   stderr=subprocess.PIPE)
                        data = bytearray()
                        deadline = time.monotonic() + 20
                        while True:
                            ready = select.select([master], [], [], 0.05)[0]
                            if not ready:
                                if process.poll() is not None:
                                    break
                                if time.monotonic() >= deadline:
                                    process.kill()
                                    process.communicate(timeout=5)
                                    self.fail('help command did not finish')
                                continue
                            try:
                                chunk = os.read(master, 65536)
                            except OSError:
                                break
                            if not chunk:
                                break
                            data.extend(chunk)
                        process.communicate(timeout=5)
                        output = data.decode().replace('\r\n', '\n')
                        self.assertEqual(process.returncode, 0)
                        self.assertEqual('\033[' in output, expected)
                        if expected:
                            self.assertIn('\033[1;36mma install\033[0m firefox', output)
                            self.assertIn('\033[33mmaci\033[0m --formula wget', output)
                            self.assertEqual(set(re.findall(r'\033\[([0-9;]+)m', output)),
                                             {'0', '1', '2', '1;36', '33'})
                        plain_env = dict(env)
                        comparison = subprocess.check_output([str(ROOT / 'bin/ma')], env=plain_env, text=True)
                        self.assertEqual(re.sub(r'\033\[[0-9;]*m', '', output), comparison)
                    finally:
                        os.close(master)
                        if slave is not None:
                            os.close(slave)

    def test_language_persists_for_all_entries(self):
        self.assertEqual(self.invoke('setup', 'en').returncode, 0)
        self.env.pop('MACTOOLS_LANG')
        self.assertIn('Usage:', self.invoke('--help').stdout)
        result = self.invoke('--help', executable=ROOT / 'bin/maci')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.invoke('setup', 'de').returncode, 1)
        self.assertEqual((self.root / 'config/mactools/language').read_text(), 'en\n')

    def test_all_shortcuts_match_dispatcher_help(self):
        for alias, action in {'maci':'install', 'macr':'remove', 'macu':'update',
                              'macd':'doctor', 'macc':'clean', 'maco':'optimize',
                              'macm':'mirror', 'maca':'ai', 'mato':'top'}.items():
            with self.subTest(alias=alias):
                full = self.invoke(action, '--help')
                short = self.invoke('--help', executable=ROOT / 'bin' / alias)
                self.assertEqual(full.returncode, 0, full.stderr)
                self.assertEqual(short.returncode, 0, short.stderr)
                self.assertEqual(full.stdout, short.stdout)

    def test_symlink_launcher_from_unrelated_cwd(self):
        link = self.root / 'renamed-ma'
        link.symlink_to(ROOT / 'bin/ma')
        result = self.invoke('--version', executable=link)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn('mactools', result.stdout)
        shortcut = self.root / 'install-alias'
        shortcut.symlink_to(ROOT / 'bin/maci')
        self.assertEqual(self.invoke('--help', executable=shortcut).stdout,
                         self.invoke('install', '--help').stdout)

    def test_documented_bash_activation_registers_every_command_on_system_bash(self):
        env = dict(self.env, PATH=str(ROOT / 'bin') + os.pathsep + self.env['PATH'])
        for doc in ('USAGE.md', 'USAGE.en.md'):
            with self.subTest(doc=doc):
                snippet = (ROOT / 'docs' / doc).read_text().split('# Bash\n', 1)[1].splitlines()[0]
                self.assertIn('ma completion bash', snippet)
                script = snippet + '\ncomplete -p ma maci macr macu macd macc maco macm maca mato'
                result = subprocess.run(['/bin/bash', '--noprofile', '--norc', '-c', script],
                                        env=env, capture_output=True, text=True, timeout=10)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual(result.stdout.count('_mactools_complete'), 10)

    def test_mirror_completion_contains_public_options_for_command_and_shortcut(self):
        help_text = self.invoke('mirror', '--help').stdout
        expected = set(re.findall(r'--[a-z][a-z-]*', help_text))
        self.assertIn('--shell', expected)
        probes = {
            'bash': (['/bin/bash', '--noprofile', '--norc'],
                     'COMP_WORDS=({cmd} --); COMP_CWORD=$((${#COMP_WORDS[@]}-1)); '
                     '_mactools_complete; printf "%s\\n" "${COMPREPLY[@]}"'),
            'zsh': (['/bin/zsh', '-f'],
                    'words=({cmd} --); CURRENT=$#words; _mactools_complete'),
            'fish': (['fish', '--no-config'], 'complete -C "{cmd} --"'),
        }
        for shell, (argv, probe) in probes.items():
            source = self.invoke('completion', shell).stdout
            if not shutil.which(argv[0]):
                self.assertIn('complete -c macm -l shell', source)
                self.assertIn("from mirror' -l shell", source)
                continue
            if shell == 'zsh':
                source = 'compdef() { :; }\ncompadd() { print -rl -- "$@"; }\n' + source
            for cmd in ('ma mirror', 'macm'):
                with self.subTest(shell=shell, command=cmd):
                    result = subprocess.run(argv, input=source + '\n' + probe.replace('{cmd}', cmd),
                                            env=dict(self.env, HOME=str(self.root)),
                                            capture_output=True, text=True, timeout=10)
                    self.assertEqual(result.returncode, 0, result.stderr)
                    offered = set(re.findall(r'--[a-z][a-z-]*', result.stdout))
                    self.assertFalse(expected - offered, expected - offered)

    def test_completion_parses_without_mutation(self):
        for shell in ('bash', 'zsh', 'fish'):
            result = self.invoke('completion', shell)
            self.assertEqual(result.returncode, 0)
            self.assertIn('maci', result.stdout)
            self.assertIn('maco', result.stdout)
            self.assertIn('mato', result.stdout)
            self.assertIn('min-memory', result.stdout)
            self.assertIn('network-optimization', result.stdout)
            self.assertIn('refresh-index', result.stdout)
            self.assertIn('config-dir', result.stdout)
            self.assertIn('latest', result.stdout)
            self.assertIn('dev', result.stdout)
            if shell in ('bash', 'zsh'):
                parsed = subprocess.run([shell, '-n'], input=result.stdout,
                                        capture_output=True, text=True, timeout=10)
                self.assertEqual(parsed.returncode, 0, parsed.stderr)
        self.assertFalse((self.root / 'config').exists())


@unittest.skipUnless(os.uname().sysname == 'Darwin', 'installer targets macOS')
class Install(unittest.TestCase):
    setUp = CLI.setUp
    invoke = CLI.invoke

    def script(self, name, *args):
        return subprocess.run(['/bin/bash', str(ROOT / name), *args], env=self.env,
                              capture_output=True, text=True, timeout=30)

    def test_installer_and_uninstaller_leave_foreign_names_alone(self):
        target = self.root / 'foreign'
        target.mkdir()
        (target / 'ma').write_text('unrelated')
        (target / 'maci').symlink_to('ma')
        for flags in (['--dry-run'], []):
            result = self.script('uninstall.sh', '--bin-dir', str(target), *flags)
            self.assertNotIn('Remove:', result.stdout)
            self.assertEqual((target / 'ma').read_text(), 'unrelated')
            self.assertTrue((target / 'maci').is_symlink())
        result = self.script('install.sh', '--bin-dir', str(target))
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('--replace-existing', result.stderr)
        self.assertEqual((target / 'ma').read_text(), 'unrelated')
        self.assertTrue((target / 'maci').is_symlink())
        self.assertFalse((target / 'mactools.py').exists())

    def test_piped_installer_does_not_use_the_current_checkout_as_a_source(self):
        env = dict(self.env, MACTOOLS_DOWNLOAD_BASES=ROOT.as_uri())
        target = self.root / 'piped'
        for cwd in (ROOT, self.root):
            with self.subTest(cwd=cwd):
                result = subprocess.run(['/bin/bash', '-s', '--', '--dry-run', '--bin-dir', str(target)],
                                        input=(ROOT / 'install.sh').read_text(), env=env, cwd=cwd,
                                        capture_output=True, text=True, timeout=30)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertNotIn('unbound variable', result.stderr)
                self.assertIn('Download ma\n', result.stdout)
                self.assertFalse(target.exists())

    def test_upgrade_and_removal_preserve_modified_or_replaced_payload(self):
        target = self.root / 'managed'
        self.assertEqual(self.script('install.sh', '--bin-dir', str(target)).returncode, 0)
        (target / 'ma').write_text('edited')
        (target / 'replacement').write_bytes((target / 'macr').read_bytes())
        os.replace(target / 'replacement', target / 'macr')
        (target / 'maci').unlink()
        (target / 'maci').symlink_to('ma')
        self.assertNotEqual(self.script('install.sh', '--bin-dir', str(target)).returncode, 0)
        result = self.script('uninstall.sh', '--bin-dir', str(target))
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual((target / 'ma').read_text(), 'edited')
        self.assertTrue((target / 'macr').is_file())
        self.assertTrue((target / 'maci').is_symlink())
        self.assertFalse((target / 'mactools.py').exists())
        self.assertIn('Preserved', result.stdout)

    def test_lifecycle_custom_path_preserves_unrelated_files(self):
        target = self.root / 'a directory/bin'
        result = self.script('install.sh', '--bin-dir', str(target), '--dry-run')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertFalse(target.exists())
        result = self.script('install.sh', '--bin-dir', str(target))
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertTrue(os.access(target / 'maci', os.X_OK))
        self.assertTrue(os.access(target / 'maco', os.X_OK))
        self.assertTrue(os.access(target / 'mato', os.X_OK))
        self.assertEqual(self.invoke('--help', executable=target / 'mato').returncode, 0)
        self.assertEqual(self.invoke('files', '--help', executable=target / 'ma').returncode, 0)
        self.assertEqual(self.invoke('awake', '--help', executable=target / 'ma').returncode, 0)
        self.assertEqual(self.invoke('--version', executable=target / 'ma').returncode, 0)
        clean = self.invoke('clean', '--dev', '--generate', executable=target / 'ma')
        self.assertEqual(clean.returncode, 0, clean.stderr)
        self.assertIn('xcode-derived', clean.stdout)
        optimize = self.invoke('optimize', '--list', executable=target / 'ma')
        self.assertEqual(optimize.returncode, 0, optimize.stderr)
        self.assertIn('network-optimization', optimize.stdout)
        self.assertTrue((target / 'mactools_apps.py').is_file())
        self.assertTrue((target / 'mactools_optimize.py').is_file())
        (target / 'unrelated').write_text('preserve')
        marker = self.root / 'config/mactools/language'
        marker.parent.mkdir(parents=True)
        marker.write_text('en\n')
        self.assertEqual(self.script('install.sh', '--bin-dir', str(target)).returncode, 0)
        preview = self.script('uninstall.sh', '--bin-dir', str(target), '--dry-run')
        self.assertEqual(preview.returncode, 0)
        self.assertTrue((target / 'ma').exists())
        result = self.script('uninstall.sh', '--bin-dir', str(target))
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertFalse((target / 'ma').exists())
        self.assertFalse((target / 'mactools_cleanup.py').exists())
        self.assertFalse((target / 'mactools_tools.py').exists())
        self.assertFalse((target / 'mactools_mole.zip').exists())
        self.assertFalse((target / 'mactools_optimize.py').exists())
        self.assertFalse((target / 'maco').exists())
        self.assertFalse((target / 'mato').exists())
        self.assertFalse((target / 'mactools_top.py').exists())
        self.assertFalse((target / 'mactools_top_native.py').exists())
        self.assertFalse((target / 'mactools_top_ui.py').exists())
        self.assertEqual((target / 'unrelated').read_text(), 'preserve')
        self.assertEqual(marker.read_text(), 'en\n')

    def test_installer_refuses_directory_collision_before_changing_any_file(self):
        target = self.root / 'bin'
        target.mkdir()
        (target / 'mactools_ai.py').mkdir()
        (target / 'ma').write_text('old version')
        result = self.script('install.sh', '--bin-dir', str(target))
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual((target / 'ma').read_text(), 'old version')
        self.assertFalse((target / 'maci').exists())

    def test_bad_payload_never_overwrites_existing_install(self):
        import shutil
        source = self.root / 'source'
        shutil.copytree(ROOT / 'bin', source / 'bin')
        shutil.copyfile(ROOT / 'install.sh', source / 'install.sh')
        (source / 'bin/mactools_ai.py').write_text('not valid python !')
        target = self.root / 'existing'
        target.mkdir()
        (target / 'ma').write_text('old')
        result = subprocess.run(['/bin/bash', str(source / 'install.sh'), '--bin-dir', str(target)],
                                env=self.env, capture_output=True, text=True, timeout=20)
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual((target / 'ma').read_text(), 'old')
        self.assertEqual(list(target.iterdir()), [target / 'ma'])

    def fail_deployment_at(self, target, name):
        injected = self.root / 'failure-injection'
        injected.mkdir()
        # Fail once. Rollback itself uses real os.replace.
        (injected / 'sitecustomize.py').write_text('''import os
from pathlib import Path
_replace = os.replace
_failed = False
def replace(source, destination, *args, **kwargs):
    global _failed
    source, destination = Path(source), Path(destination)
    if (not _failed and destination.name == os.environ['MACTOOLS_FAIL_AT']
            and destination.parent == Path(os.environ['MACTOOLS_TEST_TARGET'])
            and source.parent.name.startswith('.mactools-stage-')):
        _failed = True
        raise OSError('injected deployment failure')
    return _replace(source, destination, *args, **kwargs)
os.replace = replace
''')
        self.env.update(PYTHONPATH=str(injected), MACTOOLS_TEST_TARGET=str(target), MACTOOLS_FAIL_AT=name)

    def test_failed_upgrade_restores_manifest_and_original_file_identities(self):
        target = self.root / 'upgrade'
        self.assertEqual(self.script('install.sh', '--bin-dir', str(target)).returncode, 0)
        before = {p.name: (p.stat().st_ino, p.read_bytes()) for p in target.iterdir()}
        self.fail_deployment_at(target, '.mactools-install.json')
        result = self.script('install.sh', '--bin-dir', str(target))
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('injected deployment failure', result.stderr)
        self.assertEqual({p.name: (p.stat().st_ino, p.read_bytes()) for p in target.iterdir()}, before)
        self.assertEqual(self.script('uninstall.sh', '--bin-dir', str(target)).returncode, 0)
        self.assertEqual(list(target.iterdir()), [])

    def test_new_file_created_during_staging_is_preserved(self):
        target = self.root / 'during'
        injected = self.root / 'injection'
        injected.mkdir()
        (injected / 'sitecustomize.py').write_text('''import os, shutil
from pathlib import Path
copy = shutil.copyfile
def copyfile(source, destination, *args, **kwargs):
    if Path(destination).name == 'ma':
        (Path(os.environ['MACTOOLS_TEST_TARGET']) / 'ma').write_text('late arrival')
    return copy(source, destination, *args, **kwargs)
shutil.copyfile = copyfile
''')
        self.env.update(PYTHONPATH=str(injected), MACTOOLS_TEST_TARGET=str(target))
        result = self.script('install.sh', '--bin-dir', str(target))
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual((target / 'ma').read_text(), 'late arrival')
        self.assertEqual(list(target.iterdir()), [target / 'ma'])

    def test_concurrent_install_or_uninstall_stops_before_changes(self):
        import fcntl
        target = self.root / 'busy'
        self.assertEqual(self.script('install.sh', '--bin-dir', str(target)).returncode, 0)
        before = {p.name: p.stat().st_ino for p in target.iterdir()}
        fd = os.open(target, os.O_RDONLY | os.O_DIRECTORY)
        self.addCleanup(os.close, fd)
        fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
        for script in ('install.sh', 'uninstall.sh'):
            with self.subTest(script=script):
                result = self.script(script, '--bin-dir', str(target))
                self.assertNotEqual(result.returncode, 0)
                self.assertIn('busy', result.stderr)
                self.assertEqual({p.name: p.stat().st_ino for p in target.iterdir()}, before)

    def test_refuse_resolved_filesystem_root_even_in_preview(self):
        target = self.root / 'root-link'
        target.symlink_to('/', target_is_directory=True)
        for script in ('install.sh', 'uninstall.sh'):
            with self.subTest(script=script):
                result = self.script(script, '--bin-dir', str(target), '--dry-run')
                self.assertNotEqual(result.returncode, 0)
                self.assertIn('root directory', result.stderr)

    def test_mid_deployment_failure_restores_files_and_symlinks(self):
        target = self.root / 'rollback-bin'
        target.mkdir()
        original = self.root / 'original-launcher'
        original.write_text('original executable')
        (target / 'maci').symlink_to(original)
        (target / 'macr').write_text('old remove command')
        self.fail_deployment_at(target, 'macu')
        result = self.script('install.sh', '--bin-dir', str(target), '--replace-existing')
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('injected deployment failure', result.stderr)
        self.assertTrue((target / 'maci').is_symlink())
        self.assertEqual((target / 'maci').readlink(), original)
        self.assertEqual((target / 'macr').read_text(), 'old remove command')
        self.assertEqual({p.name for p in target.iterdir()}, {'maci', 'macr'})

    def test_modified_mole_bundle_never_replaces_installation(self):
        import shutil
        source = self.root / 'bundle-source'
        shutil.copytree(ROOT / 'bin', source / 'bin')
        shutil.copyfile(ROOT / 'install.sh', source / 'install.sh')
        (source / 'bin/mactools_mole.zip').write_bytes(b'broken bundle')
        target = self.root / 'existing-bundle-bin'
        target.mkdir()
        (target / 'ma').write_text('old')
        result = subprocess.run(['/bin/bash', str(source / 'install.sh'), '--bin-dir', str(target)],
                                env=self.env, capture_output=True, text=True, timeout=20)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('Invalid Mole source bundle', result.stderr)
        self.assertEqual((target / 'ma').read_text(), 'old')
        self.assertEqual(list(target.iterdir()), [target / 'ma'])

    def test_installed_mole_runs_without_reference_checkout(self):
        target = self.root / 'standalone-bin'
        result = self.script('install.sh', '--bin-dir', str(target))
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertTrue((target / 'mactools_mole.zip').is_file())
        self.assertTrue((target / 'mactools_apps.py').is_file())
        self.env.update(HOME=str(self.root), MOLE_TEST_NO_AUTH='1')
        result = self.invoke('clean', '--exact', 'frontend-cache', '--dry-run', executable=target / 'ma')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn('Mole', result.stdout)

    def test_cache_purge_preserves_settings_and_unknown_files(self):
        root = self.root / 'cache'
        cache = root / 'mactools'
        cache.mkdir(parents=True)
        alias = self.root / 'alias'
        alias.symlink_to(root)
        self.env.update(XDG_CONFIG_HOME=str(alias), XDG_STATE_HOME=str(root))
        for name in ('language', 'mirror-backup.json', 'mirrors.sh', 'selector-install.json', 'keep'):
            (cache / name).touch()
        for options in (['--dry-run'], []):
            result = self.script('uninstall.sh', '--bin-dir', str(self.root / 'missing'), '--purge-cache', *options)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertIn('SKIP', result.stdout)
            self.assertEqual(len(list(cache.iterdir())), 5)
        self.env.update(XDG_CONFIG_HOME=str(self.root / 'config'), XDG_STATE_HOME=str(self.root / 'state'))
        self.script('uninstall.sh', '--bin-dir', str(self.root / 'missing'), '--purge-cache')
        self.assertEqual(sorted(p.name for p in cache.iterdir()), ['keep', 'language', 'mirror-backup.json', 'mirrors.sh'])

    def test_uninstall_cache_only_removes_mactools_child(self):
        cache = self.root / 'cache/mactools'
        cache.mkdir(parents=True)
        (cache / 'catalog').write_text('data')
        (cache.parent / 'other').write_text('keep')
        result = self.script('uninstall.sh', '--bin-dir', str(self.root / 'not-installed'), '--purge-cache')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertFalse(cache.exists())
        self.assertTrue((cache.parent / 'other').exists())


if __name__ == '__main__':
    unittest.main()
