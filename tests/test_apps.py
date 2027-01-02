"""Native-app Mole adapter tests. All targets live in a disposable HOME.

The harness disables real Homebrew, process/service changes and administrator
access; the Trash sink only renames fixtures under that temporary HOME.
"""
import os
import contextlib
import io
import json
import plistlib
import subprocess
import signal
import time
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / 'bin'))
import mactools_apps as apps


class CaskPathOwnership(unittest.TestCase):
    def test_renamed_app_and_extra_suite_member(self):
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder) / 'Editor Beta.app'
            path.mkdir()
            app = apps._app(str(path))
            item = {'token': 'suite', 'artifacts': [{'app': ['Editor.app'], 'target': str(path)}]}
            for extra in (False, True):
                inventory = json.dumps({'casks': [item]})
                listing = str(path) + ' (12 files)\n'
                if extra:
                    listing += str(path.parent / 'Viewer.app') + '\n'
                with patch.object(apps, '_brew_candidates', return_value=['/fake/brew']), \
                     patch.object(apps, '_brew_capture', side_effect=[inventory, listing]):
                    if extra:
                        with self.assertRaisesRegex(ValueError, 'Viewer.app'):
                            apps._cask_owners([app], 5)
                    else:
                        self.assertEqual(apps._cask_owners([app], 5), {str(path): ('/fake/brew', 'suite')})
                item['artifacts'].append({'app': ['Viewer.app']})

    def test_plain_caskroom_paths_resolve_to_the_installed_app(self):
        with tempfile.TemporaryDirectory(prefix='ma-cask-owner-') as folder:
            root = Path(folder)
            path = root / 'Applications/Editor.app'
            path.mkdir(parents=True)
            app = apps._app(str(path))
            link = root / 'Caskroom/editor/1/Editor.app'
            link.parent.mkdir(parents=True)
            link.symlink_to(path)
            record = {'token': 'editor', 'full_token': 'owner/tap/editor',
                      'artifacts': [{'app': ['Editor.app'], 'target': str(path)}]}
            brew = str(root / 'brew')
            for output in (str(link) + '\n', str(path) + ' (12 files, 1MB)\n'):
                with self.subTest(output=output), \
                     patch.object(apps, '_brew_candidates', return_value=[brew]), \
                     patch.object(apps, '_brew_capture', side_effect=[
                         json.dumps({'casks': [record]}), output]):
                    self.assertEqual(apps._cask_owners([app], 5),
                                     {str(path): (brew, 'owner/tap/editor')})
            # A same-name bundle elsewhere does not prove ownership.
            other = root / 'Other/Editor.app'
            other.mkdir(parents=True)
            with patch.object(apps, '_brew_candidates', return_value=[brew]), \
                 patch.object(apps, '_brew_capture', side_effect=[
                     json.dumps({'casks': [record]}), str(other) + '\n']):
                self.assertEqual(apps._cask_owners([app], 5), {})


@unittest.skipUnless(sys.platform == 'darwin', 'Mole uses macOS stat')
class ReceiptScan(unittest.TestCase):
    def test_large_receipt_finishes_and_caches_only_app_roots(self):
        with tempfile.TemporaryDirectory() as folder:
            home = Path(folder)
            (home / 'fixture.plist').touch()
            receipt = home / 'receipt'
            receipt.write_text('usr/local/share/doc/irrelevant\n' * 250000 +
                               'opt/Example.appdata/Some Tool.APP/Contents/Info.plist\n'
                               '/usr/local/Outer.app/Contents/Helper.app/Contents/Info.plist\n'
                               'usr/local/Outer.app/Contents/MacOS/main\n'
                               'Applications/Standard.app\nopt/Not.appdata/tmp\n')
            env = dict(HOME=folder, PATH='/usr/bin:/bin', TMPDIR=folder, STAT_BSD='/usr/bin/stat',
                       MOLE_PKG_RECEIPT_DB_DIR=folder, MOLE_PKG_RECEIPT_SCAN_TIMEOUT='12',
                       MOLE_PKG_RECEIPT_CACHE_FILE=str(home / 'cache'))
            script = '''
source "$1"
pkgutil() {
    if [[ "$1" == --pkgs ]]; then echo net.mactools.fixture; return; fi
    echo read >> "$HOME/calls"
    cat "$HOME/receipt"
}
pkg_receipt_nonstandard_app_paths --require-complete
pkg_receipt_nonstandard_app_paths --require-complete
'''
            result = subprocess.run(['/bin/bash', '-c', script, 'test',
                                     str(ROOT / 'third_party/mole/lib/core/pkg_receipts.sh')],
                                    env=env, capture_output=True, text=True, timeout=20)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual((home / 'calls').read_text().splitlines(), ['read'])
            self.assertEqual((home / 'cache').read_text().splitlines()[1:],
                             ['/opt/Example.appdata/Some Tool.APP', '/usr/local/Outer.app'])

    def test_partial_receipt_is_not_cached_as_proof_of_absence(self):
        with tempfile.TemporaryDirectory() as folder:
            script = '''
source "$1"
mole_rc_timeout_or_signal() { return 1; }
pkgutil() {
    if [[ "$1" == --pkgs ]]; then echo net.mactools.fixture; return; fi
    echo opt/Example.app
    return 1
}
pkg_receipt_nonstandard_app_paths --require-complete
'''
            cache = Path(folder) / 'cache'
            result = subprocess.run(['/bin/bash', '-c', script, 'test',
                                     str(ROOT / 'third_party/mole/lib/core/pkg_receipts.sh')],
                                    env=dict(HOME=folder, PATH='/usr/bin:/bin', STAT_BSD='/usr/bin/stat',
                                             MOLE_PKG_RECEIPT_CACHE_FILE=str(cache), MOLE_PKG_RECEIPT_DB_DIR=folder),
                                    capture_output=True, text=True, timeout=5)
            self.assertEqual(result.returncode, 2, result.stderr)
            self.assertFalse(cache.exists())


class AppIdentity(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory(prefix='ma-app-id-')
        self.addCleanup(self.temporary.cleanup)
        self.home = Path(self.temporary.name).resolve()
        self.owner_patch = patch.object(apps, '_cask_owners', return_value={})
        self.owner_mock = self.owner_patch.start()
        self.addCleanup(self.owner_patch.stop)

    def app(self, name='测试 App', bundle='net.mactools.fixture'):
        path = self.home / 'Applications' / (name + '.app')
        (path / 'Contents').mkdir(parents=True)
        with (path / 'Contents/Info.plist').open('wb') as stream:
            plistlib.dump({'CFBundleIdentifier': bundle, 'CFBundleShortVersionString': '1.2.3'}, stream)
        return path

    def test_names_and_versions_and_stable_safe_ids(self):
        path = self.app()
        app = apps._app(str(path))
        self.assertEqual(app.name, '测试 App')
        self.assertEqual(app.version, '1.2.3')
        self.assertEqual(app.bundle_id, 'net.mactools.fixture')
        self.assertRegex(app.id, r'^app-[0-9a-f]{64}$')
        self.assertEqual(app.id, apps._app(str(path)).id)

    def test_arbitrary_and_stale_ids_are_rejected(self):
        app = apps._app(str(self.app()))
        with patch.object(apps, 'installed_apps', return_value=[app]):
            self.assertEqual(apps.resolve_apps([app.id]), [app])
            for value in ('$(touch /tmp/no)', 'app-' + 'f' * 64):
                with self.assertRaises(ValueError):
                    apps.resolve_apps([value])

    def test_rejects_symlink_and_protocol_delimiters(self):
        path = self.app()
        symlink = path.with_name('Alias.app')
        symlink.symlink_to(path)
        with self.assertRaises(ValueError):
            apps._app(str(symlink))
        with self.assertRaises(ValueError):
            apps._app(str(path.with_name('bad|app.app')))

    def test_non_dictionary_plist_is_tolerated(self):
        path = self.app()
        with (path / 'Contents/Info.plist').open('wb') as stream:
            plistlib.dump(['not', 'an', 'application', 'dictionary'], stream)
        self.assertEqual(apps._app(str(path)).version, '')

    def test_environment_drops_shell_and_mole_bypasses(self):
        with patch.dict(os.environ, {'BASH_ENV': '/untrusted', 'MOLE_TEST_MODE': '1', 'MOLE_DELETE_MODE': 'permanent'}):
            env = apps._environment()
        self.assertNotIn('BASH_ENV', env)
        self.assertNotIn('MOLE_TEST_MODE', env)
        self.assertNotIn('MOLE_DELETE_MODE', env)

    def test_failed_preview_and_one_shot_apply(self):
        app = apps._app(str(self.app()))
        plan = apps.AppUninstallPlan([app], 5)
        self.addCleanup(plan.close)
        with self.assertRaisesRegex(ValueError, 'Preview'):
            plan.apply(5)
        with patch.object(plan, '_run', side_effect=ValueError('scan failed')):
            with self.assertRaises(ValueError):
                plan.preview()
        self.assertFalse(plan.reviewed)
        plan.reviewed = True
        with patch.object(plan, '_run', return_value=0):
            plan.apply(5)
        self.assertFalse(plan.reviewed)

    def test_app_scan_has_its_own_budget_beyond_brew_query_timeout(self):
        app = apps._app(str(self.app()))
        plan = apps.AppUninstallPlan([app], timeout=0.03)
        self.addCleanup(plan.close)

        def unpack(destination):
            destination.mkdir()
            (destination / 'mactools-apps.sh').write_text(
                'sleep 0.1\n'
                'printf "\\0\\0" > "$3.options"\n'
                'printf "%s\\0" /tmp/fixture.app /tmp parent target tree > "$4"\n'
                'printf "%s\\0" "fixture|/tmp/fixture.app|bundle|0||||false|false|false||" > "$3"\n')

        def launch(argv, env, timeout, interactive=False):
            return subprocess.run(argv, env=env, timeout=timeout, check=True).returncode

        with patch.object(apps, 'unpack_bundle', side_effect=unpack), \
             patch.object(apps, 'run_engine', side_effect=launch):
            plan.preview()
        self.assertTrue(plan.reviewed)
        self.owner_mock.assert_called_once_with([app], 0.03)

    def test_scan_budget_scales_with_unique_apps_and_can_be_configured(self):
        first = apps._app(str(self.app('First')))
        second = apps._app(str(self.app('Second')))
        plan = apps.AppUninstallPlan([first, second, first], scan_timeout=240)
        self.addCleanup(plan.close)
        self.assertEqual(plan.scan_timeout, 480)

    def test_scan_timeout_cannot_authorize_uninstall_or_expose_internal_paths(self):
        app = apps._app(str(self.app()))
        plan = apps.AppUninstallPlan([app], scan_timeout=0.03)
        self.addCleanup(plan.close)
        with patch.object(apps, 'unpack_bundle'), \
             patch.object(apps, 'run_engine', side_effect=subprocess.TimeoutExpired(['/private/internal/engine'], 0.03)):
            with self.assertRaisesRegex(ValueError, '--scan-timeout 240') as failure:
                plan.preview()
        self.assertNotIn('/private/internal', str(failure.exception))
        self.assertFalse(plan.reviewed)
        with self.assertRaisesRegex(ValueError, 'Preview'):
            plan.apply()

    def test_focusing_app_details_never_scans_leftovers(self):
        app = apps._app(str(self.app()))
        with patch.object(apps, 'resolve_apps', return_value=[app]), \
             patch.object(apps, 'AppUninstallPlan') as plan, \
             contextlib.redirect_stdout(io.StringIO()) as output:
            apps.preview_detail(app.id)
        plan.assert_not_called()
        self.assertIn(app.version, output.getvalue())
        self.assertIn(app.path, output.getvalue())


@unittest.skipUnless(sys.platform == 'darwin' and os.geteuid() != 0, 'Mole uses macOS tools and an unprivileged account')
class Engine(AppIdentity):
    def setUp(self):
        super().setUp()
        self.output = ''
        self.env = dict(os.environ, HOME=str(self.home), NO_COLOR='1', MACTOOLS_LANG='en')
        self.env_patch = patch.dict(os.environ, self.env)
        self.env_patch.start()
        self.addCleanup(self.env_patch.stop)
        self.unpack_patch = patch.object(apps, 'unpack_bundle', side_effect=self.unpack)
        self.unpack_patch.start()
        self.addCleanup(self.unpack_patch.stop)
        self.run_patch = patch.object(apps, 'run_engine', side_effect=self.launch)
        self.run_patch.start()
        self.addCleanup(self.run_patch.stop)

    def unpack(self, destination):
        destination.mkdir(parents=True)
        script = destination / 'mactools-apps.sh'
        # No runtime test hook exists in production. Override only in this
        # private fixture wrapper after loading the real upstream functions.
        script.write_text('''#!/bin/bash
source "$MA_APPS_REAL_BRIDGE"
# A concurrent build with both "mactools" and "fixture" in its arguments
# can look like the simulated owner. Keep the real matching and refusal logic,
# but supply a deterministic process list for this disposable home.
_mole_load_process_table() {
    _MOLE_PROCESS_TABLE="1 0 launchd"
    if [[ -f "$HOME/fixture-owner-running" ]]; then
        _MOLE_PROCESS_TABLE="456 1 net.mactools.fixture"
    fi
    return 0
}
uninstall_print_app_search_dirs() { printf '%s\\n' "$HOME/Applications"; }
uninstall_live_bundle_has_other_install() { _MOLE_UNINSTALL_LIVE_SIBLING_FINGERPRINT=""; return 1; }
get_diagnostic_report_paths_for_app() { :; }
find_app_system_files() { :; }
discover_login_item_helper_bundle_ids() { :; }
stop_launch_services() { touch "$HOME/teardown"; }
unregister_app_bundle() { :; }
remove_login_item() { :; }
force_kill_app() { touch "$HOME/quit"; }
ensure_sudo_session() { echo 'NO REAL ADMIN' >&2; return 1; }
_mole_move_to_trash() {
    [[ "$1" == "$HOME/"* && ! -L "$1" ]] || return 1
    local dest="$HOME/.Trash/${1#"$HOME/"}"
    mkdir -p "${dest%/*}"
    /bin/mv "$1" "$dest"
}
_mole_move_to_trash_batch() {
    local p
    _MOLE_TRASH_BATCH_MOVED_PATHS=()
    for p in "$@"; do
        _mole_move_to_trash "$p" || return 1
        _MOLE_TRASH_BATCH_MOVED_PATHS+=("$p")
    done
}
ma_apps_main "$@"
''')

    def launch(self, argv, env, timeout, interactive=False):
        env = dict(env, MA_APPS_REAL_BRIDGE=str(ROOT / 'third_party/mole/mactools-apps.sh'),
                   MOLE_TEST_NO_AUTH='1')
        result = subprocess.run(argv, env=env, stdin=subprocess.DEVNULL,
                                capture_output=True, text=True, timeout=timeout)
        self.output += result.stdout + result.stderr
        return result.returncode

    def file(self, relative):
        path = self.home / relative
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(b'fixture')
        return path

    def plan(self, path, **kwargs):
        plan = apps.AppUninstallPlan([apps._app(str(path))], 30, **kwargs)
        self.addCleanup(plan.close)
        return plan

    def test_inventory_is_fast_without_brew_or_residual_scan(self):
        path = self.app()
        app = apps.installed_apps(15)
        self.assertEqual(len(app), 1, self.output)
        self.assertEqual(app[0].path, str(path))
        self.assertFalse((self.home / 'quit').exists())
        self.assertFalse((self.home / 'teardown').exists())

    def test_apps_only_plan_clears_deletion_lists_but_keeps_identity(self):
        path = self.app()
        plan = self.plan(path)
        record = '|'.join((
            'Fixture', str(path), 'net.mactools.fixture', '10',
            'ENCODED_FILES', 'ENCODED_SYSTEM', 'true', 'true', 'true',
            'owner/tap/fixture', 'ENCODED_DIAG', 'ENCODED_REVIEW', 'HELPERS',
            'guard_login', 'identity', 'original', 'fingerprint', 'info'))
        (plan.path / 'details.bin').write_bytes(os.fsencode(record) + b'\0')
        target = plan._prepare_apps_only_details()
        fields = os.fsdecode(target.read_bytes()[:-1]).split('|')
        self.assertEqual(fields[4], '')
        self.assertEqual(fields[5], '')
        self.assertEqual(fields[6:10], ['true', 'true', 'true', 'owner/tap/fixture'])
        self.assertEqual(fields[10], '')
        self.assertEqual(fields[11:], ['ENCODED_REVIEW', 'HELPERS', 'guard_login',
                                       'identity', 'original', 'fingerprint', 'info'])

    def test_keep_leftovers_uninstalls_only_the_app(self):
        path = self.app()
        cache = self.file('Library/Caches/net.mactools.fixture/payload')
        preferences = self.file('Library/Preferences/net.mactools.fixture.plist')
        plan = self.plan(path)
        plan.preview()
        plan.apply(30, clean_leftovers=False)
        self.assertFalse(path.exists(), self.output)
        self.assertTrue(cache.exists(), self.output)
        self.assertTrue(preferences.exists(), self.output)
        self.assertTrue((self.home / '.Trash').exists(), self.output)

    def test_headless_preview_uses_reviewed_tree_size_and_authorization(self):
        path = self.app()
        contents = self.file('Applications/测试 App.app/Contents/test')
        expected = contents.stat().st_size + (path / 'Contents/Info.plist').stat().st_size
        plan = self.plan(path, interactive=False)
        plan.preview(prepare_menu=True)
        self.assertEqual(plan.reviewed_size(str(path)), expected)
        self.assertFalse(plan.requires_admin)
        plan.choose_leftovers([])
        with patch.object(apps, 'run_engine', wraps=self.launch) as engine:
            plan.apply(30, clean_leftovers=False)
            self.assertFalse(engine.call_args.kwargs['interactive'])
        self.assertFalse(path.exists())
        with self.assertRaises(ValueError):
            plan.reviewed_size(str(path))

    def test_local_inventory_skips_playcover_and_external_volumes(self):
        script = r"""
source "$1"
mole_playcover_apps_dir() { touch "$HOME/playcover-probed"; }
uninstall_print_app_search_dirs
"""
        result = subprocess.run(['/bin/bash', '-c', script, 'test',
                                 str(ROOT / 'third_party/mole/mactools-apps.sh')],
                                env=apps._environment(local_only=True), text=True,
                                capture_output=True, timeout=10, check=True)
        self.assertFalse((self.home / 'playcover-probed').exists())
        self.assertEqual(result.stdout.splitlines(), ['/Applications', str(self.home / 'Applications'),
                                                      '/Library/Input Methods', str(self.home / 'Library/Input Methods')])

    def test_bundle_only_never_probes_other_installations_or_leftovers(self):
        path = self.app('Example')
        keep = self.file('Library/Caches/net.mactools.fixture/data')
        plan = self.plan(path, interactive=False, bundle_only=True)
        original = self.unpack
        def isolate(destination):
            original(destination)
            script = destination / 'mactools-apps.sh'
            source = script.read_text().replace('ma_apps_main "$@"', """
uninstall_live_bundle_has_other_install() { touch "$HOME/scanned"; return 1; }
find_app_files() { touch "$HOME/scanned"; return 1; }
ma_apps_main "$@"
""")
            script.write_text(source)
        apps.unpack_bundle.side_effect = isolate
        plan.preview()
        self.assertFalse(plan.leftovers)
        plan.choose_leftovers([])
        self.assertEqual(plan.apply(30, clean_leftovers=False), 0, self.output)
        self.assertFalse((self.home / 'scanned').exists())
        self.assertTrue(keep.exists())
        self.assertFalse(path.exists())

    def test_headless_uninstall_cannot_start_an_admin_request(self):
        path = self.app()
        plan = self.plan(path, interactive=False)
        plan.preview()
        plan.choose_leftovers([])
        record = plan.path / 'details.bin'
        fields = record.read_bytes().split(b'|')
        fields[7] = b'true'
        record.write_bytes(b'|'.join(fields))
        self.assertTrue(plan.requires_admin)
        with patch.object(apps, 'run_engine') as engine, self.assertRaises(PermissionError):
            plan.apply(30, clean_leftovers=False)
        engine.assert_not_called()
        self.assertTrue(path.is_dir())
        self.assertFalse(plan.reviewed)

    def test_headless_unverifiable_cache_is_kept_and_not_selectable(self):
        path = self.app('draw.io')
        keep = self.file('shared/data')
        link = self.home / 'Library/Caches/net.mactools.fixture'
        link.parent.mkdir(parents=True)
        link.symlink_to(keep.parent)
        pref = self.file('Library/Preferences/net.mactools.fixture.plist')
        plan = self.plan(path, interactive=False)
        plan.preview()
        self.assertEqual(plan.skipped, {str(link)}, self.output)
        self.assertNotIn(str(link), plan.leftovers)
        self.assertFalse(plan.leftovers[str(pref)].selected)
        self.assertEqual(set(plan._approved_identities()), {os.fsencode(path)})
        with self.assertRaisesRegex(ValueError, 'Invalid leftover'):
            plan.choose_leftovers([str(link)])
        self.assertFalse(plan.reviewed)
        plan.preview()
        plan.choose_leftovers([str(pref)])
        self.assertEqual(set(plan._approved_identities()), {os.fsencode(path), os.fsencode(pref)})
        self.assertEqual(plan.apply(30), 0, self.output)
        self.assertTrue(link.is_symlink())
        self.assertEqual(keep.read_bytes(), b'fixture')
        self.assertFalse(pref.exists())

    def test_headless_unreadable_leftovers_do_not_block_verified_app(self):
        path = self.app('draw.io')
        cache = self.file('Library/Caches/net.mactools.fixture/payload').parent
        data = self.file('Library/Application Support/net.mactools.fixture/profile').parent
        for folder in (cache, data):
            folder.chmod(0)
            self.addCleanup(folder.chmod, 0o700)
        if os.access(cache, os.R_OK):
            self.skipTest('Test requires unprivileged directory access.')
        plan = self.plan(path, interactive=False)
        plan.preview()
        self.assertEqual(plan.skipped, {str(cache), str(data)}, self.output)
        self.assertFalse(plan.leftovers)
        plan.choose_leftovers([])
        self.assertEqual(plan.apply(30, clean_leftovers=False), 0, self.output)
        self.assertTrue(cache.exists() and data.exists())

    def test_headless_cache_needs_choice_and_cannot_change_after_preview(self):
        path = self.app('draw.io')
        cache = self.file('Library/Caches/net.mactools.fixture/payload')
        plan = self.plan(path, interactive=False)
        plan.preview()
        self.assertIn(str(cache.parent), plan.leftovers)
        self.assertEqual(set(plan._approved_identities()), {os.fsencode(path)})
        with self.assertRaises(ValueError):
            plan.apply(30)
        self.assertTrue(path.exists() and cache.exists())
        plan.preview()
        cache.write_bytes(b'other data')
        with self.assertRaisesRegex(ValueError, 'changed during selection'):
            plan.choose_leftovers([str(cache.parent)])
        self.assertFalse(plan.reviewed)
        self.assertTrue(path.exists() and cache.exists())

    def test_headless_cannot_skip_unreadable_app(self):
        path = self.app('draw.io')
        folder = self.file('Applications/draw.io.app/Contents/Private/data').parent
        folder.chmod(0)
        self.addCleanup(folder.chmod, 0o700)
        if os.access(folder, os.R_OK):
            self.skipTest('Test requires unprivileged directory access.')
        plan = self.plan(path, interactive=False)
        with self.assertRaises(ValueError):
            plan.preview()
        self.assertFalse(plan.reviewed)
        self.assertIn('Cannot verify the app', self.output)
        self.assertTrue(path.exists())

    def test_preview_formats_all_paths_without_worker_directory_and_respects_interrupts(self):
        paths = [str(self.file('system/record ' + str(i))) for i in range(4)]
        script = r'''
source "$1"
mktemp() {
    if [[ "$1" == "-d" ]]; then return "$FAIL_RC"; fi
    /usr/bin/mktemp "$@"
}
format_uninstall_preview_path() { printf "%s" "$1"; }
_uninstall_print_preview_paths "$2" "  "
'''
        for rc, expected in (('1', 0), ('130', 130), ('143', 143)):
            with self.subTest(rc=rc):
                result = subprocess.run(['/bin/bash', '-c', script, 'test',
                                         str(ROOT / 'third_party/mole/mactools-apps.sh'), '\n'.join(paths)],
                                        env=dict(self.env, TMPDIR=str(self.home), FAIL_RC=rc),
                                        capture_output=True, text=True, timeout=10)
                self.assertEqual(result.returncode, expected, result.stderr)
                self.assertEqual(result.stdout.splitlines(), [] if expected else ['  ' + p for p in paths])

    def test_active_owner_preserves_reviewed_application_cache(self):
        path = self.app()
        cache = self.file('Library/Caches/net.mactools.fixture/payload')
        plan = self.plan(path, with_data=False)
        plan.preview()
        self.file('fixture-owner-running')
        with contextlib.redirect_stdout(io.StringIO()):
            self.assertNotEqual(plan.apply(30, clean_leftovers=True), 0)
        self.assertIn('Kept (app may be active)', self.output)
        self.assertTrue(cache.exists())

    def test_keep_data_removes_discovered_cache_but_keeps_preferences(self):
        path = self.app()
        cache = self.file('Library/Caches/net.mactools.fixture/payload')
        preferences = self.file('Library/Preferences/net.mactools.fixture.plist')
        plan = self.plan(path, with_data=False)
        plan.preview()
        plan.apply(30, clean_leftovers=True)
        self.assertFalse(path.exists(), self.output)
        self.assertFalse(cache.exists(), self.output)
        self.assertTrue(preferences.exists(), self.output)

    def test_default_cleans_only_reviewed_cache_and_own_identifier_data(self):
        path = self.app()
        cache = self.file('Library/Caches/net.mactools.fixture/payload')
        preferences = self.file('Library/Preferences/net.mactools.fixture.plist')
        own = [self.file('Library/' + relative) for relative in (
            'Containers/net.mactools.fixture/Data/account',
            'Application Support/net.mactools.fixture/account',
            'HTTPStorages/net.mactools.fixture.binarycookies',
            'Cookies/net.mactools.fixture.binarycookies',
            'WebKit/net.mactools.fixture/LocalStorage',
            'Saved Application State/net.mactools.fixture.savedState/data',
        )]
        shared = self.file('Library/Application Support/测试 App/account')
        neighbor = self.file('Library/Preferences/net.mactools.fixture.another.plist')
        plan = self.plan(path)
        plan.preview()
        self.assertTrue(path.exists(), self.output)
        self.assertTrue(cache.exists(), self.output)
        self.assertFalse((self.home / 'quit').exists(), self.output)
        self.assertFalse((self.home / 'teardown').exists(), self.output)
        new = self.file('Library/Logs/net.mactools.fixture/new.log')
        plan.apply(30)
        self.assertFalse(path.exists(), self.output)
        self.assertFalse(cache.exists(), self.output)
        self.assertTrue(new.exists(), self.output)
        self.assertFalse(preferences.exists(), self.output)
        self.assertEqual([p for p in own if p.exists()], [], self.output)
        self.assertTrue(shared.exists(), self.output)
        self.assertTrue(neighbor.exists(), self.output)
        self.assertIn('Personal data selected', self.output)
        self.assertIn('Personal data kept', self.output)
        self.assertTrue((self.home / '.Trash').exists(), self.output)
        self.assertFalse((self.home / '.config/mole').exists(), self.output)

    def test_replaced_app_fails_before_teardown(self):
        path = self.app()
        plan = self.plan(path)
        plan.preview()
        path.rename(path.with_name('old.app'))
        path = self.app()
        with self.assertRaises(ValueError):
            plan.apply(30)
        self.assertTrue(path.exists(), self.output)
        self.assertFalse((self.home / 'teardown').exists(), self.output)

    def test_replaced_leftover_is_kept_and_no_app_teardown_occurs(self):
        path = self.app()
        cache = self.file('Library/Caches/net.mactools.fixture/payload')
        plan = self.plan(path)
        plan.preview()
        cache.parent.rename(cache.parent.with_name('moved'))
        cache = self.file('Library/Caches/net.mactools.fixture/fresh')
        with self.assertRaises(ValueError):
            plan.apply(30)
        self.assertTrue(path.exists(), self.output)
        self.assertTrue(cache.exists(), self.output)
        self.assertFalse((self.home / 'teardown').exists(), self.output)

    def test_new_file_inside_reviewed_directory_prevents_removal(self):
        path = self.app()
        cache = self.file('Library/Caches/net.mactools.fixture/payload')
        plan = self.plan(path)
        plan.preview()
        new = self.file('Library/Caches/net.mactools.fixture/new-data')
        with self.assertRaises(ValueError):
            plan.apply(30)
        self.assertTrue(path.exists(), self.output)
        self.assertTrue(cache.exists(), self.output)
        self.assertTrue(new.exists(), self.output)
        self.assertFalse((self.home / 'teardown').exists(), self.output)

    def test_with_data_includes_reviewed_preferences(self):
        path = self.app()
        preferences = self.file('Library/Preferences/net.mactools.fixture.plist')
        named = self.file('Library/Application Support/测试 App/account')
        plan = self.plan(path, with_data=True)
        plan.preview()
        self.assertTrue(preferences.exists())
        plan.apply(30)
        self.assertFalse(preferences.exists(), self.output)
        self.assertFalse(named.exists(), self.output)

    def test_with_data_does_not_preselect_browser_profiles_or_shared_containers(self):
        path = self.app('Helium', 'net.imput.helium')
        profile = self.file('Library/Application Support/net.imput.helium/passwords')
        group = self.file('Library/Group Containers/group.net.imput.helium/documents')
        plan = self.plan(path, with_data=True)
        plan.preview()
        plan.apply(30)
        self.assertTrue(profile.exists(), self.output)
        self.assertTrue(group.exists(), self.output)
        self.assertIn('Application Support/net.imput.helium', self.output)
        self.assertIn('Group Containers/group.net.imput.helium', self.output)

    def test_channel_keeps_shared_support_directory_and_finds_release_data(self):
        path = self.app('MyTool Beta', 'net.mactools.beta')
        self.app('MyTool', 'net.mactools.stable')
        shared = self.file('Library/Application Support/MyTool/account')
        release = self.file('Library/Application Support/net.mactools.beta.stable/session')
        other = self.file('Library/Application Support/net.mactools.beta.unrelated/account')
        plan = self.plan(path, with_data=True)
        plan.preview()
        plan.apply(30)
        self.assertTrue(shared.exists(), self.output)
        self.assertFalse(release.exists(), self.output)
        self.assertTrue(other.exists(), self.output)

    def test_uuid_container_requires_matching_owner_metadata(self):
        path = self.app()
        containers = []
        for i, owner in enumerate(('net.mactools.fixture', 'net.mactools.other')):
            root = f'Library/Containers/12345678-1234-1234-1234-12345678901{i}'
            metadata = self.file(root + '/.com.apple.containermanagerd.metadata.plist')
            metadata.write_bytes(plistlib.dumps({'MCMMetadataIdentifier': owner}))
            containers.append(self.file(root + '/Data/account'))
        plan = self.plan(path, with_data=True)
        plan.preview()
        plan.apply(30)
        self.assertFalse(containers[0].exists(), self.output)
        self.assertTrue(containers[1].exists(), self.output)

    def test_own_extension_needs_embedded_identity_not_a_prefix(self):
        path = self.app()
        info = path / 'Contents/PlugIns/Share.appex/Contents/Info.plist'
        info.parent.mkdir(parents=True)
        info.write_bytes(plistlib.dumps({'CFBundleIdentifier': 'net.mactools.fixture.Share'}))
        own = self.file('Library/Containers/net.mactools.fixture.Share/data')
        unrelated = self.file('Library/Containers/net.mactools.fixture.Other/data')
        plan = self.plan(path)
        plan.preview()
        plan.apply(30)
        self.assertFalse(own.exists(), self.output)
        self.assertTrue(unrelated.exists(), self.output)

    def test_menu_can_keep_cache_and_remove_only_logs_with_keep_data(self):
        path = self.app('MyTool')
        cache = self.file('Library/Caches/net.mactools.fixture/data')
        log = self.file('Library/Logs/net.mactools.fixture/main.log')
        pref = self.file('Library/Preferences/net.mactools.fixture.plist')
        plan = self.plan(path, with_data=False)
        plan.preview()
        self.assertEqual(set(plan.leftovers), {str(cache.parent), str(log.parent)})
        self.assertTrue(all(item.selected for item in plan.leftovers.values()))
        plan.choose_leftovers([str(log.parent)])
        plan.apply(30)
        self.assertTrue(cache.exists(), self.output)
        self.assertTrue(pref.exists(), self.output)
        self.assertFalse(log.exists(), self.output)

    def test_personal_menu_replaces_selection_without_adding_unscanned_files(self):
        path = self.app('MyTool')
        named = self.file('Library/Application Support/MyTool/account')
        pref = self.file('Library/Preferences/net.mactools.fixture.plist')
        plan = self.plan(path)
        plan.preview()
        self.assertFalse(plan.leftovers[str(named.parent)].selected)
        self.assertTrue(plan.leftovers[str(pref)].selected)
        new = self.file('Library/WebKit/net.mactools.fixture/session')
        plan.choose_leftovers([str(named.parent)])
        self.assertTrue(named.exists())
        self.assertTrue(path.exists())
        plan.apply(30)
        self.assertFalse(named.exists(), self.output)
        self.assertTrue(pref.exists(), self.output)
        self.assertTrue(new.exists(), self.output)

    def test_empty_menu_keeps_all_leftovers(self):
        path = self.app('MyTool')
        named = self.file('Library/Application Support/MyTool/account')
        pref = self.file('Library/Preferences/net.mactools.fixture.plist')
        cache = self.file('Library/Caches/net.mactools.fixture/data')
        plan = self.plan(path)
        plan.preview()
        plan.choose_leftovers([])
        plan.apply(30)
        self.assertTrue(named.exists(), self.output)
        self.assertTrue(pref.exists(), self.output)
        self.assertTrue(cache.exists(), self.output)

    def test_invalid_personal_menu_result_invalidates_preview(self):
        path = self.app('MyTool')
        self.file('Library/Application Support/MyTool/account')
        self.file('Library/Preferences/net.mactools.fixture.plist')
        plan = self.plan(path)
        plan.preview()
        with self.assertRaises(ValueError):
            plan.choose_leftovers(['/unscanned'])
        with self.assertRaises(ValueError):
            plan.apply(30)
        self.assertTrue(path.exists())

    def test_unchecked_personal_directory_replacement_invalidates_selection(self):
        app = self.app('MyTool')
        account = self.file('Library/Application Support/MyTool/account')
        folder = account.parent
        plan = self.plan(app)
        plan.preview()
        item = plan.leftovers[str(folder)]
        self.assertFalse(item.selected)
        self.assertEqual(item.size, len(b'fixture'))
        self.assertNotIn(os.fsencode(folder), plan._approved_identities())
        folder.rename(folder.with_name('original'))
        self.file('Library/Application Support/MyTool/new')
        with self.assertRaisesRegex(ValueError, 'changed during selection'):
            plan.choose_leftovers([str(folder)])
        with self.assertRaises(ValueError):
            plan.apply(30)
        self.assertTrue(app.exists())
        self.assertTrue((folder / 'new').exists())

    def test_unchecked_directory_content_change_invalidates_selection(self):
        app = self.app('MyTool')
        folder = self.file('Library/Application Support/MyTool/account').parent
        plan = self.plan(app)
        plan.preview()
        self.file('Library/Application Support/MyTool/extra')
        with self.assertRaisesRegex(ValueError, 'changed during selection'):
            plan.choose_leftovers([str(folder)])
        self.assertFalse(plan.reviewed)

    def test_recheck_reports_recreated_paths_and_never_retries_deletion(self):
        app = self.app('MyTool')
        cache = self.file('Library/Caches/net.mactools.fixture/data')
        self.file('Library/Logs/net.mactools.fixture/log')
        self.file('Library/Application Support/MyTool/account')
        plan = self.plan(app)
        plan.preview()
        apply = plan._run

        def recreate(*args, **kwargs):
            status = apply(*args, **kwargs)
            self.assertFalse(cache.exists())
            self.file('Library/Caches/net.mactools.fixture/new')
            return status

        with patch.object(plan, '_run', side_effect=recreate), contextlib.redirect_stdout(io.StringIO()) as output:
            self.assertEqual(plan.apply(30), 1)
        self.assertIn('Removed 1 · Kept 1 · Check 1', output.getvalue())
        self.assertIn(str(cache.parent), output.getvalue())
        self.assertTrue((cache.parent / 'new').exists())
        self.assertFalse(app.exists())

    def test_recheck_does_not_mistake_access_errors_for_removal(self):
        plan = self.plan(self.app('MyTool'))
        plan._scanned = plan._selected = {'/unreadable'}
        with patch('os.lstat', side_effect=PermissionError), contextlib.redirect_stdout(io.StringIO()) as output:
            self.assertFalse(plan._check_leftovers(True))
        self.assertIn('Could not verify', output.getvalue())
        self.assertIn('Removed 0', output.getvalue())

    def test_personal_menu_cannot_reauthorize_a_replaced_app(self):
        path = self.app('MyTool')
        self.file('Library/Application Support/MyTool/account')
        self.file('Library/Preferences/net.mactools.fixture.plist')
        plan = self.plan(path)
        plan.preview()
        path.rename(path.with_name('previous.app'))
        replacement = self.app('MyTool')
        with self.assertRaisesRegex(ValueError, 'changed during selection'):
            plan.choose_leftovers([next(iter(plan.leftovers))])
        self.assertFalse(plan.reviewed)
        self.assertTrue(replacement.exists())
        self.assertFalse((self.home / 'teardown').exists())

    def test_system_app_is_protected(self):
        path = self.app(bundle='com.apple.finder')
        self.assertEqual(apps.installed_apps(15), [], self.output)
        plan = self.plan(path)
        with self.assertRaises(ValueError):
            plan.preview()
        self.assertTrue(path.exists())

    def test_official_vendor_uninstaller_is_required(self):
        path = self.app('Fixture Security', 'com.crowdstrike.fixture')
        plan = self.plan(path)
        with self.assertRaises(ValueError):
            plan.preview()
        self.assertIn('official CrowdStrike uninstaller', self.output)
        self.assertTrue(path.exists())
        self.assertFalse((self.home / 'teardown').exists())

    def test_cask_identity_is_exported_and_admin_denial_does_not_teardown(self):
        path = self.app()
        plan = self.plan(path)
        # A cask in a read-only parent needs authorization independently of its source.
        path.parent.chmod(0o555)
        self.addCleanup(path.parent.chmod, 0o755)
        self.owner_mock.return_value = {str(path): ('/bin/echo', 'fixture/tap/fixture-cask')}
        plan.preview()
        self.assertIn('Administrator authorization', self.output)
        self.assertEqual(plan.cask_names, {'fixture/tap/fixture-cask'}, self.output)
        self.assertEqual(plan.cask_identities, {('/bin/echo', 'fixture/tap/fixture-cask')})
        self.assertIn('/bin/echo uninstall --cask fixture/tap/fixture-cask', self.output)
        with self.assertRaises(ValueError):
            plan.apply(30)
        self.assertTrue(path.exists())
        self.assertFalse((self.home / 'teardown').exists())

        self.assertIn('NO REAL ADMIN', self.output)

    def test_store_receipt_and_root_owner_do_not_force_admin_for_writable_trash_move(self):
        path = self.app()
        self.file('Applications/测试 App.app/Contents/_MASReceipt/receipt')
        original = self.unpack

        def root_owned(destination):
            original(destination)
            wrapper = destination / 'mactools-apps.sh'
            wrapper.write_text(wrapper.read_text().replace('ma_apps_main "$@"',
                'get_file_owner() { echo root; }\nma_apps_main "$@"'))

        plan = self.plan(path)
        self.assertTrue(plan.apps[0].store)
        with patch.object(apps, 'unpack_bundle', side_effect=root_owned):
            plan.preview()
            self.assertNotIn('Administrator authorization', self.output)
            plan.apply(30)
        self.assertNotIn('NO REAL ADMIN', self.output)
        self.assertFalse(path.exists())

    def test_failed_owner_command_never_falls_back_or_reports_success(self):
        for moved in (True, False):
            path = self.app('Editor' + str(moved))
            brew = self.home / 'fake-brew'
            brew.write_text('#!/bin/bash\nif [[ "$1" == uninstall ]]; then\n' +
                            ('mv "$HOME/Applications/EditorTrue.app" "$HOME/moved"\n' if moved else '') +
                            'exit 1\nfi\n')
            brew.chmod(0o700)
            self.owner_mock.return_value = {str(path): (str(brew), 'owner/tap/editor')}
            plan = self.plan(path)
            plan.preview()
            with self.assertRaises(ValueError):
                plan.apply(30)
            self.assertEqual(path.exists(), not moved)
            self.assertIn('Homebrew uninstall failed', self.output)

    def test_cask_apply_invokes_exact_prefix_and_full_token(self):
        path = self.app()
        artifact = self.home / 'Caskroom/fixture/1/测试 App.app'
        artifact.parent.mkdir(parents=True)
        artifact.symlink_to(path)
        brew = self.home / 'bin' / 'owning-brew'
        brew.parent.mkdir()
        brew.write_text('''#!/bin/bash
set -eu
case "$1" in
    info)
        printf '%s\\n' '{"casks":[{"token":"fixture","full_token":"owner/tap/fixture","artifacts":[{"app":["测试 App.app"]}]}]}'
        ;;
    uninstall)
        [[ "$*" == 'uninstall --cask owner/tap/fixture' ]] || exit 4
        printf '%s\\n' "$@" > "$HOME/cask-command"
        mkdir -p "$HOME/.Trash"
        /bin/mv "$HOME/Applications/测试 App.app" "$HOME/.Trash/cask-fixture"
        ;;
    list)
        if [[ "$*" == 'list --cask owner/tap/fixture' ]]; then
            printf '%s\\n' "$HOME/Caskroom/fixture/1/测试 App.app"
        else
            [[ ! -e "$HOME/Applications/测试 App.app" ]] || echo owner/tap/fixture
        fi
        ;;
    *) exit 5 ;;
esac
''')
        brew.chmod(0o755)
        # Exercise real ownership detection with Homebrew's non-TTY output.
        self.owner_patch.stop()
        plan = self.plan(path)
        with patch.object(apps, '_brew_candidates', return_value=[str(brew)]):
            plan.preview()
            self.assertNotIn('Administrator authorization', self.output)
            self.assertEqual(plan.cask_identities, {(str(brew), 'owner/tap/fixture')})
            plan.apply(30)
        self.assertFalse(path.exists(), self.output)
        self.assertEqual((self.home / 'cask-command').read_text().splitlines(),
                         ['uninstall', '--cask', 'owner/tap/fixture'])


class QueryLifetime(unittest.TestCase):
    def test_brew_ownership_timeout_stops_background_worker(self):
        with tempfile.TemporaryDirectory(prefix='ma-owner-timeout-') as folder:
            marker = Path(folder) / 'late'
            with self.assertRaises(subprocess.TimeoutExpired):
                apps._brew_capture('/bin/bash', ['-c', '(sleep 0.3; touch "$1") & wait', '_', str(marker)], 0.03)
            time.sleep(0.4)
            self.assertFalse(marker.exists())

    def test_fzf_preview_cancellation_stops_background_ownership_query(self):
        with tempfile.TemporaryDirectory(prefix='ma-owner-cancel-') as folder:
            ready, marker = Path(folder) / 'ready', Path(folder) / 'late'
            code = """import sys
sys.path.insert(0, sys.argv[1])
import mactools_apps as apps
apps._brew_capture('/bin/bash', ['-c', 'touch "$1"; (sleep 0.5; touch "$2") & wait', '_', sys.argv[2], sys.argv[3]], 10)
"""
            process = subprocess.Popen([sys.executable, '-c', code, str(ROOT / 'bin'), str(ready), str(marker)])
            try:
                deadline = time.monotonic() + 5
                while not ready.exists() and time.monotonic() < deadline:
                    time.sleep(0.01)
                self.assertTrue(ready.exists())
                process.send_signal(signal.SIGTERM)
                self.assertEqual(process.wait(timeout=5), 143)
                time.sleep(0.6)
                self.assertFalse(marker.exists())
            finally:
                if process.poll() is None:
                    process.kill()
                process.wait()


class CaskOwnership(unittest.TestCase):
    def app(self):
        return apps.App('app-' + 'a' * 64, 'Fixture', '1', '/Applications/Fixture.app', 'net.fixture')

    def inventory(self, token):
        return json.dumps({'casks': [{'full_token': token, 'token': 'fixture',
                                     'artifacts': [{'app': ['Fixture.app']}]}]})

    def test_uses_exact_artifact_owner_and_full_tap_identity(self):
        def capture(brew, arguments, timeout):
            if arguments[0] == 'info':
                return self.inventory('first/tap/fixture' if brew == '/first/brew' else 'second/tap/fixture')
            return ('/Applications/Fixture.app (3 files)\n' if brew == '/first/brew'
                    else '/elsewhere/Fixture.app (3 files)\n')
        with patch.object(apps, '_brew_candidates', return_value=['/first/brew', '/second/brew']), \
                patch.object(apps, '_brew_capture', side_effect=capture) as queried:
            owners = apps._cask_owners([self.app()], 10)
        self.assertEqual(owners, {'/Applications/Fixture.app': ('/first/brew', 'first/tap/fixture')})
        self.assertIn(('/second/brew', ['list', '--cask', 'second/tap/fixture'], 10),
                      [call.args for call in queried.call_args_list])

    def test_ambiguous_two_prefix_ownership_is_refused(self):
        def capture(brew, arguments, timeout):
            return self.inventory('fixture') if arguments[0] == 'info' else '/Applications/Fixture.app (3 files)\n'
        with patch.object(apps, '_brew_candidates', return_value=['/first/brew', '/second/brew']), \
                patch.object(apps, '_brew_capture', side_effect=capture):
            with self.assertRaises(ValueError):
                apps._cask_owners([self.app()], 10)

    def test_missing_brew_supports_native_apps(self):
        with patch.object(apps, '_brew_candidates', return_value=[]), \
                patch.object(apps, '_brew_capture', side_effect=AssertionError('queried brew')):
            self.assertEqual(apps._cask_owners([self.app()], 10), {})


class StoreOrigin(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory(prefix='ma-app-store-')
        self.addCleanup(self.temporary.cleanup)
        self.home = Path(self.temporary.name).resolve()

    def app(self, name='Store App'):
        path = self.home / 'Applications' / (name + '.app')
        (path / 'Contents').mkdir(parents=True)
        with (path / 'Contents/Info.plist').open('wb') as stream:
            plistlib.dump({'CFBundleIdentifier': 'net.mactools.' + name, 'CFBundleShortVersionString': '2.0'}, stream)
        return path

    def test_mas_receipt_marks_the_store_build(self):
        path = self.app()
        self.assertFalse(apps._app(str(path)).store)
        (path / 'Contents/_MASReceipt').mkdir()
        (path / 'Contents/_MASReceipt/receipt').write_bytes(b'receipt')
        self.assertTrue(apps._app(str(path)).store)

    def test_missing_receipt_is_not_a_store_build(self):
        path = self.app()
        (path / 'Contents/_MASReceipt').mkdir()
        # An empty marker proves nothing; the receipt file is the signal.
        self.assertFalse(apps._app(str(path)).store)

    def test_admin_hint_matches_mole_trash_parent_permissions(self):
        path = self.app()
        app = apps._app(str(path))
        self.assertFalse(apps.needs_admin(app))
        path.parent.chmod(0o555)
        self.addCleanup(path.parent.chmod, 0o755)
        self.assertTrue(apps.needs_admin(app))


if __name__ == '__main__':
    unittest.main()
