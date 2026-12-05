import importlib.util
import json
import socket
import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

spec = importlib.util.spec_from_file_location('rain_lab', Path(__file__).with_name('run.py'))
lab = importlib.util.module_from_spec(spec)
spec.loader.exec_module(lab)


class RunnerTest(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.state = Path(self.temp.name)
        for directory in ('out', 'logs', 'cases'):
            (self.state / directory).mkdir()
        self.state_patch = patch.object(lab, 'STATE', self.state)
        self.state_patch.start()
        self.addCleanup(self.state_patch.stop)

    def success(self):
        return {'exit_code': 0, 'applied': True, 'proxy': 'node',
                'extra': {'selected': 'node'},
                'http': '200 RAIN-ORIGIN-OK /lab', 'udp': 'UDP-ECHO:rain-lab-udp'}

    def test_success_requires_exact_payload_selection_and_exit_status(self):
        self.assertTrue(lab.passed(self.success(), 'node'))
        for update in ({'exit_code': 1}, {'applied': False}, {'extra': {}},
                       {'http': '200 unrelated page'}, {'udp': 'UDP-ECHO:wrong'},
                       {'http_error': 'read failed'}, {'error': 'cleanup failed'}):
            with self.subTest(update=update):
                self.assertFalse(lab.passed({**self.success(), **update}, 'node'))

    def test_stale_result_is_removed_before_failed_harness(self):
        result = self.state / 'out/live-case-node.json'
        result.write_text(json.dumps(self.success()))
        with patch.object(lab, 'run', return_value=subprocess.CompletedProcess([], 1)):
            value = lab.probe('/unused', 'case', 'node', 0)
        self.assertFalse(result.exists())
        self.assertFalse(lab.passed(value, 'node'))

    def test_nonzero_exit_overrides_fresh_success_json(self):
        def crashed(*args, **kwargs):
            Path(kwargs['env']['LAB_JSON']).write_text(json.dumps(self.success()))
            return subprocess.CompletedProcess([], 2)
        with patch.object(lab, 'run', side_effect=crashed):
            value = lab.probe('/unused', 'case', 'node', 0)
        self.assertEqual(value['exit_code'], 2)
        self.assertFalse(lab.passed(value, 'node'))

    def test_blocked_control_needs_both_transports_to_fail(self):
        value = {**self.success(), 'blocked_control': True, 'http_error': '502',
                 'udp_error': 'timeout', 'http': '502 ', 'udp': ''}
        self.assertTrue(lab.passed(value, 'node', blocked=True))
        for field in ('http_error', 'udp_error', 'blocked_control'):
            changed = dict(value)
            changed.pop(field)
            self.assertFalse(lab.passed(changed, 'node', blocked=True))

    def test_reused_pid_is_never_signalled(self):
        (self.state / 'pids.json').write_text(json.dumps({'origin': {'pid': 123, 'identity': 'old'}}))
        with patch.object(lab, 'process_identity', return_value='new'), patch.object(lab.os, 'killpg') as kill:
            lab.stop_process('origin')
        kill.assert_not_called()
        self.assertEqual(json.loads((self.state / 'pids.json').read_text()), {})

    def test_occupied_peer_port_is_rejected(self):
        with socket.socket() as occupied:
            occupied.bind(('127.0.0.1', 0))
            port = occupied.getsockname()[1]
            for name in ('xray.json', 'singbox.json'):
                (self.state / name).write_text(json.dumps({'inbounds': [{'port': port}]}))
            with self.assertRaisesRegex(SystemExit, 'occupied'):
                lab.check_ports()

    def test_partial_start_always_cleans_up(self):
        with patch.object(lab.sys, 'argv', ['run.py', 'all']), patch.object(lab, 'prepare'), \
                patch.object(lab, 'start', side_effect=RuntimeError('spawn failed')), \
                patch.object(lab, 'stop') as stop:
            with self.assertRaisesRegex(RuntimeError, 'spawn failed'):
                lab.main()
        stop.assert_called_once()

    def test_changed_corpus_cannot_reuse_conversion(self):
        (self.state / 'cases/cases.json').write_text('[]')
        (self.state / 'out/conversion.json').write_text(json.dumps({'corpus': 'old', 'files': {}}))
        with self.assertRaisesRegex(SystemExit, 'corpus changed'):
            lab.verify()

    def test_modified_profile_cannot_reuse_conversion(self):
        (self.state / 'cases/cases.json').write_text('[]')
        (self.state / 'out/node.yaml').write_text('changed')
        (self.state / 'out/conversion.json').write_text(json.dumps({
            'corpus': lab.corpus_digest(), 'files': {'node.yaml': 'old'},
        }))
        with self.assertRaisesRegex(SystemExit, 'conversion output changed'):
            lab.verify()

    def test_empty_or_duplicate_corpus_cannot_shrink_matrix(self):
        for cases in ([], [{'id': 'vless-tcp'}, {'id': 'vless-tcp'}]):
            (self.state / 'cases/cases.json').write_text(json.dumps(cases))
            (self.state / 'out/conversion.json').write_text(json.dumps({
                'corpus': lab.corpus_digest(), 'files': {},
            }))
            with self.assertRaisesRegex(SystemExit, 'required cases'):
                lab.verify()

    def test_failed_matrix_verification_removes_old_aggregate(self):
        result = self.state / 'results.json'
        result.write_text('old success')
        with patch.object(lab, 'verify', side_effect=SystemExit('invalid corpus')):
            with self.assertRaises(SystemExit):
                lab.matrix()
        self.assertFalse(result.exists())


if __name__ == '__main__':
    unittest.main()
