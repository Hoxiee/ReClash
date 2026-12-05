#!/usr/bin/env python3
"""Generate the rain-core laboratory state: certificates, peer configs and cases.

Everything lands in tool/rain_lab/state and is disposable. The peer binaries are
selected by XRAY_BIN / SINGBOX_BIN; the keys are generated here so the committed files never carry
private material. Run from the repository root:

    python3 tool/rain_lab/prepare.py
"""
import base64
import json
import os
import secrets
import subprocess
import sys
from pathlib import Path
from urllib.parse import quote

ROOT = Path(__file__).resolve().parent
STATE = ROOT / 'state'
CERT = STATE / 'certs'
UUID = 'b831381d-6324-4d53-ad4f-8cda48b30811'
XRAY_BIN = Path(os.environ.get('XRAY_BIN', Path.home() / '.cache/rain-core/xray/Xray-linux-64-26.11.9/xray'))
SS_PASSWORD = base64.b64encode(bytes(range(16))).decode()
ECH_NAME = 'ech.lab.local'


def run(*args, **kwargs):
    return subprocess.run(args, check=True, capture_output=True, text=True, **kwargs).stdout


def xray(*args):
    return run(str(XRAY_BIN), *args)


def write_json(path, value):
    path.write_text(json.dumps(value, indent=1) + '\n')


def certs():
    CERT.mkdir(parents=True, exist_ok=True)
    if not (CERT / 'cert.pem').exists():
        run('openssl', 'ecparam', '-genkey', '-name', 'prime256v1', '-out', str(CERT / 'key.pem'))
        run('openssl', 'req', '-new', '-x509', '-days', '3650', '-key', str(CERT / 'key.pem'),
            '-out', str(CERT / 'cert.pem'), '-subj', '/CN=localhost',
            '-addext', 'subjectAltName=DNS:localhost,DNS:ech.lab.local,IP:127.0.0.1')
    # Xray's REALITY ML-DSA path needs a cover certificate larger than 3500
    # bytes of DER; a padded extension keeps generation fast.
    big = CERT / 'big.pem'
    big_key = CERT / 'big-key.pem'
    if not big.exists():
        padding = 'A' * 3000
        run('openssl', 'req', '-x509', '-newkey', 'rsa:2048', '-nodes', '-days', '3650',
            '-keyout', str(big_key), '-out', str(big), '-subj', '/CN=reality.cover',
            '-addext', 'subjectAltName=DNS:reality.cover,DNS:localhost',
            '-addext', f'1.2.3.4=ASN1:UTF8String:{padding}')
    return (CERT / 'cert.pem', CERT / 'key.pem', big, big_key)


def keys():
    out = {}
    x25519 = xray('x25519')
    for line in x25519.splitlines():
        key, _, value = line.partition(':')
        if key.strip() == 'PrivateKey':
            out['reality_private'] = value.strip()
        if key.startswith('Password'):
            out['reality_public'] = value.strip()
    mldsa = xray('mldsa65')
    for line in mldsa.splitlines():
        key, _, value = line.partition(':')
        if key.strip() == 'Seed':
            out['mldsa_seed'] = value.strip()
        if key.strip() == 'Verify':
            out['mldsa_verify'] = value.strip()
    ech = xray('tls', 'ech', '--serverName', ECH_NAME)
    lines = [line.strip() for line in ech.splitlines() if line.strip()]
    out['ech_config'] = lines[1]
    out['ech_keys'] = lines[3]
    return out


def xray_config(cert, key, big, k):
    tls = {'certificates': [{'certificateFile': str(cert), 'keyFile': str(key)}]}
    cover_tls = {'certificates': [{'certificateFile': str(big), 'keyFile': str(cert.with_name('big-key.pem'))}]}
    reality = {
        'network': 'tcp', 'security': 'reality',
        'realitySettings': {
            'dest': '127.0.0.1:20002', 'serverNames': ['localhost'],
            'privateKey': k['reality_private'], 'shortIds': ['0123456789abcdef'],
        },
    }
    mldsa = json.loads(json.dumps(reality))
    mldsa['realitySettings']['mldsa65Seed'] = k['mldsa_seed']

    def vless(tag, port, stream, flow=None):
        user = {'id': UUID}
        if flow:
            user['flow'] = flow
        return {'tag': tag, 'listen': '127.0.0.1', 'port': port, 'protocol': 'vless',
                'settings': {'clients': [user], 'decryption': 'none'}, 'streamSettings': stream}

    inbounds = [
        {'tag': 'cover-tls', 'listen': '127.0.0.1', 'port': 20002, 'protocol': 'vless',
         'settings': {'clients': [{'id': UUID}], 'decryption': 'none'},
         'streamSettings': {'network': 'tcp', 'security': 'tls', 'tlsSettings': cover_tls}},
        vless('vless-tcp', 20001, {'network': 'tcp', 'security': 'none'}),
        vless('vless-tls', 20003, {'network': 'tcp', 'security': 'tls', 'tlsSettings': tls}),
        vless('vless-reality', 20004, reality),
        vless('vless-vision', 20005, reality, flow='xtls-rprx-vision'),
        vless('vless-mldsa', 20006, mldsa),
        vless('vless-ws', 20007, {'network': 'ws', 'wsSettings': {'path': '/ws'}}),
        vless('vless-wss', 20008, {'network': 'ws', 'wsSettings': {'path': '/ws'}, 'security': 'tls', 'tlsSettings': tls}),
        vless('vless-grpc', 20009, {'network': 'grpc', 'grpcSettings': {'serviceName': 'gun'}}),
        vless('vless-grpc-tls', 20010, {'network': 'grpc', 'grpcSettings': {'serviceName': 'gun'}, 'security': 'tls', 'tlsSettings': tls}),
        vless('vless-xhttp', 20011, {'network': 'xhttp', 'xhttpSettings': {'path': '/xhttp', 'mode': 'auto'}}),
        vless('vless-xhttp-tls', 20012, {'network': 'xhttp', 'xhttpSettings': {'path': '/xhttp', 'mode': 'auto'}, 'security': 'tls', 'tlsSettings': tls}),
        vless('vless-hu', 20013, {'network': 'httpupgrade', 'httpupgradeSettings': {'path': '/hu'}, 'security': 'tls', 'tlsSettings': tls}),
        {'tag': 'vmess-ws', 'listen': '127.0.0.1', 'port': 20014, 'protocol': 'vmess',
         'settings': {'clients': [{'id': UUID, 'alterId': 0}]},
         'streamSettings': {'network': 'ws', 'wsSettings': {'path': '/vmess'}}},
        {'tag': 'trojan-tls', 'listen': '127.0.0.1', 'port': 20015, 'protocol': 'trojan',
         'settings': {'clients': [{'password': 'rain-pass'}]},
         'streamSettings': {'network': 'tcp', 'security': 'tls', 'tlsSettings': tls}},
        {'tag': 'trojan-ws', 'listen': '127.0.0.1', 'port': 20016, 'protocol': 'trojan',
         'settings': {'clients': [{'password': 'rain-pass'}]},
         'streamSettings': {'network': 'ws', 'wsSettings': {'path': '/tws'}, 'security': 'tls', 'tlsSettings': tls}},
        {'tag': 'ss2022', 'listen': '127.0.0.1', 'port': 20017, 'protocol': 'shadowsocks',
         'settings': {'method': '2022-blake3-aes-128-gcm', 'password': SS_PASSWORD, 'network': 'tcp,udp'}},
        vless('vless-ech', 20018, {'network': 'tcp', 'security': 'tls', 'tlsSettings': dict(tls, echServerKeys=k['ech_keys'])}),
    ]
    return {
        'log': {'loglevel': 'warning'},
        'inbounds': inbounds,
        'outbounds': [{'tag': 'DIRECT', 'protocol': 'freedom', 'settings': {'finalRules': [{
            'action': 'allow', 'network': 'tcp,udp',
            'ip': ['172.16.0.0/12', '10.0.0.0/8', '192.168.0.0/16', '127.0.0.1/32'],
        }]}}],
    }


def singbox_config(cert, key):
    tls = {'enabled': True, 'server_name': 'localhost', 'alpn': ['h3'],
           'certificate_path': str(cert), 'key_path': str(key)}
    return {
        'log': {'level': 'warn', 'timestamp': True},
        'inbounds': [
            {'type': 'hysteria2', 'tag': 'hy2', 'listen': '127.0.0.1', 'listen_port': 21001,
             'users': [{'password': 'rain-pass'}], 'tls': dict(tls),
             'obfs': {'type': 'salamander', 'password': 'rain-obfs'}},
            {'type': 'tuic', 'tag': 'tuic', 'listen': '127.0.0.1', 'listen_port': 21002,
             'users': [{'uuid': UUID, 'password': 'rain-pass'}], 'congestion_control': 'bbr', 'tls': dict(tls)},
            {'type': 'anytls', 'tag': 'anytls', 'listen': '127.0.0.1', 'listen_port': 21003,
             'users': [{'password': 'rain-pass'}],
             'tls': {'enabled': True, 'server_name': 'localhost', 'certificate_path': str(cert), 'key_path': str(key)}},
            {'type': 'shadowsocks', 'tag': 'ss', 'listen': '127.0.0.1', 'listen_port': 21004,
             'method': '2022-blake3-aes-128-gcm', 'password': SS_PASSWORD},
        ],
        'outbounds': [{'type': 'direct', 'tag': 'direct'}],
    }


def cases(k):
    pub = k['reality_public']
    mldsa = k['mldsa_verify']
    items = [
        ('vless-tcp', f'vless://{UUID}@127.0.0.1:20001?encryption=none&security=none&type=tcp#vless-tcp'),
        ('vless-tls', f'vless://{UUID}@127.0.0.1:20003?encryption=none&security=tls&sni=localhost&allowInsecure=1&type=tcp#vless-tls'),
        ('vless-reality', f'vless://{UUID}@127.0.0.1:20004?encryption=none&security=reality&sni=localhost&fp=chrome&pbk={pub}&sid=0123456789abcdef&type=tcp#vless-reality'),
        ('vless-vision', f'vless://{UUID}@127.0.0.1:20005?encryption=none&security=reality&sni=localhost&fp=chrome&pbk={pub}&sid=0123456789abcdef&type=tcp&flow=xtls-rprx-vision#vless-vision'),
        ('vless-mldsa', f'vless://{UUID}@127.0.0.1:20006?encryption=none&security=reality&sni=localhost&fp=chrome&pbk={pub}&sid=0123456789abcdef&pqv={mldsa}&type=tcp#vless-mldsa'),
        ('vless-ws', f'vless://{UUID}@127.0.0.1:20007?encryption=none&security=none&type=ws&path=%2Fws#vless-ws'),
        ('vless-wss', f'vless://{UUID}@127.0.0.1:20008?encryption=none&security=tls&sni=localhost&allowInsecure=1&type=ws&path=%2Fws#vless-wss'),
        ('vless-grpc', f'vless://{UUID}@127.0.0.1:20009?encryption=none&security=none&type=grpc&serviceName=gun#vless-grpc'),
        ('vless-grpc-tls', f'vless://{UUID}@127.0.0.1:20010?encryption=none&security=tls&sni=localhost&allowInsecure=1&type=grpc&serviceName=gun#vless-grpc-tls'),
        ('vless-xhttp', f'vless://{UUID}@127.0.0.1:20011?encryption=none&security=none&type=xhttp&path=%2Fxhttp&mode=auto#vless-xhttp'),
        ('vless-xhttp-tls', f'vless://{UUID}@127.0.0.1:20012?encryption=none&security=tls&sni=localhost&allowInsecure=1&type=xhttp&path=%2Fxhttp&mode=auto#vless-xhttp-tls'),
        ('vless-httpupgrade', f'vless://{UUID}@127.0.0.1:20013?encryption=none&security=tls&sni=localhost&allowInsecure=1&type=httpupgrade&path=%2Fhu#vless-httpupgrade'),
        ('vmess-ws', 'vmess://' + base64.b64encode(json.dumps({
            'v': '2', 'ps': 'vmess-ws', 'add': '127.0.0.1', 'port': '20014', 'id': UUID,
            'aid': '0', 'scy': 'auto', 'net': 'ws', 'type': 'none', 'host': '', 'path': '/vmess', 'tls': '',
        }).encode()).decode()),
        ('trojan-tls', 'trojan://rain-pass@127.0.0.1:20015?sni=localhost&allowInsecure=1&type=tcp#trojan-tls'),
        ('trojan-ws', 'trojan://rain-pass@127.0.0.1:20016?sni=localhost&allowInsecure=1&type=ws&path=%2Ftws#trojan-ws'),
        ('ss2022', 'ss://' + base64.b64encode(f'2022-blake3-aes-128-gcm:{SS_PASSWORD}'.encode()).decode() + '@127.0.0.1:20017#ss2022'),
        ('hysteria2', 'hysteria2://rain-pass@127.0.0.1:21001/?sni=localhost&insecure=1&obfs=salamander&obfs-password=rain-obfs#hysteria2'),
        ('tuic', f'tuic://{UUID}:rain-pass@127.0.0.1:21002?sni=localhost&alpn=h3&congestion_control=bbr&allow_insecure=1#tuic'),
        ('anytls', 'anytls://rain-pass@127.0.0.1:21003/?sni=localhost&insecure=1#anytls'),
        ('ech-tls', f'vless://{UUID}@127.0.0.1:20018?encryption=none&security=tls&sni={ECH_NAME}&allowInsecure=1&ech={quote(k["ech_config"], safe="")}#ech-tls'),
    ]
    attack = [
        ('attack-quic', f'vless://{UUID}@127.0.0.1:20001?encryption=none&security=none&type=quic#attack-quic'),
        ('attack-missing-pbk', f'vless://{UUID}@127.0.0.1:20004?encryption=none&security=reality&sni=localhost&sid=0123456789abcdef#attack-missing-pbk'),
        ('attack-pbk-tls', f'vless://{UUID}@127.0.0.1:20003?encryption=none&security=tls&sni=localhost&pbk={pub}&sid=0123456789abcdef#attack-pbk-tls'),
        ('attack-bad-ech', f'vless://{UUID}@127.0.0.1:20003?security=tls&sni=localhost&ech=not-a-config#attack-bad-ech'),
        ('attack-bad-pqv', f'vless://{UUID}@127.0.0.1:20006?encryption=none&security=reality&sni=localhost&fp=chrome&pbk={pub}&sid=0123456789abcdef&pqv=AA#attack-bad-pqv'),
    ]
    return [{'id': i, 'body': b} for i, b in items + attack]


def formats(k):
    pub = k['reality_public']
    vless = {
        'tag': 'x-reality', 'protocol': 'vless',
        'settings': {'vnext': [{'address': '127.0.0.1', 'port': 20004,
                                'users': [{'id': UUID, 'encryption': 'none'}]}]},
        'streamSettings': {'network': 'tcp', 'security': 'reality',
                           'realitySettings': {'serverName': 'localhost', 'fingerprint': 'chrome',
                                               'publicKey': pub, 'shortId': '0123456789abcdef'}},
    }
    xhttp = {
        'tag': 'x-xhttp', 'protocol': 'vless',
        'settings': {'vnext': [{'address': '127.0.0.1', 'port': 20012,
                                'users': [{'id': UUID, 'encryption': 'none'}]}]},
        'streamSettings': {'network': 'xhttp', 'security': 'tls',
                           'tlsSettings': {'serverName': 'localhost', 'allowInsecure': True},
                           'xhttpSettings': {'path': '/xhttp', 'mode': 'auto'}},
    }
    trojan = {
        'tag': 'x-trojan', 'protocol': 'trojan',
        'settings': {'servers': [{'address': '127.0.0.1', 'port': 20015, 'password': 'rain-pass'}]},
        'streamSettings': {'network': 'tcp', 'security': 'tls',
                           'tlsSettings': {'serverName': 'localhost', 'allowInsecure': True}},
    }
    sing = {
        'outbounds': [
            {'type': 'hysteria2', 'tag': 'sb-hy2', 'server': '127.0.0.1', 'server_port': 21001,
             'password': 'rain-pass', 'obfs': {'type': 'salamander', 'password': 'rain-obfs'},
             'tls': {'enabled': True, 'server_name': 'localhost', 'insecure': True, 'alpn': ['h3']}},
            {'type': 'tuic', 'tag': 'sb-tuic', 'server': '127.0.0.1', 'server_port': 21002,
             'uuid': UUID, 'password': 'rain-pass', 'tls': {'enabled': True, 'server_name': 'localhost', 'insecure': True, 'alpn': ['h3']}},
            {'type': 'anytls', 'tag': 'sb-anytls', 'server': '127.0.0.1', 'server_port': 21003,
             'password': 'rain-pass', 'tls': {'enabled': True, 'server_name': 'localhost', 'insecure': True}},
        ],
    }
    return {
        'xray-client': json.dumps({'outbounds': [vless, xhttp, trojan]}, indent=2),
        'singbox-client': json.dumps(sing, indent=2),
        'wireguard-amnezia': (
            '[Interface]\nPrivateKey = aBcDeFgHiJkLmNoPqRsTuVwXyZ0123456789+/abc=\n'
            'Address = 10.7.0.2/32\nDNS = 1.1.1.1\nMTU = 1420\nJc = 4\nJmin = 40\nJmax = 70\n\n'
            '[Peer]\nPublicKey = aBcDeFgHiJkLmNoPqRsTuVwXyZ0123456789+/abd=\n'
            'PresharedKey = aBcDeFgHiJkLmNoPqRsTuVwXyZ0123456789+/abe=\n'
            'AllowedIPs = 0.0.0.0/0, ::/0\nEndpoint = 127.0.0.1:51820\nPersistentKeepalive = 25\n'
        ),
    }


def main():
    if not XRAY_BIN.exists():
        sys.exit(f'xray binary missing: {XRAY_BIN} (set XRAY_BIN)')
    STATE.mkdir(parents=True, exist_ok=True)
    (STATE / 'cases').mkdir(exist_ok=True)
    cert, key, big, big_key = certs()
    keys_file = STATE / 'keys.json'
    if keys_file.exists() and '--force' not in sys.argv:
        k = json.loads(keys_file.read_text())
    else:
        k = keys()
    write_json(STATE / 'keys.json', k)
    write_json(STATE / 'xray.json', xray_config(cert, key, big, k))
    write_json(STATE / 'singbox.json', singbox_config(cert, key))
    entries = cases(k)
    for case_id, body in formats(k).items():
        entries.append({'id': case_id, 'body': body})
    write_json(STATE / 'cases/cases.json', entries)
    print(f'wrote {STATE}')


if __name__ == '__main__':
    main()
