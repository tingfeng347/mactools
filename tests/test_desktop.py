"""Desktop bridge checks. All writes target temporary homes or test doubles."""
import json
import os
from pathlib import Path
import signal
import subprocess
import sys
import tempfile
import time
from types import SimpleNamespace
import unittest
from unittest.mock import Mock, patch

ROOT = Path(__file__).resolve().parents[1]
BRIDGE = ROOT / 'desktop' / 'Bridge'
ENTRY = BRIDGE / 'mactools_desktop.py'
sys.path[:0] = [str(BRIDGE), str(ROOT / 'bin')]

import monitor
import plans
from mactools_apps import App, AppUninstallPlan, Leftover


class Session(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.home = Path(directory.name).resolve()
        self.env = dict(HOME=str(self.home), TMPDIR=str(self.home), MACTOOLS_LANG='en',
                        PATH=f'{self.home}:/usr/bin:/bin:/usr/sbin:/sbin', LANG='en_US.UTF-8')
        self.cache = self.home / 'Library/Developer/Xcode/DerivedData'

    def setup_cache(self):
        self.cache.mkdir(parents=True)
        target = self.cache / '一个 编译产物'
        target.write_bytes(b'example')
        return target

    def start(self, *args):
        process = subprocess.Popen([sys.executable, '-I', '-B', '-u', str(ENTRY), *args],
                                   env=self.env, cwd='/', stdin=subprocess.PIPE,
                                   stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)

        def close():
            if process.poll() is None:
                process.terminate()
            process.wait(timeout=5)
            for pipe in (process.stdin, process.stdout, process.stderr):
                pipe.close()

        self.addCleanup(close)
        return process

    def run_bridge(self, *args, commands=(), success=True):
        process = self.start(*args)
        stdout, stderr = process.communicate(''.join(json.dumps(cmd) + '\n' for cmd in commands), timeout=15)
        self.assertEqual(success, process.returncode == 0, (stdout[:500], stderr))
        self.assertEqual(stderr, '')
        return [json.loads(line) for line in stdout.splitlines()]

    def test_catalog_is_localized_and_read_only(self):
        en = self.run_bridge('categories')[0]['data']
        self.env['MACTOOLS_LANG'] = 'zh'
        zh = self.run_bridge('categories')[0]['data']
        self.assertEqual([row['id'] for row in en], [row['id'] for row in zh])
        self.assertNotEqual(en[0]['name'], zh[0]['name'])
        self.assertEqual({r['group'] for r in zh}, {'app', 'dev', 'system', 'other'})
        self.assertTrue(all(r['size'] is None for r in en))
        self.assertTrue(plans.MolePlan.interactive_actions.isdisjoint(r['id'] for r in en))
        self.assertEqual(list(self.home.iterdir()), [])

    def test_explicit_request_required_and_no_shell(self):
        for args in (('clean',), ('clean', '../'), ('clean', 'trash', 'trash'),
                     ('install', 'hello'), (';touch', str(self.home / 'file')),
                     ('monitor', 'nan'), ('terminate', '1', '1', '1', '9')):
            with self.subTest(args=args):
                self.assertIn('error', self.run_bridge(*args, success=False)[0])
        self.assertFalse((self.home / 'file').exists())

    def test_protected_locations_require_explicit_extended_scan(self):
        rows = self.run_bridge('categories')[0]['data']
        flags = {r['id']: r['extended'] for r in rows}
        self.assertFalse(flags['user-cache'])
        self.assertFalse(flags['xcode-derived'])
        for name in ('trash', 'mail-downloads', 'group-cache', 'project-cache', 'large-files'):
            self.assertTrue(flags[name])
            for estimate in (True, False):
                with patch.object(plans, 'MolePlan') as engine:
                    with self.assertRaisesRegex(ValueError, 'extended|扩展'):
                        plans.cleanup(Mock(), [name], estimate=estimate)
                    engine.assert_not_called()

    def test_extended_scan_only_on_request(self):
        with patch.object(plans, 'MolePlan', side_effect=RuntimeError('scan started')):
            with self.assertRaisesRegex(RuntimeError, 'scan started'):
                plans.cleanup(Mock(), ['group-cache'], extended=True, estimate=True)

    def test_basic_cache_scan_skips_protected_and_redirected_entries(self):
        for directory in ('Library/Caches', 'Library/Logs'):
            root = self.home / directory
            for name in ('org.fixture.mock', 'com.apple.Mock'):
                folder = root / name
                folder.mkdir(parents=True)
                (folder / 'data').write_bytes(b'foo')
            (root / 'redirected').symlink_to(root / 'com.apple.Mock')
        preview, = self.run_bridge('clean', 'user-cache')
        output = preview['data']['output']
        self.assertIn('org.fixture.mock', output)
        self.assertNotIn('com.apple.Mock', output)
        self.assertNotIn('redirected', output)

    def test_estimates_report_missing_preview_only_failure_and_zero_separately(self):
        self.fake_brew('exit 9')
        tool = self.home / 'npm'
        tool.write_text('#!/bin/sh\necho broken >&2\nexit 9\n')
        tool.chmod(0o700)
        items = self.run_bridge('estimate', 'brew-cache', 'npm-cache', 'xcode-derived', 'ccache')[0]['data']
        self.assertEqual([r['scanState'] for r in items], ['previewOnly', 'failed', 'absent', 'notInstalled'])
        self.assertIn('broken', items[1]['scanError'])
        self.cache.mkdir(parents=True)
        measured = self.run_bridge('estimate', 'xcode-derived')[0]['data'][0]
        self.assertEqual((measured['scanState'], measured['size']), ('measured', 0))
        plan = self.run_bridge('clean', 'ccache', 'xcode-derived')[0]['data']
        self.assertEqual(plan['reviews'], {'ccache': 'skipped', 'xcode-derived': 'included'})

    def test_cache_estimate_reuses_the_measurement_from_this_preview(self):
        import mactools_cleanup
        self.setup_cache()
        with patch.dict(os.environ, self.env), patch('builtins.print'), \
             patch.object(mactools_cleanup, 'cache_size', wraps=mactools_cleanup.cache_size) as measure, \
             patch.object(plans, 'cache_size', side_effect=AssertionError('second traversal')):
            channel = Mock()
            plans.cleanup(channel, ['xcode-derived'], estimate=True)
            self.assertEqual(measure.call_count, 1)
            self.assertEqual(channel.send.call_args.args[0][0]['size'], 7)

    def test_estimate_and_cancel_preserve_cache(self):
        target = self.setup_cache()
        data = self.run_bridge('estimate', 'xcode-derived')[0]['data']
        self.assertEqual(data[0]['size'], 7)
        preview, = self.run_bridge('clean', 'xcode-derived')
        self.assertIn(str(self.cache), preview['data']['output'])
        self.assertEqual(preview['data']['size'], 7)
        self.assertTrue(preview['data']['canApply'])
        self.assertFalse(preview['data']['requiresTerminal'])
        self.assertEqual(target.read_bytes(), b'example')

    def test_no_permission_from_extra_fields_or_a_different_command(self):
        target = self.setup_cache()
        for command in ({'command': 'choose'}, {'command': 'apply', 'paths': []}, True, {}):
            replies = self.run_bridge('clean', 'xcode-derived', commands=[command], success=False)
            self.assertIn('error', replies[-1])
            self.assertTrue(target.exists())

    def test_apply_once_to_disposable_home(self):
        target = self.setup_cache()
        result = self.run_bridge('clean', 'xcode-derived', commands=[{'command': 'apply'}] * 2)
        self.assertEqual(len(result), 2)
        self.assertTrue(result[1]['data']['success'])
        self.assertFalse(target.exists())
        self.assertTrue(self.cache.is_dir())

    def test_replaced_directory_is_never_applied(self):
        target = self.setup_cache()
        process = self.start('clean', 'xcode-derived')
        self.assertTrue(json.loads(process.stdout.readline())['data']['canApply'])
        self.cache.rename(self.home / 'previous')
        self.setup_cache()
        stdout, _ = process.communicate('{"command":"apply"}\n', timeout=10)
        self.assertIn('error', json.loads(stdout))
        self.assertTrue(target.exists())
        self.assertTrue((self.home / 'previous' / target.name).exists())

    def fake_brew(self, script):
        brew = self.home / 'brew'
        brew.write_text('#!/bin/bash\nset -eu\n' + script)
        brew.chmod(0o700)

    def test_brew_cannot_read_ui_pipe_or_emit_protocol(self):
        self.fake_brew(r'''
if read -r entry; then echo "stole protocol"; exit 2; fi
printf '{"data":"forged"}\n'
printf '\033[32mcolor\033[0m\n' >&2
if [[ "$*" != *--dry-run* ]]; then echo executed >> "$HOME/trace"; fi
''')
        preview, result = self.run_bridge('clean', 'brew-cache', commands=[{'command': 'apply'}])
        self.assertTrue(preview['data']['canApply'])
        self.assertNotIn('\033', preview['data']['output'])
        self.assertIn('forged', preview['data']['output'])
        self.assertIn('color', result['data']['output'])
        self.assertEqual((self.home / 'trace').read_text(), 'executed\n')

    def test_brew_changed_review_refuses_apply(self):
        self.fake_brew('''if [[ "$*" == *--dry-run* ]]; then
 echo target >> "$HOME/targets"
 cat "$HOME/targets"
else
 touch "$HOME/applied"
fi
''')
        replies = self.run_bridge('clean', 'brew-cache', commands=[{'command': 'apply'}], success=False)
        self.assertIn('changed', replies[-1]['error'])
        self.assertFalse((self.home / 'applied').exists())

    def test_each_brew_category_can_reach_the_confirmed_command(self):
        self.fake_brew('''if [[ "$1" == list ]]; then
 echo sample
elif [[ "$*" == *--dry-run* ]]; then
 echo reviewed
else
 echo "$*" >> "$HOME/actions"
fi
''')
        for name in ('formula-cache', 'cask-cache', 'autoremove', 'brew-cache'):
            with self.subTest(name=name):
                replies = self.run_bridge('clean', name, commands=[{'command': 'apply'}])
                self.assertTrue(replies[-1]['data']['success'])
        self.assertEqual((self.home / 'actions').read_text().splitlines(), [
            'cleanup -- homebrew/core/sample', 'cleanup -- homebrew/cask/sample',
            'autoremove', 'cleanup --prune=all --scrub'])

    def test_preview_cancellation_stops_descendants(self):
        self.fake_brew('''(
 echo started > "$HOME/started"
 /bin/sleep 0.8
 echo left > "$HOME/orphan"
) &
wait
''')
        child = self.start('clean', 'autoremove')
        deadline = time.monotonic() + 5
        while not (self.home / 'started').exists() and time.monotonic() < deadline:
            time.sleep(0.02)
        self.assertTrue((self.home / 'started').exists())
        child.terminate()
        child.communicate(timeout=5)
        time.sleep(1)
        self.assertFalse((self.home / 'orphan').exists())

    def test_lost_gui_aborts_preview_before_another_tool_starts(self):
        self.fake_brew('''if [[ "$1" == list ]]; then echo sample; exit 0; fi
echo started >> "$HOME/started"
/bin/sleep 0.8
''')
        process = self.start('clean', 'formula-cache', 'autoremove')
        deadline = time.monotonic() + 5
        while not (self.home / 'started').exists() and time.monotonic() < deadline:
            time.sleep(0.02)
        self.assertTrue((self.home / 'started').exists())
        process.stdin.close()
        process.stdout.close()
        process.wait(timeout=4)
        self.assertEqual((self.home / 'started').read_text(), 'started\n')

    def package_fixture(self):
        self.fake_brew(r'''
case "$1" in
    outdated)
        version=$(cat "$HOME/new" 2>/dev/null || echo 2)
        echo '{"formulae":[{"name":"bat","installed_versions":["1"],"current_version":"'"$version"'"},{"name":"curl","installed_versions":["1"],"current_version":"3"}],"casks":[{"name":"bat","installed_versions":["5"],"current_version":"6"}]}' ;;
    info)
        if [[ "$*" = 'info --json=v2 --formula newtool' ]]; then
            version=$(cat "$HOME/new" 2>/dev/null || echo 2)
            echo '{"formulae":[{"name":"newtool","installed":[],"versions":{"stable":"'"$version"'"}}]}'
        elif [[ -f "$HOME/removed" && "$*" = *--formula* ]]; then
            echo '{"formulae":[]}'
        else
            echo '{"formulae":[{"name":"bat","installed":[{"version":"1"}]}],"casks":[{"token":"bat","full_token":"test/tap/bat","installed":"5","artifacts":[{"app":["Fixture.app"]}]}]}'
        fi ;;
    list)
        case "$*" in
            "list --versions --formula bat") if [[ -e "$HOME/noop" || -e "$HOME/fail" ]]; then echo "bat 1"; else echo "bat 2"; fi ;;
            "list --versions --cask test/tap/bat") echo "bat 6" ;;
            "list --versions --formula newtool") echo "newtool 2" ;;
            *) exit 3 ;;
        esac ;;
    formulae) printf 'bat\nnewtool\n' ;;
    casks) echo 'test/tap/bat' ;;
    install|upgrade|uninstall)
        [[ "$HOMEBREW_NO_AUTO_UPDATE" = 1 && "$NONINTERACTIVE" = 1 ]]
        echo "$*" >> "$HOME/actions"
        if [[ "$1" = uninstall ]]; then touch "$HOME/removed"; fi
        [[ ! -e "$HOME/fail" ]] ;;
    *) exit 3 ;;
esac
''')

    def test_install_is_bound_at_enqueue_and_again_at_confirmation(self):
        self.package_fixture()
        item = self.run_bridge('packages-list', 'install')[0]['data'][0]
        def request(row):
            return dict(command='packages', items=[row])
        pinned = self.run_bridge('pin-install', commands=[request(item)])[0]['data'][0]
        self.assertEqual(pinned['target'], '2')
        self.run_bridge('packages', 'install', commands=[request(item)], success=False)
        child = self.start('packages', 'install')
        child.stdin.write(json.dumps(request(pinned)) + '\n')
        child.stdin.flush()
        self.assertTrue(json.loads(child.stdout.readline())['data']['canApply'])
        (self.home / 'new').write_text('7')
        out, _ = child.communicate('{"command":"apply"}\n', timeout=5)
        self.assertIn('2 → 7', json.loads(out)['error'])
        self.run_bridge('pin-install', commands=[request(pinned)], success=False)
        self.assertFalse((self.home / 'actions').exists())

    def test_success_exit_without_version_change_is_not_success(self):
        self.package_fixture()
        item = self.run_bridge('updates')[0]['data'][0]
        cache = self.home / 'Library/Caches/mactools/selector-install-cask.json'
        cache.parent.mkdir(parents=True)
        payload = json.dumps(dict(time=time.time(), brew=str(self.home / 'brew'), sources=['cask'],
                                  rows=['cask\tanother\t1\t-'], apps=[]))
        cache.write_text(payload)
        (self.home / 'noop').touch()
        reply = self.run_bridge('packages', 'update', commands=[
            dict(command='packages', items=[item]), dict(command='apply')])[-1]['data']
        self.assertFalse(reply['success'])
        self.assertEqual(reply['outcomes'][0]['state'], 'unchanged')
        self.assertEqual(cache.read_text(), payload)

    def test_suite_member_change_after_review_cancels_whole_cask(self):
        self.fake_brew("""
case "$1" in
 info)
    if [[ -f "$HOME/changed" ]]; then
        echo '{"casks":[{"token":"suite","installed":"1","artifacts":[{"app":["New.app"]}]}]}'
    else
        echo '{"casks":[{"token":"suite","installed":"1","artifacts":[{"app":["A.app"]},{"app":["B.app"]}]}]}'
    fi ;;
 *) touch "$HOME/unexpected"; exit 1 ;;
esac""")
        row = self.run_bridge('packages-list', 'remove')[0]['data'][0]
        child = self.start('packages', 'remove')
        child.stdin.write(json.dumps(dict(command='packages', items=[row])) + '\n')
        child.stdin.flush()
        review = json.loads(child.stdout.readline())['data']
        self.assertEqual(review['packages'][0]['appTargets'], ['A.app', 'B.app'])
        self.assertIn('B.app', review['output'])
        (self.home / 'changed').touch()
        out, _ = child.communicate('{"command":"apply"}\n', timeout=5)
        self.assertIn('error', json.loads(out))
        self.assertFalse((self.home / 'unexpected').exists())

    def test_only_the_selected_source_is_queried_and_cross_tap_substitution_is_rejected(self):
        self.fake_brew("""
echo "$*" >> "$HOME/queries"
case "$*" in
 'info --json=v2 --formula demo')
    echo '{"formulae":[{"name":"demo","full_name":"another/tap/demo","installed":[],"versions":{"stable":"2"}}]}' ;;
 *) exit 1 ;;
esac""")
        row = dict(name='demo', source='formula', current='-', target='2')
        self.run_bridge('pin-install', commands=[dict(command='packages', items=[row])], success=False)
        self.assertEqual((self.home / 'queries').read_text().splitlines(), ['info --json=v2 --formula demo'])

    def test_partial_upgrade_preserves_verified_members(self):
        self.fake_brew("""
case "$1" in
    outdated) echo '{"formulae":[{"name":"a","installed_versions":["1"],"current_version":"2"},{"name":"b","installed_versions":["1"],"current_version":"2"}],"casks":[]}' ;;
    upgrade) exit 1 ;;
    list) echo 'a 2'; echo 'b 1' ;;
    *) exit 9 ;;
esac""")
        rows = self.run_bridge('updates')[0]['data']
        reply = self.run_bridge('packages', 'update', commands=[
            dict(command='packages', items=rows), dict(command='apply')])[-1]['data']
        self.assertFalse(reply['success'])
        self.assertEqual([o['state'] for o in reply['outcomes']], ['verified', 'failed'])

    def test_software_protects_the_running_app_even_if_client_omits_flag(self):
        bundle = self.home / 'Applications/MacTools.app'
        bundle.mkdir(parents=True)
        self.env['MACTOOLS_DESKTOP_APP'] = str(bundle)
        self.fake_brew("""
case "$1" in
    info) echo '{"casks":[{"token":"demo","installed":"1","artifacts":[{"app":["MacTools.app"],"target":"'"$MACTOOLS_DESKTOP_APP"'"}]}]}' ;;
    outdated) echo '{"casks":[{"name":"demo","installed_versions":["1"],"current_version":"2"}]}' ;;
    *) touch "$HOME/unexpected"; exit 9 ;;
esac""")
        for action in ('remove', 'update'):
            row = self.run_bridge('packages-list', action)[0]['data'][0]
            self.assertTrue(row.pop('protectedApp'))
            self.run_bridge('packages', action, commands=[
                dict(command='packages', items=[row]), dict(command='apply')], success=False)
        self.assertFalse((self.home / 'unexpected').exists())

    def test_icons_only_use_apps_in_local_application_roots(self):
        self.package_fixture()
        fixture = self.home / 'Applications/Fixture.app'
        fixture.mkdir(parents=True)
        entries = self.run_bridge('updates')[0]['data']
        self.assertEqual(entries[2]['appPath'], str(fixture))
        fixture.rename(self.home / 'elsewhere.app')
        fixture.symlink_to(self.home / 'elsewhere.app')
        self.assertNotIn('appPath', self.run_bridge('updates')[0]['data'][2])

    def test_package_preview_is_read_only_and_only_chosen_records_apply(self):
        self.package_fixture()
        rows = self.run_bridge('updates')[0]['data']
        selected = {'command': 'packages', 'items': [rows[0], rows[2]]}
        preview, = self.run_bridge('packages', 'update', commands=[selected])
        self.assertIn('test/tap/bat', preview['data']['output'])
        self.assertEqual(preview['data']['packages'], selected['items'])
        self.assertNotIn('curl', preview['data']['output'])
        self.assertFalse((self.home / 'actions').exists())
        actions = [selected, {'command': 'apply'}, {'command': 'apply'}]
        _, result = self.run_bridge('packages', 'update', commands=actions)
        self.assertTrue(result['data']['success'])
        self.assertEqual((self.home / 'actions').read_text().splitlines(),
                         ['upgrade --formula bat', 'upgrade --cask test/tap/bat'])

    def test_package_selection_rejects_unknown_empty_duplicates_and_stale_versions(self):
        self.package_fixture()
        item = self.run_bridge('updates')[0]['data'][0]
        for items in ([], [item, item], [dict(item, name='--force')], [dict(item, source='cask')],
                      [dict(item, target='10')], [dict(item, name='missing')]):
            self.run_bridge('packages', 'update', commands=[{'command': 'packages', 'items': items},
                            {'command':'apply'}], success=False)
        process = self.start('packages','update')
        process.stdin.write(json.dumps(dict(command='packages',items=[item])) + '\n')
        process.stdin.flush()
        self.assertTrue(json.loads(process.stdout.readline())['data']['canApply'])
        (self.home/'new').write_text('7')
        stdout, _ = process.communicate('{"command":"apply"}\n', timeout=10)
        self.assertIn('error', json.loads(stdout))
        self.assertFalse((self.home/'actions').exists())

    def test_native_catalog_install_remove_and_command_failure(self):
        self.package_fixture()
        for action, expected in [('install', 'newtool'), ('remove', 'bat')]:
            rows = self.run_bridge('packages-list', action)[0]['data']
            self.assertEqual(rows[0]['name'], expected)
            if action == 'install':
                rows = self.run_bridge('pin-install', commands=[dict(command='packages', items=rows)])[0]['data']
                self.assertEqual(rows[0]['target'], '2')
            _, result = self.run_bridge('packages', action, commands=[
                dict(command='packages', items=[rows[0]]), dict(command='apply')])
            self.assertTrue(result['data']['success'])
        self.assertEqual((self.home/'actions').read_text().splitlines(),
                         ['install --formula newtool', 'uninstall --formula bat'])
        (self.home/'fail').touch()
        rows = self.run_bridge('updates')[0]['data']
        _, result = self.run_bridge('packages', 'update', commands=[
            dict(command='packages',items=[rows[0],rows[2]]), dict(command='apply')])
        self.assertFalse(result['data']['success'])
        self.assertEqual([r['state'] for r in result['data']['outcomes']], ['failed', 'notRun'])
        self.assertEqual((self.home/'actions').read_text().splitlines()[-1], 'upgrade --formula bat')

    def test_package_info_is_read_only_and_keeps_the_requested_source(self):
        self.fake_brew(r'''
[[ "$1" = info && "$2" = --json=v2 && "$HOMEBREW_NO_AUTO_UPDATE" = 1 ]]
case "$3 $4" in
  "--cask vendor/apps/demo") echo '{"casks":[{"token":"demo","full_token":"vendor/apps/demo","name":["Demo Editor"],"version":"2.1","desc":"A text editor","homepage":"https://example.org/editor"}]}' ;;
  "--formula demo") echo '{"formulae":[{"name":"demo","versions":{"stable":"1.8"},"homepage":"file:///private"}]}' ;;
  *) exit 5 ;;
esac
''')
        result = self.run_bridge('package-info', 'cask', 'vendor/apps/demo')[0]['data']
        self.assertEqual(result, dict(source='cask', name='vendor/apps/demo', title='Demo Editor',
                                      version='2.1', description='A text editor',
                                      homepage='https://example.org/editor'))
        result = self.run_bridge('package-info', 'formula', 'demo')[0]['data']
        self.assertEqual(result, dict(source='formula', name='demo', title='demo', version='1.8',
                                      description='', homepage=''))

    def test_package_info_rejects_unsafe_arguments_and_wrong_identity(self):
        self.fake_brew("""touch "$HOME/called"
echo '{"casks":[{"token":"demo","full_token":"other/tap/demo"}]}'""")
        for args in (('cask', '--help'), ('shell', 'demo'), ('formula', '../name'),
                     ('cask', 'demo', '--zap'), ('cask', 'https://example.org/')):
            self.run_bridge('package-info', *args, success=False)
        self.assertFalse((self.home / 'called').exists())
        self.run_bridge('package-info', 'cask', 'vendor/apps/demo', success=False)
        self.assertTrue((self.home / 'called').exists())

    def test_doctor_does_not_expose_raw_list_as_summary_rows(self):
        import mactools_desktop
        import mactools_system
        channel = Mock()
        channel.output.return_value = 'full report'
        def run(argv, **kwargs):
            return subprocess.CompletedProcess(argv, 0, 'hidden-package\n' if 'list' in argv else '/usr/local', '')
        with patch.object(mactools_system, 'run', side_effect=run), \
             patch.object(mactools_system, 'brew_path', return_value='/stub/brew'), \
             patch.object(mactools_system, 'cache_dir', return_value=self.home), \
             patch.object(mactools_system, 'fetch', side_effect=TimeoutError('fixture timeout')), \
             patch.dict(os.environ, MACTOOLS_LANG='zh'), patch('builtins.print'):
            mactools_desktop.dispatch(channel, ['doctor'])
        data = channel.send.call_args.args[0]
        self.assertFalse(data['success'])
        self.assertEqual(data['output'], 'full report')
        self.assertNotIn('hidden-package', str(data['checks']))
        self.assertNotIn('mactools catalog cache', {r['id'] for r in data['checks']})
        self.assertEqual(len(data['checks']), len({row['id'] for row in data['checks']}))
        self.assertEqual(data['checks'][0]['status'], 'FAIL')
        self.assertTrue(any('网络' in r['title'] and r['status'] == 'FAIL' for r in data['checks']))

    def test_failed_upgrade_explains_permissions_without_retrying_or_escalating(self):
        self.fake_brew(r'''
case "$1" in
    outdated) echo '{"formulae":[],"casks":[{"name":"sample","installed_versions":["1"],"current_version":"2"}]}' ;;
    info) echo '{"formulae":[],"casks":[{"token":"sample","installed":"1"}]}' ;;
    upgrade)
        [[ "$NONINTERACTIVE" == 1 && "$*" == "upgrade --cask sample" ]]
        echo attempt >> "$HOME/attempts"
        cat "$HOME/problem" >&2
        exit 1 ;;
    *) exit 9 ;;
esac
''')
        fake_sudo = self.home / 'sudo'
        fake_sudo.write_text('#!/bin/sh\ntouch "$HOME/elevated"\n')
        fake_sudo.chmod(0o700)
        rows = self.run_bridge('updates')[0]['data']
        cases = [
            ('Error: Operation not permitted @ /Applications/Sample.app', 'App Management'),
            ('Error: Permission denied @ /Applications/Sample.app', 'App Management'),
            ('Error: Permission denied @ /opt/homebrew/Cellar/sample', 'write access'),
            ('sudo: a terminal is required to read the password', 'administrator'),
            ('Not authorized to send Apple events to Sample. (-1743)', 'Automation'),
            ('Please quit Sample before updating', 'Quit the app'),
            ('Error: Download failed', 'Refresh the list'),
        ]
        for index, (error, hint) in enumerate(cases, 1):
            with self.subTest(error=error):
                (self.home / 'problem').write_text(error)
                _, reply = self.run_bridge('packages', 'update', commands=[
                    dict(command='packages', items=rows), dict(command='apply')])
                self.assertFalse(reply['data']['success'])
                self.assertIn(hint, reply['data']['output'])
                self.assertIn(hint, reply['data']['guidance'])
                self.assertNotIn(error, reply['data']['guidance'])
                self.assertEqual(reply['data'].get('appManagement', False), hint == 'App Management')
                self.assertIn(error, reply['data']['output'])
                self.assertEqual(len((self.home / 'attempts').read_text().splitlines()), index)
                self.assertFalse((self.home / 'elevated').exists())

    def test_offline_updates(self):
        self.fake_brew('''[[ "$1" == outdated && "$2" == --json=v2 ]]
echo '{"formulae":[{"name":"item","installed_versions":["1.0"],"current_version":"2.0"}],"casks":[]}'
''')
        rows = self.run_bridge('updates')[0]['data']
        self.assertEqual(rows, [dict(name='item', current='1.0', target='2.0', source='formula')])

    @unittest.skipUnless(sys.platform == 'darwin', 'uses the native macOS sampler')
    def test_monitor_quits_on_eof_without_command_history(self):
        process = self.start('monitor', '0.5')
        first, second = [json.loads(process.stdout.readline())['data'] for _ in range(2)]
        self.assertIsNone(first['cpu'])
        self.assertIsNotNone(second['cpu'])
        self.assertTrue(second['model'])
        self.assertNotIn('command', second['processes'][0])
        process.communicate(timeout=5)
        self.assertEqual(process.returncode, 0)


class ProcessTests(unittest.TestCase):
    def test_active_device_and_individual_rates_do_not_sum_vpn_traffic(self):
        def rates(total, read, write):
            return dict(received=total, sent=0, read=read, write=write)
        idle = rates(10**9, 0, 0)
        source = dict(memory=None, volumes=[], brand='test', errors=[], gpu={}, cpu=0, processes=[],
                      network=dict(en0=idle, en7=rates(3000, 3000, 0), utun0=rates(4000, 4000, 0)),
                      disks=dict(disk0=idle, disk3=rates(1500, 0, 1500)))
        data = monitor.snapshot('Mac', source)
        self.assertEqual((data['interface'], data['download'], data['disk'], data['diskWrite']),
                         ('en7', 3000, 'disk3', 1500))
        self.assertEqual(data['interfaces']['utun0']['read'], 4000)
        self.assertEqual(data['disks']['disk0']['write'], 0)

    def test_zero_is_a_real_sample_and_missing_is_not_zero(self):
        source = dict(memory=None, network={}, volumes=[], disks={}, brand='test', errors=[],
                      gpu={'utilization': 0}, cpu=0, processes=[])
        value = monitor.snapshot('Mac', source)
        self.assertEqual(value['gpu'], 0)
        self.assertIsNone(value['download'])
        self.assertIsNone(value['diskUsed'])
        source['gpu'] = None
        self.assertIsNone(monitor.snapshot('Mac', source)['gpu'])

    @patch.object(monitor, 'signal_process')
    @patch.object(monitor, 'MacCollector')
    def test_only_an_explicit_identity_and_valid_signal(self, factory, send):
        collector = factory.return_value
        parent = os.getppid()
        for pid in ('1', str(parent), str(os.getpid()), 'false', '1.0', '-7', '0', '4294967298'):
            with self.assertRaises((ValueError, PermissionError)):
                monitor.process_action('terminate', [pid, '20', '10', 'TERM'])
        collector.process.return_value.bsd.ppid = parent
        with self.assertRaises(PermissionError):
            monitor.process_action('terminate', ['999999', '20', '10', 'TERM'])
        send.assert_not_called()
        collector.process.return_value.bsd.ppid = 1
        monitor.process_action('terminate', ['999999', '20', '10', 'KILL'])
        self.assertEqual(send.call_args.args[0].identity, (999999, (20, 10)))
        self.assertEqual(send.call_args.args[1], signal.SIGKILL)

    @patch.object(monitor, 'MacCollector')
    def test_detail_rechecks_identity(self, factory):
        factory.return_value.identity.return_value = (789, (21, 10))
        with self.assertRaises(ProcessLookupError):
            monitor.process_action('detail', ['789', '20', '10'])


class PlanTests(unittest.TestCase):
    def setUp(self):
        self.app = App('key', 'Demo', '1', '/Apps/Demo.app', 'test.demo')
        self.channel = Mock()
        self.channel.read.side_effect = [{'paths': ['/data']}, {'command': 'apply'}]
        self.channel.output.return_value = 'Reviewed targets'
        self.plan = Mock(requires_admin=False, cask_identities=set(), skipped=set())
        self.plan.reviewed_size.return_value = 10
        self.plan.leftovers = {'/data': Leftover('Demo', '/data', True, True, 8)}
        self.plan.apply.return_value = 0
        for symbol, value in (('AppUninstallPlan', self.plan), ('resolve_apps', [self.app]),
                              ('invalidate_selector_cache', None), ('patch_selector_cache', None)):
            obj = patch.object(plans, symbol, return_value=value)
            self.addCleanup(obj.stop)
            obj.start()

    def test_default_preview_uses_only_the_bundle(self):
        self.plan.leftovers = {}
        self.channel.read.side_effect = [{'paths': []}, EOFError]
        with self.assertRaises(EOFError):
            plans.uninstall(self.channel, 'key')
        plans.AppUninstallPlan.assert_called_once_with([self.app], interactive=False, bundle_only=True)
        plans.resolve_apps.assert_called_once_with(['key'], local_only=True)

    def test_reviewed_personal_selection_and_exact_plan(self):
        plans.uninstall(self.channel, 'key', extended=True)
        plans.AppUninstallPlan.assert_called_once_with([self.app], interactive=False, bundle_only=False)
        self.plan.preview.assert_called_once_with(prepare_menu=True)
        self.assertFalse(self.channel.send.call_args_list[0].args[0]['leftovers'][0]['selected'])
        self.assertEqual(self.channel.send.call_args_list[1].args[0]['size'], 18)
        self.plan.choose_leftovers.assert_called_once_with(['/data'])
        self.plan.apply.assert_called_once_with(clean_leftovers=True)
        plans.patch_selector_cache.assert_called_once()
        plans.invalidate_selector_cache.assert_not_called()
        self.plan.close.assert_called_once()

    def test_keep_all_and_close_on_cancel(self):
        self.channel.read.side_effect = [{'paths': []}, EOFError]
        with self.assertRaises(EOFError):
            plans.uninstall(self.channel, 'key')
        self.plan.choose_leftovers.assert_called_once_with([])
        self.plan.apply.assert_not_called()
        self.plan.close.assert_called_once()

    def test_only_verified_cache_is_suggested_and_skipped_paths_are_visible(self):
        self.plan.skipped = {'/unsafe'}
        self.plan.leftovers['/cache'] = Leftover('Demo', '/cache', False, False, 5)
        self.channel.read.side_effect = [{'paths': ['/cache']}, EOFError]
        with self.assertRaises(EOFError):
            plans.uninstall(self.channel, 'key')
        preview, review = [call.args[0] for call in self.channel.send.call_args_list]
        self.assertEqual(preview['skipped'], ['/unsafe'])
        self.assertEqual([p['path'] for p in preview['leftovers'] if p['selected']], ['/cache'])
        self.assertIn('/unsafe', review['output'])
        self.assertEqual(review['size'], 15)
        self.plan.choose_leftovers.assert_called_once_with(['/cache'])
        self.plan.apply.assert_not_called()

    def test_unapproved_leftovers_are_rejected(self):
        for invalid in (['/data', '/data'], ['/elsewhere'], [0], '/data'):
            self.channel.read.side_effect = [{'paths': invalid}]
            with self.assertRaises(ValueError):
                plans.uninstall(self.channel, 'key')
        self.plan.choose_leftovers.assert_not_called()
        self.plan.apply.assert_not_called()

    def test_admin_cannot_be_bypassed(self):
        self.plan.requires_admin = True
        plans.uninstall(self.channel, 'key')
        self.assertFalse(self.channel.send.call_args.args[0]['canApply'])
        self.assertTrue(self.channel.send.call_args.args[0]['requiresTerminal'])
        self.plan.apply.assert_not_called()

    def test_own_bundle_is_excluded(self):
        with patch.dict(os.environ, MACTOOLS_DESKTOP_APP=self.app.path):
            with self.assertRaises(ValueError):
                plans.uninstall(self.channel, 'key')
        plans.AppUninstallPlan.assert_not_called()

    def test_failed_apply_also_invalidates_inventory(self):
        self.plan.apply.side_effect = ValueError('failed')
        with self.assertRaises(ValueError):
            plans.uninstall(self.channel, 'key')
        self.plan.close.assert_called_once()
        plans.invalidate_selector_cache.assert_called_once()

    def test_nested_cache_size_not_counted_twice(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            item = root / 'file'
            item.write_bytes(b'file')
            self.assertEqual(plans._size([root, item, root], float('inf')), 4)
            self.assertIsNone(plans._size([root], 0))

    def test_missing_admin_record_fails_closed(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory)
            (path / 'details.bin').write_bytes(b'invalid\0')
            fake = SimpleNamespace(path=path, reviewed=True, apps=[self.app])
            with self.assertRaises(ValueError):
                AppUninstallPlan.requires_admin.fget(fake)


if __name__ == '__main__':
    unittest.main()
