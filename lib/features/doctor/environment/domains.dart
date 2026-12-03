import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:rainclash/common/common.dart';
import 'package:rainclash/providers/providers.dart';
import 'package:riverpod/riverpod.dart';

import 'facts.dart';

/// Services users most often reach through a proxy, and so the ones an
/// "unblock" script or an ad blocker most often rewrites in `hosts`.
const serviceDomains = {
  'youtube.com',
  'youtu.be',
  'googlevideo.com',
  'ytimg.com',
  'ggpht.com',
  'discord.com',
  'discord.gg',
  'discordapp.com',
  'discordapp.net',
  'discord.media',
  'telegram.org',
  'telegram.me',
  't.me',
  'instagram.com',
  'cdninstagram.com',
  'facebook.com',
  'fbcdn.net',
  'whatsapp.com',
  'whatsapp.net',
  'x.com',
  'twitter.com',
  'twimg.com',
  'chatgpt.com',
  'openai.com',
  'claude.ai',
  'anthropic.com',
  'gemini.google.com',
  'linkedin.com',
  'spotify.com',
  'notion.so',
};

bool _isLoopbackName(String name) =>
    name == 'localhost' ||
    name.endsWith('.localhost') ||
    name == 'localhost.localdomain' ||
    name == 'ip6-localhost' ||
    name == 'ip6-loopback';

@immutable
final class RelevantDomains {
  const RelevantDomains({
    this.subscription = const {},
    this.test = const {},
    this.services = serviceDomains,
  });

  final Set<String> subscription;
  final Set<String> test;
  final Set<String> services;

  /// The role of [domain] or of the closest parent listed; RainClash's own
  /// domains win over services. System loopback names have none: the OS
  /// defines them, so a `hosts` line for them is not an override.
  DomainRole? roleOf(String domain) {
    var name = domain.trim().toLowerCase();
    if (name.endsWith('.')) name = name.substring(0, name.length - 1);
    if (_isLoopbackName(name)) return null;
    while (name.isNotEmpty) {
      if (subscription.contains(name)) return DomainRole.subscription;
      if (test.contains(name)) return DomainRole.test;
      if (services.contains(name)) return DomainRole.service;
      final dot = name.indexOf('.');
      if (dot < 0) return null;
      name = name.substring(dot + 1);
    }
    return null;
  }

  @override
  bool operator ==(Object other) =>
      other is RelevantDomains &&
      setEquals(other.subscription, subscription) &&
      setEquals(other.test, test) &&
      setEquals(other.services, services);

  @override
  int get hashCode => Object.hash(
    Object.hashAllUnordered(subscription),
    Object.hashAllUnordered(test),
    Object.hashAllUnordered(services),
  );
}

/// The lowercase host of [url] when it is a name; an IP literal cannot be
/// redirected by `hosts`.
String? _nameHost(String url) {
  final host = url.webUri?.host;
  if (host == null || host.isEmpty || InternetAddress.tryParse(host) != null) {
    return null;
  }
  return host.toLowerCase();
}

final relevantDomainsProvider = Provider<RelevantDomains>((ref) {
  final testUrl = ref.watch(
    patchClashConfigProvider.select((config) => config.testUrl),
  );
  final subscription = ref.watch(
    profilesProvider.select(
      (profiles) => {for (final profile in profiles) ?_nameHost(profile.url)},
    ),
  );
  return RelevantDomains(
    subscription: subscription,
    test: {
      for (final url in [testUrl, defaultTestUrl]) ?_nameHost(url),
    },
  );
});
