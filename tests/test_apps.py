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
    mkdir -p "$HOME/.Trash"
    /bin/mv "$1" "$HOME/.Trash/$(basename "$1").fixture"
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

    def plan(self, path, with_data=False):
        plan = apps.AppUninstallPlan([apps._app(str(path))], 30, with_data=with_data)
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

    def test_clean_leftovers_removes_discovered_cache_but_keeps_preferences(self):
        path = self.app()
        cache = self.file('Library/Caches/net.mactools.fixture/payload')
        preferences = self.file('Library/Preferences/net.mactools.fixture.plist')
        plan = self.plan(path)
        plan.preview()
        plan.apply(30, clean_leftovers=True)
        self.assertFalse(path.exists(), self.output)
        self.assertFalse(cache.exists(), self.output)
        self.assertTrue(preferences.exists(), self.output)

    def test_preview_and_apply_only_reviewed_cache_default_keeps_personal_data(self):
        path = self.app()
        cache = self.file('Library/Caches/net.mactools.fixture/payload')
        preferences = self.file('Library/Preferences/net.mactools.fixture.plist')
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
        self.assertTrue(preferences.exists(), self.output)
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
        plan = self.plan(path, with_data=True)
        plan.preview()
        self.assertTrue(preferences.exists())
        plan.apply(30)
        self.assertFalse(preferences.exists(), self.output)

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
