library;

const _mihomoFingerprints = {
  'chrome',
  'firefox',
  'safari',
  'ios',
  'android',
  'edge',
  '360',
  'qq',
  'random',
  'randomized',
  'chrome120',
  'chrome133',
  'chrome155',
  'firefox120',
  'firefox148',
  'firefox156',
  'firefox160',
  'safari16',
  'chrome_psk',
  'chrome_psk_shuffle',
  'chrome_padding_psk_shuffle',
  'chrome_pq',
  'chrome_pq_psk',
};

const _fingerprintFamilies = [
  ('hellochrome', 'chrome'),
  ('hellofirefox', 'firefox'),
  ('hellosafari', 'safari'),
  ('helloios', 'ios'),
  ('helloedge', 'edge'),
  ('hello360', '360'),
  ('helloqq', 'qq'),
  ('helloandroid', 'android'),
  ('hellorandomized', 'randomized'),
  ('randomized', 'randomized'),
];

// Xray reads an empty fingerprint as Chrome; mihomo reads it, and any name it
// does not know, as Go TLS. REALITY needs uTLS, so only plain TLS keeps opt-outs.
String? resolveClientFingerprint(String raw, {required bool reality}) {
  final name = raw.trim().toLowerCase();
  if (name.isEmpty) return 'chrome';
  if (name == 'unsafe' ||
      name == 'none' ||
      name == 'hellogolang' ||
      name == 'golang') {
    return reality ? 'chrome' : null;
  }
  if (name == 'randomizednoalpn' || name == 'randomizedalpn') {
    return 'randomized';
  }
  if (_mihomoFingerprints.contains(name)) return name;
  if (name == 'hellochrome_120') return 'chrome120';
  if (name == 'hellochrome_133') return 'chrome133';
  if (name == 'hellochrome_155') return 'chrome155';
  if (name == 'hellofirefox_120') return 'firefox120';
  if (name == 'hellofirefox_148') return 'firefox148';
  if (name == 'hellofirefox_156') return 'firefox156';
  if (name == 'hellofirefox_160') return 'firefox160';
  if (name == 'hellosafari_16_0') return 'safari16';
  for (final (prefix, target) in _fingerprintFamilies) {
    if (name.startsWith(prefix)) return target;
  }
  return 'chrome';
}

void applyClientFingerprint(Map<String, Object?> proxy, String raw) {
  final reality = proxy['reality-opts'];
  final fingerprint = resolveClientFingerprint(raw, reality: reality is Map);
  if (fingerprint == null) return;
  proxy['client-fingerprint'] = fingerprint;
  // Leave X25519MLKEM768 adaptive. Forcing it makes a pre-26.9 REALITY
  // server fail closed instead of letting the memo fall back to classic
  // X25519; an explicit link parameter still pins it.
}
