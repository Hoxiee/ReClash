import 'package:collection/collection.dart';
import 'package:rainclash/common/common.dart';
import 'package:rainclash/enum/enum.dart';
import 'package:rainclash/l10n/l10n.dart';
import 'package:rainclash/models/models.dart';
import 'package:rainclash/providers/providers.dart';
import 'package:rainclash/widgets/widgets.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'tracker_clock.dart';
import 'tracker_detail_parts.dart';
import 'tracker_texts.dart';

/// The queries [ids] name, newest first; equality keeps unrelated DNS arrivals from rebuilding.
@immutable
class _LinkedQueries {
  final List<DnsQuery> queries;

  const _LinkedQueries(this.queries);

  factory _LinkedQueries.of(FixedList<DnsQuery> log, List<int> ids) {
    final queries = <DnsQuery>[];
    for (var index = log.length - 1; index >= 0; index--) {
      final query = log[index];
      if (query.id != null && ids.contains(query.id)) {
        queries.add(query);
        if (queries.length == ids.length) {
          break;
        }
      }
    }
    return _LinkedQueries(queries);
  }

  @override
  bool operator ==(Object other) =>
      other is _LinkedQueries && listEquals(other.queries, queries);

  @override
  int get hashCode => Object.hashAll(queries);
}

class TimelineEvent {
  final String kind;
  final String title;
  final List<(String, RecordTone)> notes;
  final DateTime? at;
  final RailMark mark;

  final bool now;

  /// Builds the title from the connection's lifetime, which ticks.
  final String Function(String lifetime)? titleOf;
  final VoidCallback? onPressed;

  const TimelineEvent({
    required this.kind,
    this.title = '',
    this.notes = const [],
    this.at,
    this.mark = RailMark.step,
    this.now = false,
    this.titleOf,
    this.onPressed,
  });
}

String? _dnsModeLabel(AppLocalizations appLocalizations, DnsMode? mode) =>
    switch (mode) {
      DnsMode.fakeIp => appLocalizations.fakeIpMapping,
      DnsMode.redirHost => 'redir-host',
      DnsMode.hosts => appLocalizations.dnsFromHosts,
      DnsMode.normal || null => null,
    };

List<TimelineEvent> trackerTimelineEvents(
  AppLocalizations appLocalizations,
  TrackerInfo trackerInfo, {
  required List<DnsQuery> dnsQueries,
  required Group? pickedBy,
  required int? delay,
  required int? ruleIndex,
}) {
  final metadata = trackerInfo.metadata;
  final timing = trackerInfo.timing;
  final failure = trackerInfo.failure;
  final end = trackerInfo.end;
  final chains = trackerInfo.chains;
  DateTime? at(int? offset) => timing == null || offset == null
      ? null
      : timing.accepted.add(Duration(microseconds: offset));
  List<(String, RecordTone)> notes(List<String?> parts) => [
    for (final part in parts)
      if (part != null && part.isNotEmpty) (part, RecordTone.neutral),
  ];
  final dnsMode = _dnsModeLabel(appLocalizations, metadata.dnsMode);
  String? milliseconds(int from, int to) =>
      '${((to - from) / Duration.microsecondsPerMillisecond).round()} ms';
  final dnsTime = switch (timing) {
    ConnectionTiming(:final dnsStart?, :final dnsEnd?) => milliseconds(
      dnsStart,
      dnsEnd,
    ),
    _ => null,
  };
  final dialTime = switch (timing) {
    ConnectionTiming(:final dialStart?, :final dialEnd?) =>
      '${appLocalizations.handshake} ${milliseconds(dialStart, dialEnd)}',
    _ => null,
  };
  final address = metadata.destinationIP.isNotEmpty
      ? metadata.destinationIP
      : metadata.host;
  final target = trackerEndpointText(address, metadata.destinationPort);
  final traffic = [
    '${appLocalizations.download} ${trackerInfo.download.traffic.show}',
    '${appLocalizations.upload} ${trackerInfo.upload.traffic.show}',
  ];
  final failed =
      failure != null ||
      end?.reason == ConnectionEndReason.error ||
      end?.reason == ConnectionEndReason.failed;
  return [
    for (final query in dnsQueries)
      TimelineEvent(
        kind: 'DNS',
        title: '${query.type} → ${query.summary}',
        notes: notes([
          dnsMode,
          if (query.cached) appLocalizations.cache,
          '${query.delay} ms',
        ]),
        at: at(timing?.dnsStart),
        mark: query.isFailed ? RailMark.error : RailMark.step,
      ),
    if (dnsQueries.isEmpty &&
        metadata.host.isNotEmpty &&
        (dnsMode != null || dnsTime != null))
      TimelineEvent(
        kind: 'DNS',
        title: metadata.host,
        notes: notes([dnsMode, dnsTime]),
        at: at(timing?.dnsStart),
      ),
    TimelineEvent(
      kind: appLocalizations.rule,
      title: trackerRuleLine(appLocalizations, trackerInfo),
      notes: notes([
        if (ruleIndex != null)
          appLocalizations.connectionRuleIndex('${ruleIndex + 1}'),
        if (chains.lastOrNull case final target?) '→ $target',
      ]),
      at: at(timing?.routed),
    ),
    if (chains.length > 1)
      TimelineEvent(
        kind: appLocalizations.proxyNode,
        title: chains.first,
        notes: notes([
          pickedBy?.type.name,
          if (delay != null) '${appLocalizations.delay} $delay ms',
        ]),
        at: at(timing?.dialStart),
      ),
    TimelineEvent(
      kind: appLocalizations.connection,
      title: '${metadata.network.toUpperCase()} $target',
      notes: failure != null
          ? [
              (failure.kind.label, RecordTone.error),
              ...notes([failure.message]),
            ]
          : notes([dialTime]),
      at: at(timing?.dialEnd ?? timing?.connected),
      mark: failure != null ? RailMark.error : RailMark.step,
    ),
    if (trackerInfo.isActive)
      TimelineEvent(
        kind: appLocalizations.status,
        titleOf: (lifetime) =>
            '${appLocalizations.connectionsActive} $lifetime',
        notes: notes(traffic),
        mark: RailMark.end,
        now: true,
      )
    else
      TimelineEvent(
        kind: appLocalizations.status,
        titleOf: (lifetime) => '${appLocalizations.connectionClosed} $lifetime',
        notes: notes([end?.reason.label, ...traffic]),
        at: timing == null ? null : trackerInfo.endedAt,
        mark: failed ? RailMark.error : RailMark.end,
      ),
  ];
}

/// What happened to a connection, step by step from its address to now; the
/// steps the Core timed carry their time.
class TrackerTimeline extends ConsumerWidget {
  final TrackerInfo trackerInfo;

  const TrackerTimeline({super.key, required this.trackerInfo});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ids = trackerInfo.dnsQueries;
    final dnsQueries = ids.isEmpty
        ? const <DnsQuery>[]
        : ref
              .watch(
                dnsQueriesProvider.select((log) => _LinkedQueries.of(log, ids)),
              )
              .queries;
    final chains = trackerInfo.chains;
    final pickedBy = chains.length > 1
        ? ref.watch(groupsProvider).getGroup(chains[1])
        : null;
    final delay = chains.length > 1
        ? ref.watch(
            delayProvider(proxyName: chains.first, testUrl: pickedBy?.testUrl),
          )
        : null;
    final events = trackerTimelineEvents(
      context.appLocalizations,
      trackerInfo,
      dnsQueries: dnsQueries,
      pickedBy: pickedBy,
      delay: delay != null && delay > 0 ? delay : null,
      ruleIndex: trackerInfo.ruleIndex,
    );
    final timed = trackerInfo.timing != null;
    final times = timed ? _timeLabels(context, events) : null;
    return generateSection(
      atTop: true,
      items: [
        for (final (index, event) in events.indexed)
          _EventRow(
            trackerInfo: trackerInfo,
            event: event,
            time: times?[index],
            first: index == 0,
            last: index == events.length - 1,
          ),
      ],
    );
  }
}

/// Each second in full, and only the milliseconds in one already given.
List<String> _timeLabels(BuildContext context, List<TimelineEvent> events) {
  final now = context.appLocalizations.now;
  int? shownSecond;
  final labels = <String>[];
  for (final event in events) {
    final at = event.at?.toLocal();
    if (at == null) {
      labels.add(event.now ? now : '');
      continue;
    }
    final second = at.millisecondsSinceEpoch ~/ Duration.millisecondsPerSecond;
    labels.add(
      second == shownSecond
          ? '.${at.millisecond.toString().padLeft(3, '0')}'
          : '${twoDigits(at.hour)}:${twoDigits(at.minute)}:${twoDigits(at.second)}',
    );
    shownSecond = second;
  }
  return labels;
}

class _EventRow extends StatelessWidget {
  final TrackerInfo trackerInfo;
  final TimelineEvent event;
  final String? time;
  final bool first;
  final bool last;

  const _EventRow({
    required this.trackerInfo,
    required this.event,
    required this.time,
    required this.first,
    required this.last,
  });

  Widget _build(String title) {
    final time = this.time;
    return TrackerRailRow(
      title: title,
      subtitle: event.kind,
      labels: [
        for (final (text, tone) in event.notes)
          RecordLabel(label: text, tone: tone),
      ],
      trailing: time == null || time.isEmpty ? null : Text(time),
      mark: event.mark,
      first: first,
      last: last,
      onPressed: event.onPressed,
    );
  }

  @override
  Widget build(BuildContext context) {
    final titleOf = event.titleOf;
    if (titleOf == null) {
      return _build(event.title);
    }
    return TrackerLifetime(
      trackerInfo: trackerInfo,
      builder: (lifetime) => _build(titleOf(lifetime)),
    );
  }
}
