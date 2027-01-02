import argparse
import contextlib
import http.server
import io
import json
import os
import shutil
import socketserver
import subprocess
import sys
import tempfile
import threading
import time
import unittest
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'bin'))
import mactools_mirror as mirror


PAYLOAD = b'mactools bounded reference bottle\x00' * 2048


class Handler(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path == '/headers':
            try:
                self.wfile.write(b'HTTP/1.0 200 OK\r\n')
                for _ in range(12):
                    time.sleep(0.06)
                    self.wfile.write(b'X-Test: value\r\n')
                self.wfile.write(b'\r\n')
            except OSError:
                pass
            return
        if self.path == '/bad/hello.bottle.tar.gz':
            payload = b'tampered'
        elif self.path == '/404/hello.bottle.tar.gz':
            self.send_error(404)
            return
        elif self.path.endswith('/formula/hello.json'):
            payload = json.dumps({'name': 'hello', 'bottle': {'stable': {'files': {'arm64_tahoe': {'sha256': mirror.digest(PAYLOAD)}}}}}).encode()
        else:
            payload = PAYLOAD
        self.send_response(200)
        if self.path in ('/drip', '/stall', '/exact-then-stall', '/short'):
            self.send_header('Content-Length', '12')
            self.end_headers()
            try:
                if self.path == '/drip':
                    for _ in range(12):
                        self.wfile.write(b'x')
                        self.wfile.flush()
                        time.sleep(0.06)
                elif self.path == '/short':
                    self.wfile.write(b'x')
                else:
                    if self.path == '/exact-then-stall':
                        time.sleep(0.16)
                        self.wfile.write(b'x' * 11)
                        self.wfile.flush()
                    time.sleep(1)
            except OSError:
                pass  # Client closed the connection at its deadline.
            return
        self.send_header('Content-Length', str(len(payload)))
        self.end_headers()
        self.wfile.write(payload)

    def log_message(self, *args):
        pass


class Server(socketserver.ThreadingMixIn, http.server.HTTPServer):
    daemon_threads = True


class MirrorTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.server = Server(('127.0.0.1', 0), Handler)
        cls.thread = threading.Thread(target=cls.server.serve_forever, daemon=True)
        cls.thread.start()
        cls.url = 'http://127.0.0.1:' + str(cls.server.server_port)

    @classmethod
    def tearDownClass(cls):
        cls.server.shutdown()
        cls.server.server_close()
        cls.thread.join()

    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.root = Path(self.temp.name)
        self.args = argparse.Namespace(config_dir=str(self.root / 'config'), state_dir=str(self.root / 'state'), yes=True, force=False, dry_run=False, timeout=1, limit=8, mirror=[self.url + '/good', self.url + '/bad'], shell='sh')
        self.sample = {'url': self.url + '/official', 'filename': 'hello.bottle.tar.gz', 'sha256': mirror.digest(PAYLOAD), 'bytes': len(PAYLOAD)}

    def tearDown(self):
        self.temp.cleanup()

    def test_download_deadline_covers_slow_chunks_stalls_and_last_byte_check(self):
        for route, limit in (('/headers', 12), ('/drip', 12), ('/stall', 12), ('/exact-then-stall', 11)):
            with self.subTest(route=route):
                started = time.monotonic()
                with self.assertRaisesRegex(TimeoutError, 'timed out'):
                    mirror.fetch(self.url + route, timeout=0.24, limit=limit)
                self.assertLess(time.monotonic() - started, 0.37)

    def test_download_limit_allows_exact_size_rejects_truncation_and_allows_probes(self):
        self.assertEqual(mirror.fetch(self.url, timeout=1, limit=len(PAYLOAD)), PAYLOAD)
        with self.assertRaisesRegex(ValueError, 'size limit'):
            mirror.fetch(self.url, limit=len(PAYLOAD) - 1)
        self.assertEqual(mirror.fetch(self.url, limit=1024, partial=True), PAYLOAD[:1024])
        with self.assertRaisesRegex(OSError, 'incomplete'):
            mirror.fetch(self.url + '/short', limit=12)

    def test_real_local_download_hash_speed_and_rejection(self):
        with patch.object(mirror, 'reference', return_value=self.sample):
            results = mirror.benchmark(self.args)
        self.assertEqual([r['ok'] for r in results], [True, False])
        self.assertGreater(results[0]['bytes_per_second'], 0)
        self.assertEqual(results[0]['bytes'], len(PAYLOAD))
        self.assertIn('SHA-256', results[1]['error'])
        failed = mirror.measure('missing', self.url + '/404', self.sample, 1)
        self.assertFalse(failed['ok'])

    def test_original_restored_exactly_and_mode_preserved(self):
        target = self.root / 'config' / 'mirrors.sh'
        target.parent.mkdir()
        original = b'# custom\r\nexport HOMEBREW_API_DOMAIN="old"\r\n'
        target.write_bytes(original)
        target.chmod(0o640)
        applied = mirror.apply(self.args, self.url)
        self.assertEqual(applied['action'], 'applied')
        self.assertTrue(Path(applied['backup']).exists())
        self.assertIn('source ', applied['source'])
        mirror.restore(self.args)
        self.assertEqual(target.read_bytes(), original)
        self.assertEqual(target.stat().st_mode & 0o777, 0o640)
        self.assertFalse((self.root / 'state' / 'mirror-backup.json').exists())

    def test_new_fragment_removed_on_restore(self):
        mirror.apply(self.args, self.url)
        output = mirror.restore(self.args)
        self.assertFalse((self.root / 'config' / 'mirrors.sh').exists())
        self.assertTrue(output['source'].startswith('unset '))

    def test_shell_auto_detection_and_explicit_override(self):
        self.args.shell = 'auto'
        with patch.dict(os.environ, SHELL='/custom/bin/fish'):
            self.assertEqual(mirror.config_target(self.args).name, 'mirrors.fish')
            self.assertEqual(mirror.backup_target(self.args).name, 'mirror-backup-fish.json')
            self.args.shell = 'sh'
            self.assertEqual(mirror.config_target(self.args).name, 'mirrors.sh')
            self.assertEqual(mirror.backup_target(self.args).name, 'mirror-backup.json')

    @unittest.skipUnless(shutil.which('fish'), 'host fish unavailable')
    def test_fish_fragment_activation_and_restore_use_real_shell(self):
        self.args.shell = 'fish'
        self.args.config_dir = str(self.root / 'config with spaces')
        applied = mirror.apply(self.args, self.url)
        variables = ('HOMEBREW_ARTIFACT_DOMAIN', 'HOMEBREW_ARTIFACT_DOMAIN_NO_FALLBACK',
                     'HOMEBREW_BOTTLE_DOMAIN', 'HOMEBREW_API_DOMAIN')

        def environment(command):
            result = subprocess.run(['fish', '--no-config', '-c', command + '; env'],
                                    env=dict(os.environ, **{key: 'old' for key in variables}),
                                    capture_output=True, text=True, timeout=5)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(result.stderr, '')
            return dict(line.split('=', 1) for line in result.stdout.splitlines()
                        if line.partition('=')[0] in variables)

        self.assertEqual(environment(applied['source']), {
            'HOMEBREW_BOTTLE_DOMAIN': self.url,
            'HOMEBREW_API_DOMAIN': self.url + '/api',
        })
        restored = mirror.restore(self.args)
        self.assertFalse(Path(applied['path']).exists())
        self.assertEqual(environment(restored['source']), {
            'HOMEBREW_ARTIFACT_DOMAIN': 'old',
            'HOMEBREW_ARTIFACT_DOMAIN_NO_FALLBACK': 'old',
        })

    def test_restore_refuses_modified_config_unless_force(self):
        mirror.apply(self.args, self.url)
        target = self.root / 'config' / 'mirrors.sh'
        target.write_bytes(b'# user edit\n')
        with self.assertRaisesRegex(ValueError, 'changed since apply'):
            mirror.restore(self.args)
        self.assertEqual(target.read_bytes(), b'# user edit\n')
        self.args.force = True
        mirror.restore(self.args)
        self.assertFalse(target.exists())

    def test_dry_run_has_no_writes_or_confirmation(self):
        self.args.dry_run = True
        with patch.object(mirror, 'confirm', side_effect=AssertionError('confirmation in preview')):
            self.assertEqual(mirror.apply(self.args, self.url)['action'], 'preview')
        self.assertEqual(list(self.root.iterdir()), [])

    def test_restore_preview_no_change(self):
        mirror.apply(self.args, self.url)
        target = self.root / 'config' / 'mirrors.sh'
        original = target.read_bytes()
        self.args.dry_run = True
        self.assertEqual(mirror.restore(self.args)['action'], 'restore-preview')
        self.assertEqual(target.read_bytes(), original)
        self.assertTrue((self.root / 'state' / 'mirror-backup.json').exists())

    def test_validation_failure_rolls_back_config_and_backup(self):
        mirror.apply(self.args, self.url)
        target = self.root / 'config' / 'mirrors.sh'
        manifest = self.root / 'state' / 'mirror-backup.json'
        before, backup = target.read_bytes(), manifest.read_bytes()
        with patch.object(mirror, 'validate_fragment', side_effect=ValueError('invalid')):
            with self.assertRaisesRegex(ValueError, 'invalid'):
                mirror.apply(self.args, self.url + '/second')
        self.assertEqual(target.read_bytes(), before)
        self.assertEqual(manifest.read_bytes(), backup)

    def test_symlink_refusal_does_not_change_external_file(self):
        target = self.root / 'config' / 'mirrors.sh'
        target.parent.mkdir()
        outside = self.root / 'outside'
        outside.write_bytes(b'keep')
        target.symlink_to(outside)
        with self.assertRaisesRegex(ValueError, 'non-regular'):
            mirror.apply(self.args, self.url)
        self.assertEqual(outside.read_bytes(), b'keep')

    def test_corrupt_backup_refused(self):
        target = self.root / 'config' / 'mirrors.sh'
        target.parent.mkdir()
        target.write_bytes(b'keep')
        mirror.apply(self.args, self.url)
        manifest = self.root / 'state' / 'mirror-backup.json'
        data = json.loads(manifest.read_bytes())
        data['original'] = 'dGFtcGVyZWQ='
        manifest.write_text(json.dumps(data))
        with self.assertRaisesRegex(ValueError, 'checksum mismatch'):
            mirror.restore(self.args)

    def test_malformed_backup_schema_clear_error(self):
        mirror.apply(self.args, self.url)
        manifest = self.root / 'state' / 'mirror-backup.json'
        target = self.root / 'config' / 'mirrors.sh'
        original = target.read_bytes()
        for payload in ([], None, {}, {'version': 1}):
            with self.subTest(payload=payload):
                manifest.write_text(json.dumps(payload))
                with self.assertRaisesRegex(ValueError, 'manifest schema'):
                    mirror.restore(self.args)
                self.assertEqual(target.read_bytes(), original)

    def test_bad_urls_rejected(self):
        for value in ('file:///tmp/a', 'https://user:pass@host/path', 'https://host/a?b=1', 'https://host/a\nexport X=1'):
            with self.assertRaises(ValueError):
                mirror.normalize(value)

    def test_bare_mirror_offers_apply_and_bare_json_tests_only(self):
        results = [{'url': self.url + '/good', 'name': 'local', 'ok': True, 'bytes': len(PAYLOAD), 'bytes_per_second': 100, 'sha256': mirror.digest(PAYLOAD)}]
        with patch.object(mirror, 'benchmark', return_value=results), patch.object(mirror, 'apply', return_value={'action': 'cancelled'}) as apply, contextlib.redirect_stdout(io.StringIO()):
            self.assertEqual(mirror.main([]), 0)
            apply.assert_called_once()
        with patch.object(mirror, 'benchmark', return_value=results), patch.object(mirror, 'apply', side_effect=AssertionError('test must not apply')), contextlib.redirect_stdout(io.StringIO()):
            self.assertEqual(mirror.main(['--json']), 0)
            self.assertEqual(mirror.main(['test']), 0)

    def test_auto_falls_back_in_speed_order_without_accepting_failed_bottles(self):
        results = [dict(name=str(speed), url=self.url + '/' + str(speed), ok=speed != 500,
                        bytes_per_second=speed, sha256=self.sample['sha256'])
                   for speed in (500, 400, 300, 200, 100)]
        good = json.dumps({'name': 'hello', 'bottle': {'stable': {'files': {
            'arm64': {'sha256': self.sample['sha256']}}}}}).encode()
        bad = good.replace(self.sample['sha256'].encode(), b'0' * 64)
        with patch.object(mirror, 'benchmark', return_value=results), \
             patch.object(mirror, 'fetch', side_effect=[TimeoutError('timeout'), bad, good]) as fetch, \
             patch.object(mirror, 'apply', return_value={'action': 'preview'}) as apply, \
             contextlib.redirect_stdout(io.StringIO()) as output:
            self.assertEqual(mirror.main(['auto', '--dry-run', '--json', '--timeout', '1']), 0)
        self.assertEqual([c.args[0] for c in fetch.call_args_list],
                         [f'{self.url}/{speed}/api/formula/hello.json' for speed in (400, 300, 200)])
        self.assertTrue(all(0 < c.kwargs['timeout'] <= 1 for c in fetch.call_args_list))
        self.assertEqual(apply.call_args.args[1], self.url + '/200')
        report = json.loads(output.getvalue())['results']
        self.assertIn('api_error', report[1])
        self.assertIn('api_error', report[2])
        self.assertEqual(list(self.root.iterdir()), [])

    def test_auto_all_apis_failing_leaves_configuration_untouched(self):
        results = [dict(name=name, url=self.url + '/' + name, ok=True,
                        sha256=self.sample['sha256']) for name in ('first', 'second')]
        with patch.object(mirror, 'benchmark', return_value=results), \
             patch.object(mirror, 'fetch', side_effect=[b'bad-json', OSError('unavailable')]), \
             patch.object(mirror, 'apply') as apply:
            with self.assertRaisesRegex(ValueError, 'API validation failed.*first.*second'):
                mirror.main(['auto', '--yes', '--config-dir', self.args.config_dir,
                             '--state-dir', self.args.state_dir])
            apply.assert_not_called()
        self.assertEqual(list(self.root.iterdir()), [])

    def test_auto_rejects_bad_api_before_writing(self):
        results = [{'url': self.url + '/good', 'name': 'local', 'ok': True, 'bytes': len(PAYLOAD), 'bytes_per_second': 100, 'sha256': mirror.digest(PAYLOAD)}]
        with patch.object(mirror, 'benchmark', return_value=results), patch.object(mirror, 'fetch', return_value=b'{}'), patch.object(mirror, 'apply', side_effect=AssertionError('invalid API must not apply')), contextlib.redirect_stdout(io.StringIO()):
            with self.assertRaisesRegex(ValueError, 'API validation failed'):
                mirror.main(['auto'])

    def test_null_api_schema_is_clear_error(self):
        results = [{'url': self.url + '/good', 'name': 'local', 'ok': True, 'sha256': mirror.digest(PAYLOAD)}]
        for payload in (b'null', b'[]', b'{"bottle":null}'):
            with patch.object(mirror, 'benchmark', return_value=results), patch.object(mirror, 'fetch', return_value=payload):
                with self.assertRaisesRegex(ValueError, 'API validation failed'):
                    mirror.main(['auto'])

    def test_auto_preview_with_local_server_is_read_only(self):
        with patch.object(mirror, 'reference', return_value=self.sample), contextlib.redirect_stdout(io.StringIO()) as output:
            self.assertEqual(mirror.main(['auto', '--mirror', self.url + '/good', '--config-dir', self.args.config_dir, '--state-dir', self.args.state_dir, '--dry-run', '--json']), 0)
        data = json.loads(output.getvalue())
        self.assertEqual(data['action'], 'preview')
        self.assertEqual(list(self.root.iterdir()), [])

    def test_official_reference_hash_and_filename(self):
        metadata = {'versions': {'stable': '2.12.2'}, 'revision': 1, 'bottle': {'stable': {'rebuild': 2, 'files': {'arm64_tahoe': {'sha256': mirror.digest(PAYLOAD), 'url': mirror.OFFICIAL_BOTTLES + '/hello/blobs/sha256:' + mirror.digest(PAYLOAD)}}}}}
        with patch.object(mirror.platform, 'machine', return_value='arm64'), patch.object(mirror, 'fetch', return_value=json.dumps(metadata).encode()), patch.object(mirror, 'bottle_fetch', return_value=PAYLOAD):
            sample = mirror.reference(1)
        self.assertEqual(sample['filename'], 'hello-2.12.2_1.arm64_tahoe.bottle.2.tar.gz')
        with patch.object(mirror.platform, 'machine', return_value='arm64'), patch.object(mirror, 'fetch', return_value=json.dumps(metadata).encode()), patch.object(mirror, 'bottle_fetch', return_value=b'tampered'):
            with self.assertRaisesRegex(ValueError, 'checksum mismatch'):
                mirror.reference(1)

    def test_invalid_official_metadata_clear_error(self):
        with patch.object(mirror, 'fetch', return_value=b'{}'):
            with self.assertRaisesRegex(ValueError, 'Invalid official'):
                mirror.reference(1)

    def test_reference_prefers_native_and_falls_back_to_other_macos_architecture(self):
        entry = {'sha256': mirror.digest(PAYLOAD),
                 'url': mirror.OFFICIAL_BOTTLES + '/hello/blobs/sha256:' + mirror.digest(PAYLOAD)}
        for machine, tags, expected in (
            ('x86_64', ['arm64_tahoe', 'x86_64_linux'], 'arm64_tahoe'),
            ('x86_64', ['arm64_tahoe', 'sonoma'], 'sonoma'),
            ('arm64', ['sonoma', 'arm64_tahoe'], 'arm64_tahoe'),
            ('arm64', ['sonoma', 'x86_64_linux'], 'sonoma'),
        ):
            metadata = {'versions': {'stable': '2.12.2'},
                        'bottle': {'stable': {'files': {tag: entry for tag in tags}}}}
            with self.subTest(machine=machine, tags=tags), \
                    patch.object(mirror.platform, 'machine', return_value=machine), \
                    patch.object(mirror, 'fetch', return_value=json.dumps(metadata).encode()), \
                    patch.object(mirror, 'bottle_fetch', return_value=PAYLOAD) as download:
                sample = mirror.reference(1)
                self.assertEqual(sample['filename'], f'hello-2.12.2.{expected}.bottle.tar.gz')
                self.assertEqual(sample['sha256'], mirror.digest(PAYLOAD))
                download.assert_called_once_with(entry['url'], 1)

    def test_reference_rejects_linux_only_samples(self):
        metadata = {'bottle': {'stable': {'files': {'x86_64_linux': {}, 'arm64_linux': {}}}}}
        with patch.object(mirror, 'fetch', return_value=json.dumps(metadata).encode()), \
                patch.object(mirror, 'bottle_fetch') as download:
            with self.assertRaisesRegex(ValueError, 'No macOS reference bottle'):
                mirror.reference(1)
            download.assert_not_called()

    def test_oversized_bottle_rejected(self):
        with patch.object(mirror, 'SAMPLE_LIMIT', 32):
            result = mirror.measure('large', self.url, self.sample, 1)
        self.assertFalse(result['ok'])
        self.assertIn('size limit', result['error'])


if __name__ == '__main__':
    unittest.main()
