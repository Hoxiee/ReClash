#!/usr/bin/env python3
"""Run the rain-core laboratory: peers, converter corpus and live matrix.

    python3 tool/rain_lab/run.py all
    python3 tool/rain_lab/run.py prepare
    python3 tool/rain_lab/run.py start
    python3 tool/rain_lab/run.py convert
    python3 tool/rain_lab/run.py matrix
    python3 tool/rain_lab/run.py stop

Requirements: Linux, Xray 26.11.9 (`XRAY_BIN`), sing-box 1.13
(`SINGBOX_BIN`), Go, Flutter, and the repo prepared with `dart tool/prepare.dart`.
"""
from datetime import datetime, timezone
import hashlib
import json
import os
import signal
import socket
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
LAB = Path(__file__).resolve().parent
STATE = LAB / 'state'
CORE = ROOT / 'core'
HARNESS = LAB / 'harness'
XRAY_BIN = Path(os.environ.get('XRAY_BIN', Path.home() / '.cache/rain-core/xray/Xray-linux-64-26.11.9/xray'))
SINGBOX_BIN = Path(os.environ.get('SINGBOX_BIN', LAB / 'cache/sing-box'))
TARGET = 'http://127.0.0.1:18899/lab'
UDP_TARGET = '127.0.0.1:18898'
MIXED_BASE = 19800
LIVE_CASES = (
    'vless-tcp', 'vless-tls', 'vless-reality', 'vless-vision', 'vless-mldsa',
    'vless-ws', 'vless-wss', 'vless-grpc', 'vless-grpc-tls', 'vless-xhttp',
    'vless-xhttp-tls', 'vless-httpupgrade', 'vmess-ws', 'trojan-tls',
    'trojan-ws', 'ss2022', 'hysteria2', 'tuic', 'anytls', 'ech-tls',
)
MULTI = {
    'xray-client': ['x-reality', 'x-xhttp', 'x-trojan'],
    'singbox-client': ['sb-hy2', 'sb-tuic', 'sb-anytls'],
}
ATTACKS = {
    'attack-quic': {'nodes': 0, 'kinds': {'quic'}, 'security': False},
    'attack-missing-pbk': {'nodes': 0, 'kinds': {'reality'}, 'security': True},
    'attack-pbk-tls': {'nodes': 0, 'kinds': {'reality'}, 'security': True},
    'attack-bad-ech': {'nodes': 0, 'kinds': {'ech'}, 'security': True},
    'attack-bad-pqv': {'nodes': 0, 'kinds': {'reality'}, 'security': True},
}
FORMATS = {
    'xray-client': 3,
    'singbox-client': 3,
    'wireguard-amnezia': 1,
}


def run(args, **kwargs):
    kwargs.setdefault('check', True)
    return subprocess.run(args, **kwargs)


def pids_path():
    return STATE / 'pids.json'


def process_identity(pid):
    try:
        value = Path(f'/proc/{pid}/stat').read_text().rsplit(')', 1)[1].split()
        if value[0] == 'Z':
            return None
        return value[19]
    except FileNotFoundError:
        return None


def start_process(name, args, log):
    log.parent.mkdir(parents=True, exist_ok=True)
    with open(log, 'w') as handle:
        process = subprocess.Popen(args, stdout=handle, stderr=subprocess.STDOUT, start_new_session=True)
    data = json.loads(pids_path().read_text()) if pids_path().exists() else {}
    data[name] = {'pid': process.pid, 'identity': process_identity(process.pid)}
    pids_path().write_text(json.dumps(data, indent=1))
    return process


def stop_process(name):
    if not pids_path().exists():
        return
    data = json.loads(pids_path().read_text())
    record = data.get(name)
    if record:
        if not isinstance(record, dict):
            raise SystemExit(f'{name}: legacy PID record; verify it manually before removing pids.json')
        pid = record['pid']
        identity = process_identity(pid)
        if identity is not None and identity == record['identity']:
            try:
                os.killpg(pid, signal.SIGTERM)
            except ProcessLookupError:
                pass
            deadline = time.monotonic() + 5
            while process_identity(pid) == identity and time.monotonic() < deadline:
                time.sleep(0.05)
            if process_identity(pid) == identity:
                try:
                    os.killpg(pid, signal.SIGKILL)
                except ProcessLookupError:
                    pass
        data.pop(name)
    pids_path().write_text(json.dumps(data, indent=1))


def wait_port(port, process, timeout=10):
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        if process.poll() is not None:
            raise SystemExit(f'peer exited with {process.returncode}; see {STATE / "logs"}')
        with socket.socket() as sock:
            sock.settimeout(0.2)
            if sock.connect_ex(('127.0.0.1', port)) == 0:
                return
        time.sleep(0.1)
    raise SystemExit(f'port {port} did not listen')


def check_ports():
    ports = [(18899, socket.SOCK_STREAM), (18898, socket.SOCK_DGRAM)]
    for filename in ('xray.json', 'singbox.json'):
        for inbound in json.loads((STATE / filename).read_text())['inbounds']:
            port = inbound.get('port', inbound.get('listen_port'))
            ports.extend((port, kind) for kind in (socket.SOCK_STREAM, socket.SOCK_DGRAM))
    for port, kind in ports:
        with socket.socket(socket.AF_INET, kind) as sock:
            if kind == socket.SOCK_STREAM:
                sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
            try:
                sock.bind(('127.0.0.1', port))
            except OSError as error:
                raise SystemExit(f'lab port {port} is occupied: {error}') from error


def prepare():
    run([sys.executable, str(LAB / 'prepare.py')])


def start():
    stop()
    if not (STATE / 'xray.json').exists():
        prepare()
    binary = STATE / 'origin'
    env = dict(os.environ, GO111MODULE='on')
    run(['go', 'build', '-o', str(binary), '.'], cwd=LAB / 'origin', env=env)
    check_ports()
    try:
        origin = start_process('origin', [str(binary)], STATE / 'logs/origin.log')
        xray = start_process('xray', [str(XRAY_BIN), 'run', '-c', str(STATE / 'xray.json')], STATE / 'logs/xray.log')
        singbox = start_process('singbox', [str(SINGBOX_BIN), 'run', '-c', str(STATE / 'singbox.json')], STATE / 'logs/singbox.log')
        wait_port(18899, origin)
        wait_port(20001, xray)
        wait_port(21003, singbox)
    except BaseException:
        stop()
        raise
    print('peers started')


def stop():
    for name in ('singbox', 'xray', 'origin'):
        stop_process(name)
    print('peers stopped')


def convert():
    env = dict(os.environ, RAIN_LAB_DIR=str(STATE))
    (STATE / 'out').mkdir(parents=True, exist_ok=True)
    (STATE / 'out/conversion.json').unlink(missing_ok=True)
    (STATE / 'out/summary.json').unlink(missing_ok=True)
    run(['flutter', 'test', 'tool/rain_lab/convert_test.dart', '-r', 'failures-only'], cwd=ROOT, env=env)
    files = [STATE / 'out/summary.json', *sorted((STATE / 'out').glob('*.yaml'))]
    (STATE / 'out/conversion.json').write_text(json.dumps({
        'corpus': corpus_digest(),
        'files': {path.name: hashlib.sha256(path.read_bytes()).hexdigest() for path in files},
    }))


def corpus_digest():
    return hashlib.sha256((STATE / 'cases/cases.json').read_bytes()).hexdigest()


def build_harness():
    overlay = STATE / 'overlay.json'
    overlay.write_text(json.dumps({'Replace': {
        str(CORE / 'lab_harness_test.go'): str(HARNESS / 'lab_harness_test.go'),
        str(CORE / 'share_link_lab_test.go'): str(HARNESS / 'share_link_lab_test.go'),
    }}))
    binary = STATE / 'lab.test'
    run(['go', 'test', '-overlay', str(overlay), '-tags', 'with_gvisor', '-c', '-o', str(binary), '.'], cwd=CORE)
    return binary


def probe(binary, case_id, proxy, port, blocked=False):
    config = STATE / 'out' / f'{case_id}.yaml'
    label = f'{case_id}-{proxy}' + ('-blocked' if blocked else '')
    result = STATE / 'out' / f'live-{label}.json'
    result.unlink(missing_ok=True)
    for kind in (socket.SOCK_STREAM, socket.SOCK_DGRAM):
        with socket.socket(socket.AF_INET, kind) as sock:
            if kind == socket.SOCK_STREAM:
                sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
            try:
                sock.bind(('127.0.0.1', port))
            except OSError:
                return {'error': f'mixed port {port} is occupied'}
    env = dict(os.environ, LAB_CONFIG=str(config), LAB_PROXY=proxy,
               LAB_MIXED=str(port), LAB_TARGET=TARGET, LAB_UDP_TARGET=UDP_TARGET,
               LAB_JSON=str(result), LAB_BLOCK_PROXY='1' if blocked else '0', LAB_HOLD='')
    log = STATE / 'logs' / f'{label}.log'
    with log.open('w') as output:
        try:
            process = run([str(binary), '-test.run', '^TestLabProfile$', '-test.timeout', '45s'],
                          cwd=ROOT, env=env, stdout=output, stderr=subprocess.STDOUT,
                          check=False, timeout=50)
        except subprocess.TimeoutExpired:
            return {'error': 'harness timed out', 'log': str(log)}
    try:
        value = json.loads(result.read_text())
    except (FileNotFoundError, ValueError):
        value = {'error': 'harness produced no valid result'}
    value['exit_code'] = process.returncode
    value['log'] = str(log)
    return value


def passed(value, proxy, blocked=False):
    if value.get('exit_code') != 0 or not value.get('applied') or value.get('error'):
        return False
    if value.get('proxy') != proxy or value.get('extra', {}).get('selected') != proxy:
        return False
    if blocked:
        return (value.get('blocked_control') is True
                and value.get('http') != '200 RAIN-ORIGIN-OK /lab'
                and value.get('udp') != 'UDP-ECHO:rain-lab-udp'
                and bool(value.get('http_error'))
                and bool(value.get('udp_error')))
    return (value.get('http') == '200 RAIN-ORIGIN-OK /lab'
            and value.get('udp') == 'UDP-ECHO:rain-lab-udp'
            and not value.get('http_error') and not value.get('udp_error'))


def matrix():
    (STATE / 'results.json').unlink(missing_ok=True)
    verify()
    binary = build_harness()
    jobs = [(name, name) for name in LIVE_CASES]
    jobs.extend((case, proxy) for case, proxies in MULTI.items() for proxy in proxies)
    results, controls = {}, {}
    failures = []
    for index, (case, proxy) in enumerate(jobs):
        name = proxy if case == proxy else f'{case}/{proxy}'
        value = probe(binary, case, proxy, MIXED_BASE + index)
        results[name] = value
        control = probe(binary, case, proxy, MIXED_BASE + index, blocked=True)
        controls[name] = control
        ok = passed(value, proxy) and passed(control, proxy, blocked=True)
        print(f'{name:28} live={passed(value, proxy)} blocked={passed(control, proxy, blocked=True)}', flush=True)
        if not ok:
            failures.append(name)
    payload = {
        'live': results, 'blocked_controls': controls,
        'converter': json.loads((STATE / 'out/summary.json').read_text()),
        'evidence': {
            'completed_utc': datetime.now(timezone.utc).isoformat(),
            'corpus_sha256': corpus_digest(),
            'revision': run(['git', 'rev-parse', 'HEAD'], cwd=ROOT, capture_output=True, text=True).stdout.strip(),
            'dirty': bool(run(['git', 'status', '--porcelain'], cwd=ROOT, capture_output=True, text=True).stdout),
            'xray': run([str(XRAY_BIN), 'version'], capture_output=True, text=True).stdout,
            'singbox': run([str(SINGBOX_BIN), 'version'], capture_output=True, text=True).stdout,
            'xray_sha256': hashlib.sha256(XRAY_BIN.read_bytes()).hexdigest(),
            'singbox_sha256': hashlib.sha256(SINGBOX_BIN.read_bytes()).hexdigest(),
            'rain_core_revision': run(['git', 'rev-parse', 'HEAD'], cwd=ROOT / 'rain-core', capture_output=True, text=True).stdout.strip(),
            'harness_sha256': hashlib.sha256(binary.read_bytes()).hexdigest(),
        },
    }
    (STATE / 'results.json').write_text(json.dumps(payload, indent=1) + '\n')
    if failures:
        raise SystemExit(f'live/control failures: {", ".join(failures)}; see {STATE / "logs"}')
    print(f'live matrix passed: {len(results)} nodes and {len(controls)} blocked controls')


def verify():
    manifest = json.loads((STATE / 'out/conversion.json').read_text())
    if manifest['corpus'] != corpus_digest():
        raise SystemExit('corpus changed since conversion; run convert again')
    for name, digest in manifest['files'].items():
        path = STATE / 'out' / name
        if not path.exists() or hashlib.sha256(path.read_bytes()).hexdigest() != digest:
            raise SystemExit(f'conversion output changed: {name}; run convert again')
    cases = json.loads((STATE / 'cases/cases.json').read_text())
    ids = [case['id'] for case in cases]
    expected = set(LIVE_CASES) | set(ATTACKS) | set(FORMATS)
    if len(ids) != len(set(ids)) or set(ids) != expected:
        raise SystemExit('matrix corpus differs from the required cases; run prepare and convert')
    summary = json.loads((STATE / 'out/summary.json').read_text())
    problems = []
    for case_id, expect in ATTACKS.items():
        entry = summary.get(case_id, {})
        value = entry.get('summary', {})
        kinds = {node['kind'] for node in value.get('skippedNodes', [])}
        if value.get('nodes', -1) != expect['nodes'] or not kinds.intersection(expect['kinds']):
            problems.append(f'{case_id}: nodes={value.get("nodes")} kinds={sorted(kinds)}')
        if bool(value.get('hasSecurityLoss')) != expect['security']:
            problems.append(f'{case_id}: security={value.get("hasSecurityLoss")}')
    for case_id, nodes in {**dict.fromkeys(LIVE_CASES, 1), **FORMATS}.items():
        value = summary.get(case_id, {}).get('summary', {})
        if summary.get(case_id, {}).get('error') or value.get('nodes') != nodes:
            problems.append(f'{case_id}: nodes={value.get("nodes")}, want {nodes}')
    if problems:
        raise SystemExit('converter assertions failed:\n' + '\n'.join(problems))
    print(f'converter assertions passed: {len(ATTACKS)} attacks, {len(FORMATS)} formats')


def main():
    command = sys.argv[1] if len(sys.argv) > 1 else 'all'
    if command == 'prepare':
        prepare()
    elif command == 'start':
        start()
    elif command == 'stop':
        stop()
    elif command == 'convert':
        convert()
    elif command == 'matrix':
        matrix()
    elif command == 'verify':
        verify()
    elif command == 'all':
        (STATE / 'results.json').unlink(missing_ok=True)
        prepare()
        try:
            start()
            convert()
            verify()
            matrix()
        finally:
            stop()
    else:
        raise SystemExit(__doc__)


if __name__ == '__main__':
    main()
