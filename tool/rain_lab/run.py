#!/usr/bin/env python3
"""Run the rain-core laboratory: peers, converter corpus and live matrix.

    python3 tool/rain_lab/run.py all
    python3 tool/rain_lab/run.py prepare
    python3 tool/rain_lab/run.py start
    python3 tool/rain_lab/run.py convert
    python3 tool/rain_lab/run.py matrix
    python3 tool/rain_lab/run.py stop

Requirements: the pinned Xray binary (`XRAY_BIN`), sing-box 1.13
(`SINGBOX_BIN`), Go, Flutter, and the repo prepared with `dart tool/prepare.dart`.
"""
import json
import os
import signal
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
LAB = Path(__file__).resolve().parent
STATE = LAB / 'state'
CORE = ROOT / 'core'
HARNESS = LAB / 'harness'
XRAY_BIN = Path(os.environ.get('XRAY_BIN', Path.home() / '.cache/mihomo-patches/xray/Xray-linux-64-26.11.9/xray'))
SINGBOX_BIN = Path(os.environ.get('SINGBOX_BIN', LAB / 'cache/sing-box'))
TARGET = 'http://127.0.0.1:18899/lab'
UDP_TARGET = '127.0.0.1:18898'
MIXED_BASE = 19800
LIVE_PREFIXES = ('vless-', 'vmess-', 'trojan-', 'ss', 'hysteria', 'tuic', 'anytls', 'ech-')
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


def start_process(name, args, log):
    log.parent.mkdir(parents=True, exist_ok=True)
    handle = open(log, 'w')
    process = subprocess.Popen(args, stdout=handle, stderr=subprocess.STDOUT, start_new_session=True)
    data = json.loads(pids_path().read_text()) if pids_path().exists() else {}
    data[name] = process.pid
    pids_path().write_text(json.dumps(data, indent=1))
    return process


def stop_process(name):
    if not pids_path().exists():
        return
    data = json.loads(pids_path().read_text())
    pid = data.pop(name, None)
    if pid:
        try:
            os.killpg(pid, signal.SIGTERM)
        except ProcessLookupError:
            pass
    pids_path().write_text(json.dumps(data, indent=1))


def wait_port(port, timeout=10):
    import socket
    deadline = time.time() + timeout
    while time.time() < deadline:
        with socket.socket() as sock:
            sock.settimeout(0.2)
            if sock.connect_ex(('127.0.0.1', port)) == 0:
                return
        time.sleep(0.1)
    raise SystemExit(f'port {port} did not listen')


def prepare():
    run([sys.executable, str(LAB / 'prepare.py')])


def start():
    stop()
    if not (STATE / 'xray.json').exists():
        prepare()
    binary = STATE / 'origin'
    env = dict(os.environ, GO111MODULE='on')
    run(['go', 'build', '-o', str(binary), '.'], cwd=LAB / 'origin', env=env)
    start_process('origin', [str(binary)], STATE / 'logs/origin.log')
    start_process('xray', [str(XRAY_BIN), 'run', '-c', str(STATE / 'xray.json')], STATE / 'logs/xray.log')
    start_process('singbox', [str(SINGBOX_BIN), 'run', '-c', str(STATE / 'singbox.json')], STATE / 'logs/singbox.log')
    wait_port(18899)
    wait_port(20001)
    wait_port(21003)
    print('peers started')


def stop():
    for name in ('singbox', 'xray', 'origin'):
        stop_process(name)
    print('peers stopped')


def convert():
    env = dict(os.environ, RAIN_LAB_DIR=str(STATE))
    run(['flutter', 'test', 'tool/rain_lab/convert_test.dart', '-r', 'failures-only'], cwd=ROOT, env=env)


def build_harness():
    overlay = STATE / 'overlay.json'
    overlay.write_text(json.dumps({'Replace': {
        str(CORE / 'lab_harness_test.go'): str(HARNESS / 'lab_harness_test.go'),
        str(CORE / 'share_link_lab_test.go'): str(HARNESS / 'share_link_lab_test.go'),
    }}))
    binary = STATE / 'lab.test'
    run(['go', 'test', '-overlay', str(overlay), '-tags', 'with_gvisor', '-c', '-o', str(binary), '.'], cwd=CORE)
    return binary


def matrix():
    binary = build_harness()
    cases = json.loads((STATE / 'cases/cases.json').read_text())
    summary = json.loads((STATE / 'out/summary.json').read_text())
    results = {}
    live = [case for case in cases if case['id'].startswith(LIVE_PREFIXES)]
    for index, case in enumerate(live):
        name = case['id']
        config = STATE / 'out' / f'{name}.yaml'
        if not config.exists():
            results[name] = {'error': 'no converted profile'}
            continue
        result = STATE / 'out' / f'live-{name}.json'
        env = dict(os.environ, LAB_CONFIG=str(config), LAB_PROXY=name,
                   LAB_MIXED=str(MIXED_BASE + index), LAB_TARGET=TARGET,
                   LAB_UDP_TARGET=UDP_TARGET, LAB_JSON=str(result))
        run([str(binary), '-test.run', 'TestLabProfile', '-test.timeout', '60s'],
            cwd=ROOT, env=env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, check=False)
        try:
            results[name] = json.loads(result.read_text())
        except FileNotFoundError:
            results[name] = {'error': 'harness produced no result'}
    for case_id, proxies in MULTI.items():
        config = STATE / 'out' / f'{case_id}.yaml'
        for proxy in proxies:
            result = STATE / 'out' / f'live-{case_id}-{proxy}.json'
            env = dict(os.environ, LAB_CONFIG=str(config), LAB_PROXY=proxy,
                       LAB_MIXED=str(MIXED_BASE + len(results)), LAB_TARGET=TARGET,
                       LAB_UDP_TARGET=UDP_TARGET, LAB_JSON=str(result))
            run([str(binary), '-test.run', 'TestLabProfile', '-test.timeout', '60s'],
                cwd=ROOT, env=env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, check=False)
            try:
                results[f'{case_id}/{proxy}'] = json.loads(result.read_text())
            except FileNotFoundError:
                results[f'{case_id}/{proxy}'] = {'error': 'harness produced no result'}
    payload = {'live': results, 'converter': summary}
    (STATE / 'results.json').write_text(json.dumps(payload, indent=1) + '\n')
    failures = [name for name, value in results.items()
                if not (value.get('http', '').startswith('200 ') and value.get('udp', '').startswith('UDP-ECHO'))]
    for name in sorted(results):
        value = results[name]
        print(f'{name:24} http={value.get("http", "-")!s:24} udp={value.get("udp", "-")!s:24} '
              f'error={value.get("error") or value.get("http_error") or value.get("udp_error") or "-"}')
    if failures:
        raise SystemExit(f'live failures: {", ".join(failures)}')
    print(f'live matrix passed: {len(results)} nodes')


def verify():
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
    for case_id, nodes in FORMATS.items():
        value = summary.get(case_id, {}).get('summary', {})
        if value.get('nodes') != nodes:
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
        prepare()
        start()
        try:
            convert()
            verify()
            matrix()
        finally:
            stop()
    else:
        raise SystemExit(__doc__)


if __name__ == '__main__':
    main()
