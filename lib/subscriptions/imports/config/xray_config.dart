library;

import 'dart:convert';

import '../routing/skipped_node.dart';
import '../subscription/subscription_links.dart';
import '../transport/xhttp.dart';
import 'amnezia_config.dart';
import 'xray_masque_keys.dart';
import 'xray_security.dart';

bool isXrayConfigInput(String body) {
  final trimmed = body.trimLeft();
  if (!trimmed.startsWith('{') && !trimmed.startsWith('[')) return false;
  try {
    return isXrayConfigValue(jsonDecode(trimmed));
  } catch (_) {
    return false;
  }
}

bool isXrayConfigValue(Object? decoded) => _configsOf(decoded).isNotEmpty;

class _XrayConfigResult
    implements ConvertedSubscription, LossyConversion, SecurityLossyConversion {
  const _XrayConfigResult({
    required this.config,
    this.skipped = const [],
    this.hasOtherLosses = false,
    this.hasSecurityLoss = false,
  });

  @override
  final String config;

  @override
  final List<SkippedNode> skipped;

  @override
  final bool hasOtherLosses;

  @override
  final bool hasSecurityLoss;
}

ConvertedSubscription? tryConvertXrayConfig(String body) =>
    tryConvertXrayConfigValue(_tryJson(body));

ConvertedSubscription? tryConvertXrayConfigValue(Object? decoded) {
  if (decoded == null) return null;
  final configs = _configsOf(decoded);
  if (configs.isEmpty) return null;
  return _XrayConversion(configs).run();
}

List<SkippedNode> probeUnsupportedXrayConfigValue(Object? decoded) {
  final configs = _configsOf(decoded);
  if (configs.isEmpty) return const [];
  final conversion = _XrayConversion(configs);
  try {
    conversion.run();
  } on Object {
    return const [];
  }
  return conversion.skipped;
}

typedef _NameCandidate = ({String name, int rank});

const _remarksRank = 2;
const _tagRank = 1;
const _hostRank = 0;

class _Node {
  _Node(this.proxy, this.hopKey);

  final Map<String, Object?> proxy;
  final String? hopKey;
  final candidates = <_NameCandidate>[];
}

class _Draft {
  _Draft(this.tag, this.proxy, this.generic, this.dialerTag);

  final String tag;
  final Map<String, Object?> proxy;
  final bool generic;
  final String dialerTag;
  String? key;
  String? hopKey;
  bool chainLost = false;
}

class _Balancer {
  _Balancer(this.tag, this.source, this.memberKeys, this.tiered);

  final String tag;
  final Map<String, Object?> source;
  final List<String> memberKeys;
  final bool tiered;
}

class _Plan {
  _Plan(this.index, this.source, this.remarks);

  final int index;
  final Map<String, Object?> source;
  final String remarks;
  final awgKeys = <String>[];
  final drafts = <_Draft>[];
  final draftsByTag = <String, _Draft>{};
  final services = <String, String>{};
  final balancers = <_Balancer>[];
  final rules = <Map<String, Object?>>[];
  _Draft? firstDraft;
  _Draft? mainDraft;
  _Balancer? mainBalancer;

  _Balancer? balancerOf(Object? tag) {
    final text = tag?.toString() ?? '';
    for (final balancer in balancers) {
      if (balancer.tag == text) return balancer;
    }
    return null;
  }
}

class _EmptyXrayResult
    implements ConvertedSubscription, LossyConversion, SecurityLossyConversion {
  const _EmptyXrayResult({
    required this.skipped,
    required this.hasOtherLosses,
    required this.hasSecurityLoss,
  });

  @override
  final String config = 'proxies: []\n';

  @override
  final List<SkippedNode> skipped;

  @override
  final bool hasOtherLosses;

  @override
  final bool hasSecurityLoss;
}

class _XrayConversion {
  _XrayConversion(this.configs);

  final List<Map<String, Object?>> configs;
  final _nodes = <String, _Node>{};
  final _skipped = <String, SkippedNode>{};
  final _plans = <_Plan>[];
  final _names = <String, String>{};
  final _groupNames = <_Balancer, String>{};
  final _protocols = <String>{};
  final _protocolAnyPort = <String>{};
  final _protocolPorts = <String, Set<String>>{};
  var _otherLosses = false;
  var _securityLosses = false;

  List<SkippedNode> get skipped => _skipped.values.toList(growable: false);

  ConvertedSubscription? run() {
    for (var index = 0; index < configs.length; index++) {
      _plans.add(_read(index, configs[index]));
    }
    if (_nodes.isEmpty) {
      if (_skipped.isEmpty) return null;
      return _EmptyXrayResult(
        skipped: skipped,
        hasOtherLosses: _otherLosses,
        hasSecurityLoss: _securityLosses,
      );
    }

    final names = _NameAllocator(reservedProxyNames);
    for (final entry in _nodes.entries) {
      final node = entry.value;
      var best = node.candidates.first;
      for (final candidate in node.candidates) {
        if (candidate.rank > best.rank) best = candidate;
      }
      final name = names.take(best.name);
      node.proxy['name'] = name;
      _names[entry.key] = name;
    }
    for (final node in _nodes.values) {
      final hopKey = node.hopKey;
      if (hopKey != null) node.proxy['dialer-proxy'] = _names[hopKey];
    }

    final groups = <Map<String, Object?>>[];
    for (final plan in _plans) {
      for (final balancer in plan.balancers) {
        final isMain = identical(balancer, plan.mainBalancer);
        final name = names.take(
          isMain && plan.remarks.isNotEmpty ? plan.remarks : balancer.tag,
        );
        _groupNames[balancer] = name;
        groups.add(_group(plan, balancer, name));
      }
    }

    final entries = _entries();
    final rules = _rules();
    return _XrayConfigResult(
      config: emitProxiesConfig(
        [for (final node in _nodes.values) node.proxy],
        groups: groups,
        rules: rules,
        entries: entries.isEmpty ? null : entries,
        sniffer: _snifferSection(),
      ),
      skipped: _skipped.values.toList(growable: false),
      hasOtherLosses: _otherLosses,
      hasSecurityLoss: _securityLosses,
    );
  }

  Map<String, Object?>? _snifferSection() {
    if (_protocols.isEmpty) return null;
    final sniff = <String, Object?>{};
    for (final protocol in _protocols) {
      final name = switch (protocol) {
        'bittorrent' => 'BITTORRENT',
        'tls' => 'TLS',
        'http' => 'HTTP',
        'quic' => 'QUIC',
        _ => null,
      };
      if (name == null) continue;
      final anyPort = _protocolAnyPort.contains(protocol);
      final explicit = _protocolPorts[protocol] ?? const <String>{};
      if (protocol == 'bittorrent') {
        sniff[name] = anyPort || explicit.isEmpty
            ? <String, Object?>{
                'ports': ['1-65535'],
              }
            : <String, Object?>{'ports': explicit.toList()};
        continue;
      }
      if (!anyPort) {
        sniff[name] = <String, Object?>{'ports': explicit.toList()};
        continue;
      }
      final defaults = switch (protocol) {
        'tls' || 'quic' => const ['443'],
        'http' => const ['80'],
        _ => const <String>[],
      };
      sniff[name] = explicit.isEmpty
          ? <String, Object?>{}
          : <String, Object?>{
              'ports': {...defaults, ...explicit}.toList(),
            };
    }
    return sniff.isEmpty
        ? null
        : {
            'enable': true,
            // Xray protocol matching does not rewrite the destination; the
            // profile's own rules keep seeing the original address.
            'override-destination': false,
            'sniff': sniff,
          };
  }

  void _recordProtocolUse(Set<String> protocols, Object? port) {
    final ports = _splitList(
      port,
    ).map((entry) => entry.trim()).where((entry) => entry.isNotEmpty).toSet();
    for (final protocol in protocols) {
      _protocols.add(protocol);
      if (ports.isEmpty) {
        _protocolAnyPort.add(protocol);
      } else {
        _protocolPorts.putIfAbsent(protocol, () => <String>{}).addAll(ports);
      }
    }
  }

  void _skip(SkippedNode node, {String? handle}) {
    _skipped.putIfAbsent('${node.kind}|${handle ?? node.name}', () => node);
  }

  _Plan _read(int index, Map<String, Object?> config) {
    final plan = _Plan(
      index,
      config,
      (config['remarks']?.toString() ?? '').trim(),
    );
    if (config['type'] == 'amneziawg') {
      _readAmnezia(plan);
      return plan;
    }
    final outbounds = config['outbounds'];
    if (outbounds is! List) return plan;
    final roles = _roleTags(config);
    for (var position = 0; position < outbounds.length; position++) {
      final outbound = outbounds[position];
      if (outbound is! Map<String, Object?>) continue;
      final tag = outbound['tag']?.toString() ?? '';
      final protocol = outbound['protocol']?.toString();
      var service = switch (protocol) {
        'blackhole' => 'REJECT',
        'dns' => '',
        _ => null,
      };
      if (protocol == 'freedom' && !_freedomNeedsNode(outbound)) {
        service = 'DIRECT';
      }
      if (service != null) {
        if (tag.isNotEmpty) plan.services[tag] = service;
        continue;
      }
      final Map<String, Object?>? proxy;
      try {
        proxy = protocol == 'freedom'
            ? _convertFreedom(outbound, tag)
            : _convertOutbound(outbound);
      } on _UnsupportedOutbound catch (error) {
        if (error.security) _securityLosses = true;
        _skip(error.node);
        continue;
      }
      if (proxy == null) {
        final protocol = outbound['protocol']?.toString() ?? 'outbound';
        _skip(
          SkippedNode(
            name: tag.isEmpty ? protocol : tag,
            kind: protocol,
            reason: SkippedNodeReason.protocol,
          ),
        );
        continue;
      }
      final mux = _asMap(outbound['mux']);
      if (mux != null && mux['enabled'] == true) {
        final concurrency = mux['concurrency'] is num
            ? (mux['concurrency'] as num).toInt()
            : null;
        final xudp = mux['xudpConcurrency'] is num
            ? (mux['xudpConcurrency'] as num).toInt()
            : null;
        final udp443 = mux['xudpProxyUDP443']?.toString() ?? '';
        final invalidUdp443 =
            udp443.isNotEmpty &&
            !const {'reject', 'allow', 'skip'}.contains(udp443);
        final vision =
            proxy['type'] == 'vless' &&
            (proxy['flow']?.toString().startsWith('xtls-rprx-vision') ?? false);
        if ((mux['concurrency'] != null && mux['concurrency'] is! num) ||
            (mux['xudpConcurrency'] != null &&
                mux['xudpConcurrency'] is! num)) {
          // Core would ignore the whole mux.cool block on a non-numeric value.
          proxy['x-import-losses'] = true;
        } else if (concurrency != null && concurrency < 0) {
          // Xray disables Mux entirely for a negative TCP concurrency.
        } else if (invalidUdp443) {
          proxy['x-import-losses'] = true;
        } else if (proxy['type'] != 'vless') {
          proxy['x-import-losses'] = true;
        } else {
          // Xray 26 raises 0..128 to 128; absent is zero before that.
          final udpPlain = xudp != null && xudp < 0;
          if (vision) {
            if (concurrency == null || concurrency == 0) {
              if (xudp != null && xudp > 0) {
                proxy['mux.cool'] = <String, Object?>{
                  'enabled': true,
                  'concurrency': 0,
                  'xudp-concurrency': xudp,
                  if (udp443.isNotEmpty) 'xudp-proxy-udp443': udp443,
                };
              } else if (udpPlain) {
                proxy['x-import-losses'] = true;
              }
            } else {
              proxy['x-import-losses'] = true;
            }
          } else {
            if (udpPlain) {
              proxy['x-import-losses'] = true;
            }
            final maxConcurrency = concurrency == null || concurrency <= 128
                ? 128
                : concurrency;
            proxy['mux.cool'] = <String, Object?>{
              'enabled': true,
              'max-concurrency': maxConcurrency,
              if (xudp != null && xudp > 0) 'xudp-concurrency': xudp,
              if (udp443.isNotEmpty && !udpPlain) 'xudp-proxy-udp443': udp443,
            };
          }
        }
      }
      if (_present(outbound['targetStrategy']) ||
          _present(outbound['sendThrough'])) {
        proxy['x-import-losses'] = true;
      }
      if (proxy.remove('x-security-loss') == true) _securityLosses = true;
      if (proxy.remove('x-import-losses') == true) _otherLosses = true;
      final transport = proxy.remove('x-unsupported-transport')?.toString();
      if (transport != null) {
        _skip(
          SkippedNode(
            name: _isGenericTag(tag, roles)
                ? proxy['server']?.toString() ?? tag
                : tag,
            kind: transport == 'splithttp' ? 'xhttp' : transport,
            reason: SkippedNodeReason.transport,
          ),
          handle: proxy['server']?.toString(),
        );
        continue;
      }
      final sockopt = _asMap(_asMap(outbound['streamSettings'])?['sockopt']);
      final dialerTag = sockopt?['dialerProxy']?.toString() ?? '';
      final generic = _isGenericTag(tag, roles) && proxy['server'] is String;
      final draft = _Draft(tag, proxy, generic, dialerTag);
      plan.drafts.add(draft);
      if (tag.isNotEmpty) plan.draftsByTag.putIfAbsent(tag, () => draft);
      if (position == 0) plan.firstDraft = draft;
    }

    for (final draft in plan.drafts) {
      _keyOf(plan, draft, {});
    }
    for (final draft in plan.drafts) {
      if (draft.chainLost) {
        final server = draft.proxy['server']?.toString() ?? '';
        _skip(
          SkippedNode(
            name: draft.generic
                ? server
                : draft.tag.isNotEmpty
                ? draft.tag
                : draft.proxy['name']?.toString() ?? '',
            kind: 'dialer-proxy',
            reason: SkippedNodeReason.protocol,
          ),
        );
        continue;
      }
      final node = _nodes.putIfAbsent(
        draft.key!,
        () => _Node(draft.proxy, draft.hopKey),
      );
      final server = draft.proxy['server']?.toString() ?? '';
      node.candidates.add(
        draft.generic
            ? (name: server, rank: _hostRank)
            : (
                name: draft.tag.isNotEmpty
                    ? draft.tag
                    : draft.proxy['name']?.toString() ?? '',
                rank: _tagRank,
              ),
      );
    }
    _readBalancers(plan);
    _readRules(plan);
    _chooseMain(plan);
    final main = plan.mainDraft;
    if (main != null && plan.remarks.isNotEmpty) {
      _nodes[main.key]?.candidates.add((
        name: plan.remarks,
        rank: _remarksRank,
      ));
    }
    return plan;
  }

  /// A bare freedom outbound is exactly DIRECT. Only settings that would be
  /// lost by collapsing it into the built-in DIRECT become a proxy node.
  bool _freedomNeedsNode(Map<String, Object?> outbound) {
    final settings = _asMap(outbound['settings']);
    if (settings != null) {
      if (settings['fragment'] != null) {
        final fragment = _asMap(settings['fragment']);
        if (fragment == null || fragment.isNotEmpty) return true;
      }
      if (settings.keys.any(
        (key) => !const {
          'fragment',
          'domainStrategy',
          'redirect',
          'noises',
        }.contains(key),
      )) {
        return true;
      }
      if (const [
        'domainStrategy',
        'redirect',
        'noises',
      ].any((key) => settings[key] != null)) {
        return true;
      }
    }
    final stream = _asMap(outbound['streamSettings']);
    final finalmask = _asMap(stream?['finalmask']);
    if (finalmask != null && finalmask.isNotEmpty) return true;
    final sockopt = _asMap(stream?['sockopt']);
    if (sockopt != null && sockopt.keys.any((key) => key != 'dialerProxy')) {
      return true;
    }
    final security = stream?['security']?.toString();
    if (security != null && security.isNotEmpty && security != 'none') {
      return true;
    }
    final network = stream?['network']?.toString();
    return network != null &&
        network.isNotEmpty &&
        network != 'tcp' &&
        network != 'raw';
  }

  Map<String, Object?> _convertFreedom(
    Map<String, Object?> outbound,
    String name,
  ) {
    final settings = _asMap(outbound['settings']) ?? const {};
    final proxy = <String, Object?>{
      'name': name.isEmpty ? 'freedom' : name,
      'type': 'freedom',
    };
    final stream = _asMap(outbound['streamSettings']);
    final finalmask = _asMap(stream?['finalmask']);
    Object? fragmentSource = settings['fragment'];
    if (finalmask != null) {
      final tcp = finalmask['tcp'];
      Map<String, Object?>? maskSettings;
      if (tcp is List &&
          tcp.length == 1 &&
          tcp.single is Map<String, Object?>) {
        final mask = tcp.single as Map<String, Object?>;
        if (mask['type']?.toString().toLowerCase() == 'fragment') {
          maskSettings = _asMap(mask['settings']);
        }
      }
      if (maskSettings != null) {
        if (fragmentSource != null) _otherLosses = true;
        fragmentSource = maskSettings;
      } else if (_present(tcp)) {
        _otherLosses = true;
      }
      if (_present(finalmask['udp']) || _present(finalmask['quicParams'])) {
        _otherLosses = true;
      }
      for (final key in finalmask.keys) {
        if (!const {'tcp', 'udp', 'quicParams'}.contains(key)) {
          _otherLosses = true;
        }
      }
    }
    final fragment = _freedomFragmentOptions(fragmentSource);
    if (fragment.isNotEmpty) proxy['fragment'] = fragment;

    _applyFreedomSockopt(proxy, _asMap(stream?['sockopt']));

    final domainStrategy =
        settings['domainStrategy']?.toString().trim().toLowerCase() ?? '';
    if (domainStrategy.isNotEmpty && domainStrategy != 'asis') {
      _otherLosses = true;
    }
    if (_present(settings['redirect']) || _present(settings['noises'])) {
      _otherLosses = true;
    }
    for (final key in settings.keys) {
      if (!const {
        'fragment',
        'domainStrategy',
        'redirect',
        'noises',
      }.contains(key)) {
        _otherLosses = true;
      }
    }
    final security = stream?['security']?.toString();
    if (security != null && security.isNotEmpty && security != 'none') {
      _securityLosses = true;
    }
    final network = stream?['network']?.toString();
    if (network != null &&
        network.isNotEmpty &&
        network != 'tcp' &&
        network != 'raw') {
      _otherLosses = true;
    }
    return proxy;
  }

  Map<String, Object?> _freedomFragmentOptions(Object? raw) {
    if (raw == null) return const {};
    if (raw is! Map<String, Object?>) {
      _otherLosses = true;
      return const {};
    }
    final options = <String, Object?>{};
    void take(String from, String to) {
      if (!raw.containsKey(from)) return;
      final value = raw[from];
      if (value != null) options[to] = value.toString();
    }

    take('packets', 'packets');
    take('length', 'length');
    take('interval', 'interval');
    if (raw.containsKey('delay') && !options.containsKey('interval')) {
      final delay = raw['delay'];
      if (delay != null) options['interval'] = delay.toString();
    }
    take('maxSplit', 'max-split');
    take('split', 'split');
    take('wait', 'wait');
    take('fallbackDelay', 'fallback-delay');
    for (final key in const ['lengths', 'delays']) {
      final value = raw[key];
      if (value is! List) continue;
      if (value.length == 1) {
        options[key == 'lengths' ? 'length' : 'interval'] = value.first
            .toString();
      } else if (value.isNotEmpty) {
        _otherLosses = true;
      }
    }
    for (final key in raw.keys) {
      if (!const {
        'packets',
        'length',
        'interval',
        'delay',
        'maxSplit',
        'split',
        'wait',
        'fallbackDelay',
        'lengths',
        'delays',
      }.contains(key)) {
        _otherLosses = true;
      }
    }
    final split = options['split']?.toString().toLowerCase() ?? '';
    if (!const {'', 'length', 'sni'}.contains(split)) {
      _otherLosses = true;
      return const {};
    }
    final wait = options['wait']?.toString().toLowerCase() ?? '';
    if (!const {'', 'interval', 'ack'}.contains(wait)) {
      _otherLosses = true;
      return const {};
    }
    final length = options['length']?.toString() ?? '';
    if (split != 'sni' && length.isEmpty) {
      // The core rejects a length-less fragment; keep the outbound direct
      // instead of writing a profile that cannot load.
      _otherLosses = true;
      return const {};
    }
    return options;
  }

  void _applyFreedomSockopt(
    Map<String, Object?> proxy,
    Map<String, Object?>? sockopt,
  ) {
    if (sockopt == null) return;
    final options = <String, Object?>{};
    void take(String from, String to) {
      final value = sockopt[from];
      if (value != null) options[to] = value;
    }

    take('tcpCongestion', 'tcp-congestion');
    take('tcpUserTimeout', 'tcp-user-timeout');
    take('tcpKeepAliveIdle', 'tcp-keep-alive-idle');
    take('tcpKeepAliveInterval', 'tcp-keep-alive-interval');
    if (sockopt['tcpFastOpen'] is bool) {
      proxy['tfo'] = sockopt['tcpFastOpen'];
    } else if (sockopt['tcpFastOpen'] != null) {
      _otherLosses = true;
    }
    if (sockopt['tcpMptcp'] is bool) {
      proxy['mptcp'] = sockopt['tcpMptcp'];
    } else if (sockopt['tcpMptcp'] != null) {
      _otherLosses = true;
    }
    final iface = sockopt['interface']?.toString() ?? '';
    if (iface.isNotEmpty) proxy['interface-name'] = iface;
    final mark = sockopt['mark'];
    if (mark is num) {
      proxy['routing-mark'] = mark;
    } else if (mark != null) {
      _otherLosses = true;
    }
    final custom = sockopt['customSockopt'];
    if (custom is List) {
      final items = <Map<String, Object?>>[];
      for (final entry in custom) {
        if (entry is! Map<String, Object?>) {
          _otherLosses = true;
          continue;
        }
        final item = <String, Object?>{
          for (final key in const [
            'system',
            'network',
            'level',
            'opt',
            'type',
            'value',
          ])
            if (entry.containsKey(key)) key: entry[key],
        };
        if (item['opt'] == null || item['value'] == null) {
          _otherLosses = true;
        } else {
          items.add(item);
        }
      }
      if (items.isNotEmpty) options['custom-sockopt'] = items;
    } else if (custom != null) {
      _otherLosses = true;
    }
    for (final key in sockopt.keys) {
      if (!const {
        'tcpCongestion',
        'tcpUserTimeout',
        'tcpKeepAliveIdle',
        'tcpKeepAliveInterval',
        'tcpFastOpen',
        'tcpMptcp',
        'interface',
        'mark',
        'customSockopt',
        'dialerProxy',
      }.contains(key)) {
        _otherLosses = true;
      }
    }
    if (options.isNotEmpty) proxy['sockopt'] = options;
  }

  void _readAmnezia(_Plan plan) {
    final servers = plan.source['servers'];
    if (servers is! List) return;
    for (final server in servers) {
      if (server is! Map<String, Object?>) continue;
      final name = (server['name'] ?? server['remark'])?.toString();
      final conf = tryBase64Decode(server['config']?.toString() ?? '');
      final proxy = conf == null
          ? null
          : parseAwgConf(
              conf,
              name: name == null || name.isEmpty ? null : name,
            );
      if (proxy == null) {
        _skip(
          SkippedNode(
            name: name == null || name.isEmpty ? 'amneziawg' : name,
            kind: 'amneziawg',
            reason: SkippedNodeReason.protocol,
          ),
        );
        continue;
      }
      final key = _fingerprint(proxy);
      _nodes.putIfAbsent(key, () => _Node(proxy, null)).candidates.add((
        name: proxy['name']! as String,
        rank: _tagRank,
      ));
      plan.awgKeys.add(key);
    }
  }

  String _keyOf(_Plan plan, _Draft draft, Set<_Draft> chain) {
    final cached = draft.key;
    if (cached != null) return cached;
    var key = _fingerprint(draft.proxy);
    final hop = plan.draftsByTag[draft.dialerTag];
    if (hop != null) {
      if (identical(hop, draft) || !chain.add(draft)) {
        draft.chainLost = true;
      } else {
        draft.hopKey = _keyOf(plan, hop, chain);
        chain.remove(draft);
        if (hop.chainLost) draft.chainLost = true;
        key = '$key>${draft.hopKey}';
      }
    } else if (draft.dialerTag.isNotEmpty) {
      if (plan.services[draft.dialerTag] == 'DIRECT') {
        _otherLosses = true;
      } else {
        // An unresolvable hop must not leave the node dialing from the
        // user's own address; the node is skipped below and reported.
        draft.chainLost = true;
        _securityLosses = true;
      }
    }
    return draft.key = key;
  }

  void _readBalancers(_Plan plan) {
    final raw = _asMap(plan.source['routing'])?['balancers'];
    if (raw is! List) return;
    for (final balancer in raw) {
      if (balancer is! Map<String, Object?>) continue;
      final tag = balancer['tag']?.toString() ?? '';
      final selector = balancer['selector'];
      final prefixes = <String>[
        if (selector is List)
          for (final entry in selector)
            if (entry.toString().isNotEmpty) entry.toString(),
      ];
      if (tag.isEmpty || prefixes.isEmpty) continue;
      final strategy = _asMap(balancer['strategy']);
      final ranked = _rankPrefixes(
        prefixes,
        _asMap(strategy?['settings'])?['costs'],
      );
      final members = <String>[];
      for (final prefix in ranked.prefixes) {
        for (final draft in plan.drafts) {
          if (draft.chainLost ||
              draft.tag.isEmpty ||
              !draft.tag.startsWith(prefix)) {
            continue;
          }
          if (!members.contains(draft.key)) members.add(draft.key!);
        }
      }
      final fallbackTag = balancer['fallbackTag']?.toString() ?? '';
      final fallback = const {'direct', 'block'}.contains(fallbackTag)
          ? null
          : plan.draftsByTag[fallbackTag];
      if (fallback != null &&
          !fallback.chainLost &&
          !members.contains(fallback.key)) {
        members.add(fallback.key!);
      }
      if (members.isEmpty) continue;
      plan.balancers.add(_Balancer(tag, balancer, members, ranked.tiered));
    }
  }

  void _readRules(_Plan plan) {
    final rules = _asMap(plan.source['routing'])?['rules'];
    if (rules is! List) return;
    for (final rule in rules) {
      if (rule is! Map<String, Object?>) continue;
      final type = rule['type'];
      if (type == null || type == 'field') {
        plan.rules.add(rule);
      } else {
        _otherLosses = true;
      }
    }
  }

  void _chooseMain(_Plan plan) {
    for (final rule in plan.rules) {
      if (!_isCatchAll(rule)) continue;
      plan.mainBalancer = plan.balancerOf(rule['balancerTag']);
      if (plan.mainBalancer == null) {
        plan.mainDraft = plan.draftsByTag[rule['outboundTag']?.toString()];
      }
      break;
    }
    if (plan.mainDraft?.chainLost ?? false) plan.mainDraft = null;
    if (plan.mainBalancer == null && plan.mainDraft == null) {
      plan.mainDraft = plan.firstDraft;
      if (plan.mainDraft?.chainLost ?? false) plan.mainDraft = null;
    }
    if (plan.mainBalancer == null && plan.mainDraft == null) {
      plan.mainBalancer = plan.balancers.firstOrNull;
    }
    if (plan.mainBalancer == null && plan.mainDraft == null) {
      plan.mainDraft = plan.drafts
          .where((draft) => !draft.chainLost)
          .firstOrNull;
    }
  }

  Map<String, Object?> _group(_Plan plan, _Balancer balancer, String name) {
    final kind = _asMap(
      balancer.source['strategy'],
    )?['type']?.toString().toLowerCase();
    final group = <String, Object?>{
      'name': name,
      'type': 'url-test',
      'proxies': [for (final key in balancer.memberKeys) ?_names[key]],
      ..._healthCheck(plan.source),
    };
    if (balancer.tiered) {
      group['type'] = 'fallback';
    } else if (kind == 'leastload') {
      group['tolerance'] = 50;
    } else if (kind == null ||
        kind.isEmpty ||
        kind == 'random' ||
        kind == 'roundrobin') {
      group['type'] = 'load-balance';
      group['strategy'] = 'round-robin';
    }
    group['hidden'] = true;
    return group;
  }

  List<String> _entries() {
    final entries = <String>[];
    final listed = <String>{};
    void add(String? name) {
      if (name != null && listed.add(name)) entries.add(name);
    }

    for (final plan in _plans) {
      plan.awgKeys.map((key) => _names[key]).forEach(add);
      final mainBalancer = plan.mainBalancer;
      final mainDraft = plan.mainDraft;
      if (mainBalancer != null) {
        add(_groupNames[mainBalancer]);
      } else if (mainDraft != null) {
        add(_names[mainDraft.key]);
      }
      final claimed = <String>{
        for (final balancer in plan.balancers) ...balancer.memberKeys,
        for (final draft in plan.drafts) ?draft.hopKey,
        ?mainDraft?.key,
      };
      for (final draft in plan.drafts) {
        if (!claimed.contains(draft.key)) add(_names[draft.key]);
      }
    }
    return entries;
  }

  List<String> _rules() {
    final result = <String>[];
    final seen = <String>{};
    for (final plan in _plans) {
      final routing = _asMap(plan.source['routing']);
      final strategy = routing?['domainStrategy']?.toString().toLowerCase();
      final noResolve =
          strategy == null || strategy.isEmpty || strategy == 'asis';
      for (final rule in plan.rules) {
        if (_isCatchAll(rule)) break;
        final target = _ruleTarget(plan, rule);
        final fields = _rulePredicates(
          rule,
          onLoss: () => _otherLosses = true,
          onProtocols: target == null ? null : _recordProtocolUse,
        );
        if (target == null || fields == null) {
          _otherLosses = true;
          continue;
        }
        for (final line in _ruleLines(fields, target, noResolve)) {
          if (seen.add(line)) result.add(line);
        }
      }
    }
    return result;
  }

  String? _ruleTarget(_Plan plan, Map<String, Object?> rule) {
    final balancerTag = rule['balancerTag']?.toString() ?? '';
    if (balancerTag.isNotEmpty) {
      final balancer = plan.balancerOf(balancerTag);
      if (balancer == null) return null;
      return identical(balancer, plan.mainBalancer)
          ? 'PROXY'
          : _groupNames[balancer];
    }
    final tag = rule['outboundTag']?.toString() ?? '';
    if (tag.isEmpty) return null;
    final draft = plan.draftsByTag[tag];
    if (draft != null) {
      return draft.key == plan.mainDraft?.key ? 'PROXY' : _names[draft.key];
    }
    final service = plan.services[tag];
    if (service != null) return service.isEmpty ? null : service;
    return switch (tag.toLowerCase()) {
      'direct' => 'DIRECT',
      'block' || 'blocked' || 'blackhole' => 'REJECT',
      _ => null,
    };
  }
}

const _ruleConditions = {
  'domain',
  'ip',
  'port',
  'network',
  'source',
  'sourcePort',
  'protocol',
};
const _ruleMetadata = {
  'type',
  'outboundTag',
  'balancerTag',
  'ruleTag',
  'domainMatcher',
  'remarks',
};

bool _isCatchAll(Map<String, Object?> rule) {
  if (rule.keys.any(
    (key) => key != 'network' && !_ruleMetadata.contains(key),
  )) {
    return false;
  }
  return !rule.containsKey('network') || _coversBothNetworks(rule['network']);
}

bool _coversBothNetworks(Object? value) {
  final networks = _splitList(value).map((item) => item.trim()).toSet();
  return networks.containsAll({'tcp', 'udp'});
}

class _Predicate {
  const _Predicate(this.text, {this.ip = false});

  final String text;
  final bool ip;
}

List<List<_Predicate>>? _rulePredicates(
  Map<String, Object?> rule, {
  void Function()? onLoss,
  void Function(Set<String> protocols, Object? port)? onProtocols,
}) {
  if (rule.keys.any(
    (key) => !_ruleConditions.contains(key) && !_ruleMetadata.contains(key),
  )) {
    return null;
  }
  final fields = <List<_Predicate>>[];
  for (final entry in <(String, List<_Predicate> Function(Object?))>[
    ('domain', _domainPredicates),
    ('ip', _ipPredicates),
    ('port', _portPredicates),
    ('network', _networkPredicates),
    ('source', _sourcePredicates),
    ('sourcePort', _sourcePortPredicates),
    (
      'protocol',
      (value) => _protocolPredicates(
        value,
        (protocols) => onProtocols?.call(protocols, rule['port']),
      ),
    ),
  ]) {
    final value = rule[entry.$1];
    if (value == null) continue;
    if (entry.$1 == 'network' && _coversBothNetworks(value)) continue;
    final predicates = entry.$2(value);
    if (predicates.isEmpty) return null;
    if (predicates.length < _ruleValueCount(value)) onLoss?.call();
    fields.add(predicates);
  }
  return fields.isEmpty ? null : fields;
}

int _ruleValueCount(Object? value) => switch (value) {
  String() => value.split(',').where((entry) => entry.trim().isNotEmpty).length,
  List() => value.where((entry) => entry.toString().isNotEmpty).length,
  num() => 1,
  _ => 0,
};

List<String> _ruleLines(
  List<List<_Predicate>> fields,
  String target,
  bool noResolve,
) {
  String suffix(_Predicate predicate) =>
      noResolve && predicate.ip ? ',no-resolve' : '';
  if (fields.length == 1) {
    return [
      for (final predicate in fields.single)
        '${predicate.text},$target${suffix(predicate)}',
    ];
  }
  final terms = [
    for (final alternatives in fields)
      alternatives.length == 1
          ? '${alternatives.single.text}${suffix(alternatives.single)}'
          : 'OR,(${alternatives.map((item) => '(${item.text}${suffix(item)})').join(',')})',
  ];
  return ['AND,(${terms.map((item) => '($item)').join(',')}),$target'];
}

Iterable<String> _splitList(Object? value) => switch (value) {
  String() => value.split(','),
  List() => value.map((entry) => entry.toString()),
  num() => [value.toString()],
  _ => const Iterable<String>.empty(),
};

List<_Predicate> _domainPredicates(Object? value) {
  if (value is! List) return const [];
  return [for (final entry in value) ?_domainPredicate(entry.toString())];
}

_Predicate? _domainPredicate(String value) {
  final text = switch (value) {
    _ when value.startsWith('geosite:') => 'GEOSITE,${value.substring(8)}',
    _ when value.startsWith('full:') => 'DOMAIN,${value.substring(5)}',
    _ when value.startsWith('domain:') => 'DOMAIN-SUFFIX,${value.substring(7)}',
    _ when value.startsWith('keyword:') =>
      'DOMAIN-KEYWORD,${value.substring(8)}',
    _ when value.startsWith('regexp:') => 'DOMAIN-REGEX,${value.substring(7)}',
    _ when value.contains(':') => null,
    _ => 'DOMAIN-SUFFIX,$value',
  };
  return text == null || text.endsWith(',') ? null : _Predicate(text);
}

final _ipv4Pattern = RegExp(r'^\d{1,3}(\.\d{1,3}){3}(/\d{1,2})?$');
final _ipv6Pattern = RegExp(r'^[0-9a-fA-F:.]*:[0-9a-fA-F:.]*(/\d{1,3})?$');

List<_Predicate> _ipPredicates(Object? value) {
  if (value is! List) return const [];
  return [for (final entry in value) ?_ipPredicate(entry.toString())];
}

_Predicate? _ipPredicate(String value) {
  if (value.startsWith('geoip:')) {
    final code = value.substring(6);
    if (code.isEmpty || code.startsWith('!')) return null;
    return _Predicate('GEOIP,${code == 'private' ? 'lan' : code}', ip: true);
  }
  if (_ipv4Pattern.hasMatch(value)) {
    return _Predicate(
      'IP-CIDR,${value.contains('/') ? value : '$value/32'}',
      ip: true,
    );
  }
  if (_ipv6Pattern.hasMatch(value)) {
    return _Predicate(
      'IP-CIDR6,${value.contains('/') ? value : '$value/128'}',
      ip: true,
    );
  }
  return null;
}

List<_Predicate> _sourcePortPredicates(Object? value) => [
  for (final port in _splitList(value))
    if (port.trim().isNotEmpty) _Predicate('SRC-PORT,${port.trim()}'),
];

List<_Predicate> _sourcePredicates(Object? value) {
  if (value is! List) return const [];
  return [for (final entry in value) ?_sourcePredicate(entry.toString())];
}

_Predicate? _sourcePredicate(String value) {
  if (value.startsWith('geoip:')) {
    final code = value.substring(6);
    if (code.isEmpty || code.startsWith('!')) return null;
    return _Predicate('SRC-GEOIP,${code == 'private' ? 'lan' : code}');
  }
  if (_ipv4Pattern.hasMatch(value)) {
    return _Predicate(
      'SRC-IP-CIDR,${value.contains('/') ? value : '$value/32'}',
    );
  }
  if (_ipv6Pattern.hasMatch(value)) {
    return _Predicate(
      'SRC-IP-CIDR,${value.contains('/') ? value : '$value/128'}',
    );
  }
  return null;
}

List<_Predicate> _portPredicates(Object? value) => [
  for (final port in _splitList(value))
    if (port.trim().isNotEmpty) _Predicate('DST-PORT,${port.trim()}'),
];

List<_Predicate> _networkPredicates(Object? value) => [
  for (final network in _splitList(value))
    if (network.trim() == 'tcp' || network.trim() == 'udp')
      _Predicate('NETWORK,${network.trim()}'),
];

const _knownProtocols = {'http', 'tls', 'quic', 'bittorrent'};

List<_Predicate> _protocolPredicates(
  Object? value,
  void Function(Set<String>)? onProtocols,
) {
  final names = <String>{};
  final predicates = <_Predicate>[];
  for (final protocol in _splitList(value)) {
    final name = protocol.trim().toLowerCase();
    if (!_knownProtocols.contains(name)) continue;
    names.add(name);
    predicates.add(_Predicate('PROTOCOL,$name'));
  }
  if (names.isNotEmpty) onProtocols?.call(names);
  return predicates;
}

Map<String, Object?> _healthCheck(Map<String, Object?> config) {
  final burst = _asMap(config['burstObservatory']);
  final observatory = _asMap(config['observatory']);
  if (burst == null && observatory == null) return const {};
  final String url;
  final int intervalMs;
  var timeoutMs = 5000;
  if (burst != null) {
    final ping = _asMap(burst['pingConfig']);
    url =
        _nonEmpty(ping?['destination']) ??
        'https://www.gstatic.com/generate_204';
    intervalMs = _positive(goDurationMilliseconds(ping?['interval'])) ?? 60000;
    timeoutMs =
        _positive(goDurationMilliseconds(ping?['timeout'])) ?? timeoutMs;
  } else {
    url =
        _nonEmpty(observatory!['probeURL']) ??
        _nonEmpty(observatory['probeUrl']) ??
        'https://www.google.com/generate_204';
    intervalMs =
        _positive(goDurationMilliseconds(observatory['probeInterval'])) ??
        10000;
  }
  final seconds = (intervalMs / 1000).ceil();
  return {
    'url': url,
    'interval': seconds < 30 ? 30 : seconds,
    'timeout': timeoutMs,
  };
}

String? _nonEmpty(Object? value) {
  final text = value?.toString().trim() ?? '';
  return text.isEmpty ? null : text;
}

int? _positive(int? value) => value != null && value > 0 ? value : null;

({List<String> prefixes, bool tiered}) _rankPrefixes(
  List<String> prefixes,
  Object? costs,
) {
  if (costs is! List || costs.isEmpty) {
    return (prefixes: prefixes, tiered: false);
  }
  final weights = <String, double>{
    for (final prefix in prefixes) prefix: _costOf(prefix, costs),
  };
  if (weights.values.toSet().length < 2) {
    return (prefixes: prefixes, tiered: false);
  }
  final ordered = [...prefixes]
    ..sort((a, b) {
      final byCost = weights[a]!.compareTo(weights[b]!);
      return byCost != 0 ? byCost : prefixes.indexOf(a) - prefixes.indexOf(b);
    });
  return (prefixes: ordered, tiered: true);
}

double _costOf(String prefix, List<Object?> costs) {
  for (final cost in costs) {
    if (cost is! Map<String, Object?>) continue;
    final match = cost['match']?.toString() ?? '';
    if (match.isEmpty) continue;
    final hit = cost['regexp'] == true
        ? (_tryRegExp(match)?.hasMatch(prefix) ?? false)
        : prefix.contains(match);
    if (hit) return _toDouble(cost['value']) ?? 1;
  }
  return 1;
}

RegExp? _tryRegExp(String pattern) {
  try {
    return RegExp(pattern);
  } on FormatException {
    return null;
  }
}

class _NameAllocator {
  _NameAllocator(Iterable<String> reserved) : _taken = {...reserved};

  final Set<String> _taken;
  final _nextSuffix = <String, int>{};

  String take(String base) {
    if (_taken.add(base)) return base;
    var suffix = _nextSuffix[base] ?? 2;
    var name = '$base $suffix';
    while (!_taken.add(name)) {
      name = '$base ${++suffix}';
    }
    _nextSuffix[base] = suffix + 1;
    return name;
  }
}

class _UnsupportedOutbound implements Exception {
  const _UnsupportedOutbound(this.node, {this.security = false});

  final SkippedNode node;
  final bool security;
}

final _genericTagPattern = RegExp(
  r'^(proxy|node|server|primary|backup|main|out|outbound|direct|block)'
  r'([-_ ]?\d+)?$',
  caseSensitive: false,
);

bool _isGenericTag(String tag, [Set<String> roles = const {}]) {
  final trimmed = tag.trim();
  if (trimmed.isEmpty) return true;
  if (_genericTagPattern.hasMatch(trimmed)) return true;
  return roles.any(trimmed.startsWith);
}

Set<String> _roleTags(Map<String, Object?> config) {
  final balancers = _asMap(config['routing'])?['balancers'];
  if (balancers is! List) return const {};
  return <String>{
    for (final balancer in balancers)
      if (balancer is Map<String, Object?>) ...[
        ...?(balancer['selector'] as List?)?.map((e) => e.toString()),
        ?balancer['fallbackTag']?.toString(),
      ],
  }..removeWhere((tag) => tag.isEmpty);
}

String _fingerprint(Map<String, Object?> proxy) {
  final keys = proxy.keys.where((k) => k != 'name').toList()..sort();
  return '[${[for (final k in keys) '$k:${_canon(proxy[k])}'].join(',')}]';
}

String _canon(Object? value) {
  if (value is Map<String, Object?>) {
    final keys = value.keys.toList()..sort();
    return '{${[for (final k in keys) '$k:${_canon(value[k])}'].join(',')}}';
  }
  if (value is List) return '[${value.map(_canon).join(',')}]';
  return jsonEncode(value);
}

bool _isXrayConfig(Map<String, Object?> config) {
  if (config['type'] == 'amneziawg') return true;
  final outbounds = config['outbounds'];
  return outbounds is List &&
      outbounds.any(
        (outbound) => outbound is Map && outbound['protocol'] is String,
      ) &&
      !outbounds.any(
        (outbound) => outbound is Map && outbound['type'] is String,
      );
}

List<Map<String, Object?>> _configsOf(Object? decoded) {
  if (decoded is Map<String, Object?> && _isXrayConfig(decoded)) {
    return [decoded];
  }
  if (decoded is List) {
    if (decoded.any(
      (entry) =>
          entry is Map<String, Object?> &&
          entry.containsKey('outbounds') &&
          !_isXrayConfig(entry),
    )) {
      return const [];
    }
    return [
      for (final entry in decoded)
        if (entry is Map<String, Object?> && _isXrayConfig(entry)) entry,
    ];
  }
  return const [];
}

Object? _tryJson(String body) {
  try {
    return jsonDecode(body);
  } catch (_) {
    return null;
  }
}

Map<String, Object?>? _convertOutbound(Map<String, Object?> outbound) {
  final protocol = outbound['protocol']?.toString() ?? '';
  final tag = outbound['tag']?.toString() ?? '';
  final name = tag;

  return switch (protocol) {
    'vless' => _convertVless(outbound, name),
    'vmess' => _convertVmess(outbound, name),
    'trojan' => _convertTrojan(outbound, name),
    'shadowsocks' => _convertShadowsocks(outbound, name),
    'http' => _convertHttp(outbound, name),
    'socks' => _convertSocks(outbound, name),
    'wireguard' => _convertWireguardOutbound(outbound, name),
    'hysteria' => _convertHysteria(outbound, name),
    'masque' => _convertMasque(outbound, name),
    '' || 'freedom' || 'blackhole' || 'dns' => null,
    _ => throw _UnsupportedOutbound(
      SkippedNode(
        name: name.isEmpty ? protocol : name,
        kind: protocol,
        reason: SkippedNodeReason.protocol,
      ),
    ),
  };
}

Map<String, Object?>? _convertVless(
  Map<String, Object?> outbound,
  String name,
) {
  final settings = outbound['settings'];
  if (settings is! Map<String, Object?>) return null;
  final vnext = _firstOf(settings['vnext']);
  if (vnext == null) return null;
  final users = _firstOf(vnext['users']);
  if (users == null) return null;
  final multipleEndpoints =
      settings['vnext'] is List && (settings['vnext'] as List).length > 1 ||
      vnext['users'] is List && (vnext['users'] as List).length > 1;

  final server = vnext['address']?.toString();
  final port = _toInt(vnext['port']);
  final uuid = users['id']?.toString();
  if (server == null || server.isEmpty || port == null || uuid == null) {
    return null;
  }

  final proxy = <String, Object?>{
    'name': name.isEmpty ? server : name,
    'type': 'vless',
    'server': server,
    'port': port,
    'uuid': uuid,
    'udp': true,
    if (multipleEndpoints) 'x-import-losses': true,
  };
  final rawFlow = users['flow']?.toString() ?? '';
  final flow = sanitizeVlessFlow(rawFlow);
  if (flow != null) {
    proxy['flow'] = flow;
    if (rawFlow != flow) proxy['x-import-losses'] = true;
  } else if (rawFlow.isNotEmpty) {
    proxy['x-import-losses'] = true;
  }
  final encryption = users['encryption']?.toString() ?? '';
  if (encryption.isNotEmpty && encryption != 'none') {
    if (isValidVlessEncryption(encryption)) {
      proxy['encryption'] = encryption;
    } else {
      throw _UnsupportedOutbound(
        SkippedNode(
          name: name,
          kind: 'encryption',
          reason: SkippedNodeReason.protocol,
        ),
      );
    }
  }

  _applyStreamSettings(
    proxy,
    outbound['streamSettings'],
    type: 'vless',
    fallbackSni: server,
  );
  return proxy;
}

Map<String, Object?>? _convertVmess(
  Map<String, Object?> outbound,
  String name,
) {
  final settings = outbound['settings'];
  if (settings is! Map<String, Object?>) return null;
  final vnext = _firstOf(settings['vnext']);
  if (vnext == null) return null;
  final users = _firstOf(vnext['users']);
  if (users == null) return null;
  final multipleEndpoints =
      settings['vnext'] is List && (settings['vnext'] as List).length > 1 ||
      vnext['users'] is List && (vnext['users'] as List).length > 1;

  final server = vnext['address']?.toString();
  final port = _toInt(vnext['port']);
  final uuid = users['id']?.toString();
  if (server == null || server.isEmpty || port == null || uuid == null) {
    return null;
  }

  final proxy = <String, Object?>{
    'name': name.isEmpty ? server : name,
    'type': 'vmess',
    'server': server,
    'port': port,
    'uuid': uuid,
    'alterId': _toInt(users['alterId']) ?? 0,
    'cipher': sanitizeVmessCipher(users['security']?.toString() ?? 'auto'),
    'udp': true,
    if (multipleEndpoints) 'x-import-losses': true,
  };

  if (users['globalPadding'] == true) proxy['global-padding'] = true;
  if (users['authenticatedLength'] == true) {
    proxy['authenticated-length'] = true;
  }
  _applyStreamSettings(
    proxy,
    outbound['streamSettings'],
    type: 'vmess',
    fallbackSni: server,
  );
  return proxy;
}

Map<String, Object?>? _convertTrojan(
  Map<String, Object?> outbound,
  String name,
) {
  final proxy = _fromServersList(
    outbound,
    name,
    'trojan',
    credentialKey: 'password',
  );
  if (proxy == null) return proxy;
  _applyStreamSettings(
    proxy,
    outbound['streamSettings'],
    type: 'trojan',
    fallbackSni: proxy['server']! as String,
  );
  return proxy;
}

Map<String, Object?>? _convertShadowsocks(
  Map<String, Object?> outbound,
  String name,
) {
  final proxy = _fromServersList(
    outbound,
    name,
    'ss',
    credentialKey: 'password',
    extraKey: 'method',
  );
  final stream = _asMap(outbound['streamSettings']);
  if (proxy != null && stream != null) {
    final unsupported = stream.entries.any((entry) {
      final value = entry.value;
      return switch (entry.key) {
        'network' || 'method' =>
          value != null && !const {'tcp', 'raw', ''}.contains(value.toString()),
        'security' =>
          value != null && !const {'none', ''}.contains(value.toString()),
        'sockopt' => false,
        _ => _present(value),
      };
    });
    if (unsupported) {
      // mihomo's ss outbound has no streamSettings; emitting it without the
      // transport would produce a node that cannot connect.
      proxy['x-unsupported-transport'] = 'shadowsocks';
    } else if (applyXraySockopt(proxy, stream['sockopt'])) {
      proxy['x-import-losses'] = true;
    }
  }
  return proxy;
}

Map<String, Object?>? _convertHttp(Map<String, Object?> outbound, String name) {
  final proxy = _fromServersList(
    outbound,
    name,
    'http',
    credentialKey: null,
    includeHeaders: true,
  );
  if (proxy == null) return null;
  _applyStreamSettings(
    proxy,
    outbound['streamSettings'],
    type: 'http',
    fallbackSni: proxy['server']! as String,
  );
  return proxy;
}

Map<String, Object?>? _convertSocks(
  Map<String, Object?> outbound,
  String name,
) {
  final proxy = _fromServersList(outbound, name, 'socks5', credentialKey: null);
  if (proxy == null) return null;
  _applyStreamSettings(
    proxy,
    outbound['streamSettings'],
    type: 'socks5',
    fallbackSni: proxy['server']! as String,
  );
  return proxy;
}

Map<String, Object?>? _fromServersList(
  Map<String, Object?> outbound,
  String name,
  String type, {
  required String? credentialKey,
  String? extraKey,
  bool includeHeaders = false,
}) {
  final settings = outbound['settings'];
  if (settings is! Map<String, Object?>) return null;
  final servers = _firstOf(settings['servers']) ?? settings;
  final server = servers['address']?.toString();
  final port = _toInt(servers['port']);
  if (server == null || server.isEmpty || port == null) return null;

  final multipleServers =
      settings['servers'] is List && (settings['servers'] as List).length > 1;
  final proxy = <String, Object?>{
    'name': name.isEmpty ? server : name,
    'type': type,
    'server': server,
    'port': port,
    'udp': true,
    if (multipleServers) 'x-import-losses': true,
  };
  if (credentialKey != null) {
    final credential = servers[credentialKey]?.toString();
    if (credential == null || credential.isEmpty) return null;
    proxy[credentialKey == 'password' ? 'password' : credentialKey] =
        credential;
  }
  if (extraKey != null) {
    final extra = servers[extraKey]?.toString();
    if (extra != null && extra.isNotEmpty) {
      proxy[extraKey == 'method' ? 'cipher' : extraKey] = extra;
    }
  }
  final users = _firstOf(servers['users']);
  final user = users?['user']?.toString() ?? servers['user']?.toString();
  final pass = users?['pass']?.toString() ?? servers['pass']?.toString();
  if (user != null && user.isNotEmpty) proxy['username'] = user;
  if (pass != null && pass.isNotEmpty) proxy['password'] = pass;
  if (includeHeaders) {
    final headers = _stringHeaders(servers['headers']);
    if (headers.isNotEmpty) proxy['headers'] = headers;
  }
  return proxy;
}

Map<String, Object?>? _convertHysteria(
  Map<String, Object?> outbound,
  String name,
) {
  final settings = _asMap(outbound['settings']);
  if (settings == null) return null;
  final server =
      _nonEmpty(settings['address']) ?? _nonEmpty(settings['server']);
  final port = _toInt(settings['port']);
  final version = _toInt(settings['version']);
  if (server == null || port == null || version != 2) return null;

  final stream = _asMap(outbound['streamSettings']);
  final hysteria = _asMap(stream?['hysteriaSettings']);
  if (hysteria == null || _toInt(hysteria['version']) != 2) return null;
  final network =
      stream?['network']?.toString() ?? stream?['method']?.toString() ?? '';
  if (network.isNotEmpty && network != 'hysteria') {
    throw _UnsupportedOutbound(
      SkippedNode(
        name: name.isEmpty ? server : name,
        kind: 'hysteria',
        reason: SkippedNodeReason.transport,
      ),
    );
  }
  final security = (stream?['security']?.toString() ?? '').toLowerCase();
  if (security.isNotEmpty && security != 'none' && security != 'tls') {
    throw _UnsupportedOutbound(
      SkippedNode(
        name: name.isEmpty ? server : name,
        kind: 'hysteria',
        reason: SkippedNodeReason.protocol,
      ),
      security: true,
    );
  }

  final proxy = <String, Object?>{
    'name': name.isEmpty ? server : name,
    'type': 'hysteria2',
    'server': server,
    'port': port,
    'udp': true,
  };
  final auth = _nonEmpty(hysteria['auth']);
  if (auth != null) proxy['password'] = auth;
  var losses = false;
  final tls = _asMap(stream?['tlsSettings']);
  if (tls != null) {
    final sni = _nonEmpty(tls['serverName']);
    if (sni != null) proxy['sni'] = sni;
    if (tls['allowInsecure'] == true) proxy['skip-cert-verify'] = true;
    final alpn = tls['alpn'];
    if (alpn is List && alpn.every((entry) => entry is String)) {
      if (alpn.isNotEmpty) proxy['alpn'] = alpn.cast<String>();
    } else if (alpn != null) {
      losses = true;
    }
    final pin = _nonEmpty(tls['pinnedPeerCertSha256']);
    if (pin != null) proxy['fingerprint'] = pin;
    final verifyName = _nonEmpty(tls['verifyPeerCertByName']);
    if (verifyName != null) proxy['name-cert-verify'] = verifyName;
    if (!xrayEchConfigValid(tls['echConfigList'])) {
      throw _UnsupportedOutbound(
        SkippedNode(
          name: proxy['name']! as String,
          kind: 'ech',
          reason: SkippedNodeReason.protocol,
        ),
        security: true,
      );
    }
    final ech = xrayEchOptions(tls['echConfigList']);
    if (ech != null) proxy['ech-opts'] = ech;
    // Mihomo's Hysteria2 TLS stack has no uTLS fingerprint selection.
    if (_present(tls['fingerprint'])) losses = true;
    for (final key in const [
      'minVersion',
      'maxVersion',
      'cipherSuites',
      'curvePreferences',
      'disableSystemRoot',
      'useSystemCA',
      'enableSessionResumption',
      'rejectUnknownSni',
      'certificates',
      'masterKeyLog',
      'echSockopt',
      'echServerKeys',
    ]) {
      if (_present(tls[key])) losses = true;
    }
  }

  final finalmask = _asMap(stream?['finalmask']);
  if (finalmask != null) {
    final quic = _asMap(finalmask['quicParams']);
    if (quic != null) {
      final up = _nonEmpty(quic['brutalUp']);
      final down = _nonEmpty(quic['brutalDown']);
      if (up != null) proxy['up'] = up;
      if (down != null) proxy['down'] = down;
      final bbrProfile = _nonEmpty(quic['bbrProfile']);
      if (bbrProfile != null) proxy['bbr-profile'] = bbrProfile;
      for (final entry in quic.entries) {
        if (entry.key == 'brutalUp' ||
            entry.key == 'brutalDown' ||
            entry.key == 'bbrProfile') {
          continue;
        }
        if (entry.key == 'congestion' &&
            const {
              'bbr',
              'brutal',
              'force-brutal',
            }.contains(entry.value.toString().toLowerCase())) {
          continue;
        }
        if (entry.key == 'brutalDisableLossCompensation') {
          losses = true;
          continue;
        }
        if (_present(entry.value)) losses = true;
      }
    }
    for (final entry in finalmask.entries) {
      if (entry.key != 'quicParams' && _present(entry.value)) losses = true;
    }
  }

  for (final key in const ['udpIdleTimeout', 'masquerade']) {
    if (_present(hysteria[key])) losses = true;
  }
  if (applyXraySockopt(proxy, stream?['sockopt'])) losses = true;
  if (losses) proxy['x-import-losses'] = true;
  return proxy;
}

const _xrayMasqueDefaultDns = [
  '1.1.1.1',
  '1.0.0.1',
  '2606:4700:4700::1111',
  '2606:4700:4700::1001',
];

Map<String, Object?>? _convertMasque(
  Map<String, Object?> outbound,
  String name,
) {
  final settings = _asMap(outbound['settings']);
  if (settings == null) return null;
  final server = _nonEmpty(settings['address']);
  final port = _toInt(settings['port']);
  if (server == null || port == null || port < 1 || port > 65535) return null;

  final stream = _asMap(outbound['streamSettings']) ?? const {};
  final network =
      stream['network']?.toString() ?? stream['method']?.toString() ?? '';
  if (network.isNotEmpty && network != 'masque') {
    throw _UnsupportedOutbound(
      SkippedNode(
        name: name.isEmpty ? server : name,
        kind: 'masque',
        reason: SkippedNodeReason.transport,
      ),
    );
  }
  if ((stream['security']?.toString() ?? '').toLowerCase() != 'tls') {
    throw _UnsupportedOutbound(
      SkippedNode(
        name: name.isEmpty ? server : name,
        kind: 'masque',
        reason: SkippedNodeReason.protocol,
      ),
      security: true,
    );
  }

  final masque = _asMap(stream['masqueSettings']);
  final tls = _asMap(stream['tlsSettings']);
  final warp = _asMap(masque?['warp']);
  final hasWarp = warp != null;
  if (_present(masque?['warp']) && !hasWarp) {
    throw _UnsupportedOutbound(
      SkippedNode(
        name: name.isEmpty ? server : name,
        kind: 'masque',
        reason: SkippedNodeReason.transport,
      ),
    );
  }

  final privateKey = hasWarp
      ? normalizeMasquePrivateKey(warp['privateKey'] ?? warp['private_key'])
      : null;
  final publicKey = hasWarp
      ? normalizeMasquePublicKey(warp['publicKey'] ?? warp['public_key'])
      : null;
  final addresses = hasWarp ? masqueWarpAddresses(warp['address']) : null;
  if (hasWarp &&
      (privateKey == null || publicKey == null || addresses == null)) {
    throw _UnsupportedOutbound(
      SkippedNode(
        name: name.isEmpty ? server : name,
        kind: 'masque',
        reason: SkippedNodeReason.transport,
      ),
      security: true,
    );
  }

  final headers = <String, String>{};
  final rawHeaders = masque?['headers'];
  if (rawHeaders != null) {
    if (rawHeaders is! Map) {
      throw _UnsupportedOutbound(
        SkippedNode(
          name: name.isEmpty ? server : name,
          kind: 'masque-auth',
          reason: SkippedNodeReason.transport,
        ),
      );
    }
    for (final entry in rawHeaders.entries) {
      final key = entry.key.toString();
      final value = entry.value;
      if (value is! String ||
          !_validMasqueHeaderName(key) ||
          !_validMasqueHeaderValue(value) ||
          _reservedMasqueHeader(key)) {
        throw _UnsupportedOutbound(
          SkippedNode(
            name: name.isEmpty ? server : name,
            kind: 'masque-auth',
            reason: SkippedNodeReason.transport,
          ),
        );
      }
      headers[key] = value;
    }
  }
  final user = _nonEmpty(masque?['user']);
  final pass = _nonEmpty(masque?['pass']);
  if (user != null || pass != null) {
    if (hasWarp ||
        headers.keys.any((key) => key.toLowerCase() == 'authorization')) {
      throw _UnsupportedOutbound(
        SkippedNode(
          name: name.isEmpty ? server : name,
          kind: 'masque-auth',
          reason: SkippedNodeReason.transport,
        ),
      );
    }
    headers['Authorization'] =
        'Basic ${base64.encode(utf8.encode('${user ?? ''}:${pass ?? ''}'))}';
  }

  if (!xrayEchConfigValid(tls?['echConfigList']) ||
      _present(tls?['echConfigList']) ||
      _present(tls?['certificates']) ||
      _present(tls?['pinnedPeerCertSha256']) ||
      _present(tls?['verifyPeerCertByName']) ||
      tls?['disableSystemRoot'] == true ||
      tls?['useSystemCA'] == false ||
      _present(tls?['minVersion']) ||
      _present(tls?['maxVersion']) ||
      _present(tls?['cipherSuites']) ||
      _present(tls?['curvePreferences'])) {
    // These change certificate verification, trust roots, or the TLS policy,
    // and mihomo's MASQUE transport cannot enforce them.
    throw _UnsupportedOutbound(
      SkippedNode(
        name: name.isEmpty ? server : name,
        kind: 'masque-tls',
        reason: SkippedNodeReason.transport,
      ),
      security: true,
    );
  }

  final explicitHost = _nonEmpty(masque?['host']);
  final host =
      explicitHost ??
      (hasWarp
          ? 'cloudflareaccess.com'
          : _nonEmpty(tls?['serverName']) ?? server);
  final rawPath = _xrayMasquePath(
    _nonEmpty(masque?['path']) ??
        (hasWarp ? '/' : '/.well-known/masque/ip/%2A/%2A/'),
  );
  if (rawPath == null) {
    throw _UnsupportedOutbound(
      SkippedNode(
        name: name.isEmpty ? server : name,
        kind: 'masque-path',
        reason: SkippedNodeReason.transport,
      ),
    );
  }
  final authority = explicitHost != null
      ? _masqueVerbatimAuthority(explicitHost)
      : _masqueAuthority(host, port);
  if (authority == null) {
    throw _UnsupportedOutbound(
      SkippedNode(
        name: name.isEmpty ? server : name,
        kind: 'masque-host',
        reason: SkippedNodeReason.transport,
      ),
    );
  }
  final uri = 'https://$authority$rawPath';

  var losses = false;
  final proxy = <String, Object?>{
    'name': name.isEmpty ? server : name,
    'type': 'masque',
    'server': server,
    'port': port,
    'uri': uri,
    'udp': true,
    'remote-dns-resolve': true,
    'dns': _masqueRemoteDns(settings['remoteDNS']),
  };
  if (hasWarp) {
    proxy['private-key'] = privateKey;
    proxy['public-key'] = publicKey;
    proxy['ip'] = addresses!.ip;
    proxy['ipv6'] = addresses.ipv6;
  }
  if (headers.isNotEmpty) proxy['headers'] = headers;

  final sni = _nonEmpty(tls?['serverName']);
  if (sni != null) {
    proxy['sni'] = sni;
  } else if (hasWarp && host != 'cloudflareaccess.com') {
    proxy['sni'] = _masqueSniHost(host);
  }
  if (tls?['allowInsecure'] == true) proxy['skip-cert-verify'] = true;
  final alpn = tls?['alpn'];
  if (alpn is List && alpn.every((entry) => entry is String)) {
    final values = alpn
        .cast<String>()
        .map((value) => value.toLowerCase())
        .toSet();
    if (!values.contains('h3')) {
      if (values.contains('h2')) {
        proxy['network'] = 'h2';
      } else if (values.isNotEmpty) {
        throw _UnsupportedOutbound(
          SkippedNode(
            name: name.isEmpty ? server : name,
            kind: 'masque-tls',
            reason: SkippedNodeReason.transport,
          ),
        );
      }
    }
  } else if (alpn != null) {
    losses = true;
  }
  for (final key in const [
    'fingerprint',
    'enableSessionResumption',
    'rejectUnknownSni',
    'masterKeyLog',
    'echSockopt',
    'echServerKeys',
  ]) {
    if (_present(tls?[key])) losses = true;
  }

  final finalmask = _asMap(stream['finalmask']);
  if (finalmask != null) {
    if (_present(finalmask['tcp']) || _present(finalmask['udp'])) losses = true;
    final quic = _asMap(finalmask['quicParams']);
    if (quic != null) {
      final congestion = (quic['congestion']?.toString() ?? '').toLowerCase();
      if (congestion == 'bbr') {
        proxy['congestion-controller'] = 'bbr';
      } else if (congestion == 'reno') {
        proxy['congestion-controller'] = 'new_reno';
      } else if (congestion.isNotEmpty) {
        losses = true;
      }
      final bbrProfile = _nonEmpty(quic['bbrProfile']);
      if (bbrProfile != null) proxy['bbr-profile'] = bbrProfile;
      if (quic['disablePathMTUDiscovery'] == true) {
        proxy['disable-mtu-discovery'] = true;
      }
      for (final entry in quic.entries) {
        if (entry.key == 'congestion' ||
            entry.key == 'bbrProfile' ||
            entry.key == 'disablePathMTUDiscovery') {
          continue;
        }
        if (_present(entry.value)) losses = true;
      }
    }
    for (final entry in finalmask.entries) {
      if (entry.key != 'tcp' &&
          entry.key != 'udp' &&
          entry.key != 'quicParams' &&
          _present(entry.value)) {
        losses = true;
      }
    }
  }
  if (_present(masque?['xmux'])) losses = true;
  if (applyXraySockopt(proxy, stream['sockopt'])) losses = true;
  if (losses) proxy['x-import-losses'] = true;
  return proxy;
}

String? _xrayMasquePath(String path) {
  final normalized = path
      .replaceAll('{target}', '%2A')
      .replaceAll('{ipproto}', '%2A')
      .replaceAll('{?target,ipproto}', '?target=%2A&ipproto=%2A')
      .replaceAll('{?ipproto,target}', '?ipproto=%2A&target=%2A')
      .replaceAll('{&target,ipproto}', '&target=%2A&ipproto=%2A')
      .replaceAll('{&ipproto,target}', '&ipproto=%2A&target=%2A')
      .replaceAll('*', '%2A');
  if (normalized.contains('{') ||
      !normalized.startsWith('/') ||
      !RegExp(r'^[\x21-\x7E]+$').hasMatch(normalized)) {
    return null;
  }
  final parsed = Uri.tryParse(normalized);
  if (parsed == null || parsed.hasFragment || parsed.path.isEmpty) {
    return null;
  }
  return normalized;
}

String? _masqueAuthority(String host, int port) {
  final value = host.trim();
  if (value.isEmpty ||
      !RegExp(r'^[\x21-\x7E]+$').hasMatch(value) ||
      value.contains('://') ||
      value.contains('/') ||
      value.contains('?') ||
      value.contains('#') ||
      value.contains('@') ||
      value.contains('\\') ||
      value.contains('%')) {
    return null;
  }
  final String candidate;
  final colon = value.lastIndexOf(':');
  if (value.startsWith('[')) {
    candidate = 'https://$value';
  } else if (colon > 0 && value.indexOf(':') == colon) {
    if (int.tryParse(value.substring(colon + 1)) == null) return null;
    candidate = 'https://$value';
  } else if (value.contains(':')) {
    candidate = 'https://[$value]';
  } else {
    candidate = 'https://$value';
  }
  final parsed = Uri.tryParse(candidate);
  if (parsed == null ||
      parsed.host.isEmpty ||
      parsed.userInfo.isNotEmpty ||
      parsed.hasFragment ||
      parsed.path.isNotEmpty) {
    return null;
  }
  if (value.startsWith('[')) {
    return port == 443 ? value : '$value:$port';
  }
  if (colon > 0 && value.indexOf(':') == colon) {
    return value;
  }
  if (value.contains(':')) {
    return port == 443 ? '[$value]' : '[$value]:$port';
  }
  return port == 443 ? value : '$value:$port';
}

/// An explicit MASQUE host is the request authority verbatim; no dial port is appended.
String? _masqueVerbatimAuthority(String host) {
  final value = host.trim();
  if (value.isEmpty ||
      !RegExp(r'^[\x21-\x7E]+$').hasMatch(value) ||
      value.contains('://') ||
      value.contains('/') ||
      value.contains('?') ||
      value.contains('#') ||
      value.contains('@') ||
      value.contains('\\') ||
      value.contains('%')) {
    return null;
  }
  final parsed = Uri.tryParse('https://$value');
  if (parsed == null ||
      parsed.host.isEmpty ||
      parsed.userInfo.isNotEmpty ||
      parsed.hasFragment ||
      parsed.path.isNotEmpty ||
      parsed.hasQuery) {
    return null;
  }
  return value;
}

String _masqueSniHost(String host) {
  if (host.startsWith('[')) {
    final end = host.indexOf(']');
    if (end > 1) return host.substring(1, end);
  }
  final colon = host.lastIndexOf(':');
  return colon > 0 && host.indexOf(':') == colon
      ? host.substring(0, colon)
      : host;
}

bool _validMasqueHeaderName(String value) =>
    RegExp(r"^[!#$%&'*+\-.^_`|~0-9A-Za-z]+$").hasMatch(value);

bool _reservedMasqueHeader(String value) {
  final lower = value.toLowerCase();
  return const {
        'host',
        'capsule-protocol',
        'connection',
        'proxy-connection',
        'keep-alive',
        'transfer-encoding',
        'upgrade',
        'te',
        'trailer',
        'content-length',
      }.contains(lower) ||
      lower.startsWith(':');
}

bool _validMasqueHeaderValue(String value) =>
    !value.contains('\r') && !value.contains('\n');

List<String> _masqueRemoteDns(Object? value) {
  if (value is List && value.isNotEmpty) {
    return [
      for (final entry in value)
        if (entry.toString().trim().isNotEmpty) entry.toString().trim(),
    ];
  }
  return _xrayMasqueDefaultDns;
}

const _xrayWireguardDefaultDns = [
  '1.1.1.1',
  '1.0.0.1',
  '2606:4700:4700::1111',
  '2606:4700:4700::1001',
];

Map<String, Object?>? _convertWireguardOutbound(
  Map<String, Object?> outbound,
  String name,
) {
  final settings = outbound['settings'];
  if (settings is! Map<String, Object?>) return null;

  final addressList = settings['address'];
  final addressText = addressList is List
      ? [for (final entry in addressList) entry.toString()].join(',')
      : addressList?.toString();
  final privateKey = _wireguardKey(settings['secretKey']);
  if (privateKey == null) return null;
  final address = addressText == null || addressText.isEmpty
      ? <String, Object?>{'ip': '10.0.0.1', 'ipv6': 'fd59:7153:2388:b5fd::1'}
      : splitWireguardAddresses(addressText);
  if (address['ip']!.toString().isEmpty &&
      address['ipv6']!.toString().isEmpty) {
    return null;
  }

  final rawPeers = settings['peers'];
  final peers = rawPeers is List
      ? [
          for (final peer in rawPeers)
            if (peer is Map<String, Object?>) peer,
        ]
      : <Map<String, Object?>>[if (settings['endpoint'] != null) settings];
  if (peers.isEmpty) return null;

  var losses = false;
  int? keepAlive;
  final peerList = <Map<String, Object?>>[];
  for (final peer in peers) {
    final endpoint =
        (peer['endpoint'] ?? settings['endpoint'])?.toString() ?? '';
    final split = splitHostPort(endpoint);
    if (split == null) return null;
    final (server, port) = split;
    final publicKey = _wireguardKey(peer['publicKey'] ?? settings['publicKey']);
    if (publicKey == null) return null;
    final presharedKey = _wireguardKey(
      peer['preSharedKey'] ??
          peer['presharedKey'] ??
          settings['preSharedKey'] ??
          settings['presharedKey'],
    );
    final rawAllowed = peer['allowedIPs'] ?? settings['allowedIPs'];
    final allowed = rawAllowed is List
        ? [
            for (final entry in rawAllowed)
              if (entry.toString().trim().isNotEmpty) entry.toString().trim(),
          ]
        : const <String>[];
    final reserved = _wireguardReserved(
      settings['reserved'] ?? peer['reserved'],
    );
    final peerKeepAlive = _toInt(peer['keepAlive']);
    if (peerKeepAlive != null && peerKeepAlive > 0) {
      if (keepAlive == null) {
        keepAlive = peerKeepAlive;
      } else if (keepAlive != peerKeepAlive) {
        losses = true;
      }
    }
    peerList.add({
      'server': server,
      'port': port,
      'public-key': publicKey,
      'pre-shared-key': ?presharedKey,
      'allowed-ips': allowed.isEmpty ? const ['0.0.0.0/0', '::/0'] : allowed,
      'reserved': ?reserved,
    });
  }

  final first = peerList.first;
  final remoteDns = settings['remoteDNS'];
  final dns = switch (remoteDns) {
    final List<Object?> entries => [
      for (final entry in entries)
        if (entry.toString().trim().isNotEmpty) entry.toString().trim(),
    ],
    final String entries => [
      for (final entry in entries.split(','))
        if (entry.trim().isNotEmpty) entry.trim(),
    ],
    _ => const <String>[],
  };
  final mtu = _toInt(settings['mtu']);
  return <String, Object?>{
    'name': name.isEmpty ? first['server']! as String : name,
    'type': 'wireguard',
    'server': first['server'],
    'port': first['port'],
    'private-key': privateKey,
    'ip': address['ip'],
    'ipv6': address['ipv6'],
    'mtu': mtu != null && mtu > 0 ? mtu : 1420,
    'peers': peerList,
    'udp': true,
    'persistent-keepalive': ?keepAlive,
    'remote-dns-resolve': true,
    'dns': dns.isEmpty ? _xrayWireguardDefaultDns : dns,
    if (losses) 'x-import-losses': true,
  };
}

String? _wireguardKey(Object? value) {
  final text = value?.toString().trim() ?? '';
  if (text.isEmpty) return null;
  final normalized = normalizeWireGuardKey(text);
  final bytes = _tryBase64Bytes(normalized);
  if (bytes == null || bytes.length != 32) return null;
  return base64.encode(bytes);
}

List<int>? _wireguardReserved(Object? value) {
  if (!_present(value)) return null;
  if (value is List) {
    final bytes = [
      for (final entry in value)
        if (_toInt(entry) case final byte? when byte >= 0 && byte <= 255)
          byte
        else
          -1,
    ];
    return bytes.length == 3 && !bytes.contains(-1) ? bytes : null;
  }
  final bytes = _tryBase64Bytes(value.toString());
  return bytes != null && bytes.length == 3 ? bytes : null;
}

List<int>? _tryBase64Bytes(String value) {
  final compact = value.replaceAll(RegExp(r'\s'), '');
  if (compact.isEmpty) return null;
  final padded = compact.padRight((compact.length + 3) ~/ 4 * 4, '=');
  final normalized = padded.replaceAll('-', '+').replaceAll('_', '/');
  try {
    return base64.decode(normalized);
  } on FormatException {
    return null;
  }
}

void _applyStreamSettings(
  Map<String, Object?> proxy,
  Object? streamSettings, {
  required String type,
  required String fallbackSni,
}) {
  if (streamSettings is! Map<String, Object?>) return;

  final security = (streamSettings['security']?.toString() ?? 'none')
      .toLowerCase();
  final reality = _asMap(streamSettings['realitySettings']);
  if (security == 'reality' && !xrayRealityValid(reality)) {
    throw _UnsupportedOutbound(
      SkippedNode(
        name: proxy['name']?.toString() ?? '',
        kind: 'reality',
        reason: SkippedNodeReason.protocol,
      ),
      security: true,
    );
  }
  final ech = _asMap(streamSettings['tlsSettings'])?['echConfigList'];
  if (!xrayEchConfigValid(ech)) {
    throw _UnsupportedOutbound(
      SkippedNode(
        name: proxy['name']?.toString() ?? '',
        kind: 'ech',
        reason: SkippedNodeReason.protocol,
      ),
      security: true,
    );
  }

  final network =
      streamSettings['network']?.toString() ??
      streamSettings['method']?.toString() ??
      'tcp';
  if (applyXraySecurity(proxy, streamSettings, type: type)) {
    proxy['x-import-losses'] = true;
    proxy['x-security-loss'] = true;
  }
  if (applyXraySockopt(proxy, streamSettings['sockopt'])) {
    proxy['x-import-losses'] = true;
  }
  final finalmask = _asMap(streamSettings['finalmask']);
  if (finalmask != null) {
    if (type == 'vless' || type == 'trojan') {
      final supported = <String, Object?>{...finalmask};
      if (_present(supported.remove('quicParams'))) {
        proxy['x-import-losses'] = true;
      }
      final alpn = proxy['alpn'];
      final alpnH3 =
          alpn is List &&
          alpn.length == 1 &&
          alpn.single.toString().toLowerCase() == 'h3';
      final keepUdp =
          type == 'vless' &&
          (network == 'xhttp' || network == 'splithttp') &&
          alpnH3;
      if (supported['udp'] != null && !keepUdp) {
        supported.remove('udp');
        proxy['x-import-losses'] = true;
      }
      if (supported.isNotEmpty) proxy['finalmask'] = supported;
    } else {
      proxy['x-import-losses'] = true;
    }
  }
  if (proxy['tls'] == true &&
      proxy[xrayServerNameKey(type)] == null &&
      fallbackSni.isNotEmpty) {
    proxy[xrayServerNameKey(type)] = fallbackSni;
  }

  if (!_applyXrayTransport(proxy, network, streamSettings)) {
    proxy['x-unsupported-transport'] = network;
  }
}

bool _applyXrayTransport(
  Map<String, Object?> proxy,
  String network,
  Map<String, Object?> streamSettings,
) {
  switch (network) {
    case 'tcp' || 'raw':
      final tcp = _asMap(
        streamSettings['rawSettings'] ?? streamSettings['tcpSettings'],
      );
      final header = _asMap(tcp?['header']);
      final headerType = header?['type']?.toString() ?? 'none';
      if (headerType == 'http') {
        final request = _asMap(header?['request']);
        proxy['network'] = 'http';
        final rawPath = request?['path'];
        final paths = switch (rawPath) {
          final List<Object?> values => [
            for (final entry in values)
              if (entry.toString().isNotEmpty) entry.toString(),
          ],
          final String value when value.isNotEmpty => [value],
          _ => const <String>[],
        };
        final rawHeaders = request?['headers'];
        proxy['http-opts'] = {
          if ((request?['method'] ?? '').toString().isNotEmpty)
            'method': request!['method'].toString(),
          if (paths.isNotEmpty) 'path': paths,
          if (rawHeaders is Map && rawHeaders.isNotEmpty)
            'headers': <String, Object?>{
              for (final entry in rawHeaders.entries)
                entry.key.toString(): switch (entry.value) {
                  final List values => [
                    for (final value in values) value.toString(),
                  ],
                  final value? => [value.toString()],
                  null => const <String>[],
                },
            },
        };
      } else if (headerType != 'none') {
        return false;
      }
      if (_present(tcp?['acceptProxyProtocol'])) {
        proxy['x-import-losses'] = true;
      }
      return true;
    case 'ws':
      final ws = _asMap(streamSettings['wsSettings']);
      final headers = _stringHeaders(ws?['headers']);
      final tls = _asMap(streamSettings['tlsSettings']);
      final wsHost = (ws?['host'] ?? tls?['serverName'] ?? '').toString();
      if (wsHost.isNotEmpty &&
          !headers.keys.any((key) => key.toLowerCase() == 'host')) {
        headers['Host'] = wsHost;
      }
      proxy['network'] = 'ws';
      proxy['ws-opts'] = {
        if ((ws?['path'] ?? '').toString().isNotEmpty)
          'path': ws!['path'].toString(),
        if (headers.isNotEmpty) 'headers': headers,
        if (ws?['maxEarlyData'] is num)
          'max-early-data': (ws!['maxEarlyData'] as num).toInt(),
        if ((ws?['earlyDataHeaderName'] ?? '').toString().isNotEmpty)
          'early-data-header-name': ws!['earlyDataHeaderName'].toString(),
      };
      for (final key in const ['useBrowserForwarding', 'ed']) {
        if (_present(ws?[key])) proxy['x-import-losses'] = true;
      }
      return true;
    case 'grpc':
      final grpc = _asMap(streamSettings['grpcSettings']);
      final serviceName = grpc?['serviceName']?.toString() ?? '';
      proxy['network'] = 'grpc';
      if (serviceName.isNotEmpty) {
        proxy['grpc-opts'] = {'grpc-service-name': serviceName};
      }
      for (final key in const [
        'multiMode',
        'idle_timeout',
        'health_check_timeout',
        'permit_without_stream',
        'initial_windows_size',
        'authority',
        'user_agent',
      ]) {
        if (_present(grpc?[key])) proxy['x-import-losses'] = true;
      }
      return true;
    case 'h2' || 'http':
      final h2 = _asMap(
        streamSettings['httpSettings'] ?? streamSettings['h2Settings'],
      );
      final host = h2?['host'];
      proxy['network'] = 'h2';
      proxy['h2-opts'] = {
        if ((h2?['path'] ?? '').toString().isNotEmpty)
          'path': h2!['path'].toString(),
        if (host is List && host.isNotEmpty)
          'host': [for (final entry in host) entry.toString()],
        if (host is String && host.isNotEmpty) 'host': [host],
      };
      for (final key in const ['method', 'headers']) {
        if (_present(h2?[key])) proxy['x-import-losses'] = true;
      }
      return true;
    case 'httpupgrade':
      final upgrade = _asMap(streamSettings['httpupgradeSettings']);
      final headers = _stringHeaders(upgrade?['headers']);
      final tls = _asMap(streamSettings['tlsSettings']);
      final upgradeHost = (upgrade?['host'] ?? tls?['serverName'] ?? '')
          .toString();
      if (upgradeHost.isNotEmpty &&
          !headers.keys.any((key) => key.toLowerCase() == 'host')) {
        headers['Host'] = upgradeHost;
      }
      proxy['network'] = 'ws';
      proxy['ws-opts'] = {
        'v2ray-http-upgrade': true,
        if ((upgrade?['path'] ?? '').toString().isNotEmpty)
          'path': upgrade!['path'].toString(),
        if (headers.isNotEmpty) 'headers': headers,
      };
      return true;
    case 'kcp':
      if (proxy['type'] != 'vmess') return false;
      final kcp = _asMap(streamSettings['kcpSettings']);
      final header = _asMap(kcp?['header']);
      proxy['network'] = 'kcp';
      proxy['mkcp-opts'] = {
        if (_toInt(kcp?['mtu']) case final mtu? when mtu > 0) 'mtu': mtu,
        if (_toInt(kcp?['tti']) case final tti? when tti > 0) 'tti': tti,
        if (_toInt(kcp?['uplinkCapacity']) case final up? when up > 0)
          'uplink-capacity': up,
        if (_toInt(kcp?['downlinkCapacity']) case final down? when down > 0)
          'downlink-capacity': down,
        if (kcp?['congestion'] is bool) 'congestion': kcp!['congestion'],
        if (_toInt(kcp?['readBufferSize']) case final read? when read > 0)
          'read-buffer': read,
        if (_toInt(kcp?['writeBufferSize']) case final write? when write > 0)
          'write-buffer': write,
        if ((kcp?['seed'] ?? '').toString().isNotEmpty) 'seed': kcp!['seed'],
        if ((header?['type'] ?? '').toString().isNotEmpty)
          'header': header!['type'],
      };
      return true;
    case 'xhttp' || 'splithttp':
      if (proxy['type'] != 'vless') return false;
      final xhttp = _asMap(
        streamSettings['xhttpSettings'] ?? streamSettings['splithttpSettings'],
      );
      var extra = xhttp?['extra'];
      final topDownload = xhttp?['downloadSettings'];
      if (topDownload != null) {
        final merged = <String, Object?>{};
        if (extra is Map) {
          for (final entry in extra.entries) {
            merged[entry.key.toString()] = entry.value;
          }
        }
        merged['downloadSettings'] = topDownload;
        extra = merged;
      }
      final converted = convertXhttpOptions(
        path: xhttp?['path']?.toString() ?? '',
        host: xhttp?['host']?.toString() ?? '',
        mode: xhttp?['mode']?.toString() ?? '',
        extra: extra,
      );
      final options = converted.options;
      final headers = _stringHeaders(xhttp?['headers']);
      if (headers.isNotEmpty) {
        final merged = <String, String>{};
        final fromExtra = options['headers'];
        if (fromExtra is Map) {
          for (final entry in fromExtra.entries) {
            merged[entry.key.toString()] = entry.value.toString();
          }
        }
        merged.addAll(headers);
        options['headers'] = merged;
      }
      final sessionTable = xhttp?['sessionIDTable'];
      final sessionLength = xhttp?['sessionIDLength'];
      if (_present(sessionTable) || _present(sessionLength)) {
        if (xhttpSessionIdsSafe(sessionTable, sessionLength)) {
          if (_present(sessionTable)) options['session-table'] = sessionTable;
          if (_present(sessionLength)) {
            options['session-length'] = sessionLength;
          }
        } else {
          proxy['x-import-losses'] = true;
        }
      }
      proxy['network'] = 'xhttp';
      proxy['xhttp-opts'] = options;
      if (converted.hasLosses) proxy['x-import-losses'] = true;
      return true;
    default:
      return false;
  }
}

Map<String, String> _stringHeaders(Object? value) {
  final headers = _asMap(value);
  if (headers == null) return {};
  return {
    for (final entry in headers.entries)
      if (entry.value != null && entry.value.toString().isNotEmpty)
        entry.key: entry.value.toString(),
  };
}

bool _present(Object? value) => switch (value) {
  null || '' || false => false,
  List() => value.isNotEmpty,
  Map() => value.isNotEmpty,
  _ => true,
};

Map<String, Object?>? _asMap(Object? value) =>
    value is Map<String, Object?> ? value : null;

Map<String, Object?>? _firstOf(Object? value) {
  if (value is List && value.isNotEmpty) {
    final first = value.first;
    if (first is Map<String, Object?>) return first;
  }
  return null;
}

double? _toDouble(Object? value) {
  if (value is num) return value.toDouble();
  if (value is String) return double.tryParse(value);
  return null;
}

int? _toInt(Object? value) {
  if (value is int) return value;
  if (value is String) return int.tryParse(value);
  if (value is num) return value.toInt();
  return null;
}
