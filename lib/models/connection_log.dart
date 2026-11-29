import 'dart:collection';

import 'package:collection/collection.dart';

import 'common.dart';

/// A connection is announced before the Core stores it, so one missing from a
/// snapshot this soon after it opened may still be opening.
const _openingGrace = Duration(seconds: 1);

/// Changes past this many are dropped oldest first, and a reader that missed
/// them reads the whole log again.
const _changesKept = 8192;

enum ConnectionChangeKind { opened, changed, closed, removed }

typedef ConnectionChange = ({ConnectionChangeKind kind, String id});

final class _Entry {
  TrackerInfo info;
  final int seq;

  _Entry(this.info, this.seq);
}

/// The connections of this run in the order they opened: every open one, and
/// the last [closedCapacity] that closed. A connection keeps its place when it
/// closes, and the open ones never make way for the history.
class ConnectionLog {
  final int closedCapacity;
  final Object _lineage;
  final LinkedHashMap<String, _Entry> _byId;
  final Queue<String> _closedOrder;
  final Map<String, TrackerInfo> _trimmed;
  final Queue<(int, ConnectionChange)> _changes;
  int _changesFrom = 0;
  int _changeCount = 0;
  int _revision = 0;
  int _seq = 0;
  bool _late = false;
  var _failed = 0;
  DateTime? _latestStart;
  DateTime? _forgottenBy;
  List<TrackerInfo>? _list;
  ({int dnsQueryId, int changeCount, List<String> ids})? _resolved;

  ConnectionLog(this.closedCapacity)
    : assert(closedCapacity > 0, 'a log without a cap grows without bound'),
      _lineage = Object(),
      _byId = LinkedHashMap(),
      _closedOrder = Queue(),
      _trimmed = <String, TrackerInfo>{},
      _changes = Queue();

  ConnectionLog._(
    this.closedCapacity,
    this._lineage,
    this._byId,
    this._closedOrder,
    this._trimmed,
    this._changes,
    this._changesFrom,
    this._changeCount,
    this._revision,
    this._seq,
    this._late,
    this._failed,
    this._latestStart,
    this._forgottenBy,
  );

  List<TrackerInfo> get list {
    final cached = _list;
    if (cached != null) {
      return cached;
    }
    if (!_late) {
      return _list = List.unmodifiable(_byId.values.map((entry) => entry.info));
    }
    final sorted = _byId.values.toList()
      ..sort((a, b) {
        final byStart = a.info.start.compareTo(b.info.start);
        return byStart != 0 ? byStart : a.seq - b.seq;
      });
    return _list = List.unmodifiable(sorted.map((entry) => entry.info));
  }

  int get length => _byId.length;

  int get revision => _revision;

  /// A poll's identity holds only within one log.
  Object get lineage => _lineage;

  int get activeCount => _byId.length - _closedOrder.length;

  int get failedCount => _failed;

  TrackerInfo? operator [](String id) => _byId[id]?.info;

  /// [id] as held, or as last held if the log has since trimmed it.
  TrackerInfo? lastOf(String id) => this[id] ?? _trimmed[id];

  /// When every connection the log no longer knows had closed by.
  DateTime? get forgottenBy => _forgottenBy;

  /// The connections DNS query [dnsQueryId] resolved for, newest first.
  List<String> resolvedBy(int dnsQueryId) {
    final last = _resolved;
    if (last != null &&
        last.dnsQueryId == dnsQueryId &&
        last.changeCount == _changeCount) {
      return last.ids;
    }
    final found = List<String>.unmodifiable(
      [
        for (final entry in _byId.values)
          if (entry.info.dnsQueries.contains(dnsQueryId)) entry.info.id,
      ].reversed,
    );
    final ids =
        last != null &&
            last.dnsQueryId == dnsQueryId &&
            const ListEquality<String>().equals(last.ids, found)
        ? last.ids
        : found;
    _resolved = (dnsQueryId: dnsQueryId, changeCount: _changeCount, ids: ids);
    return ids;
  }

  /// Orders connections that opened at the same instant.
  int? seqOf(String id) => _byId[id]?.seq;

  /// What changed after [revision] other than traffic, oldest first, or null
  /// when the changes no longer reach that far back.
  List<ConnectionChange>? changesSince(int revision) {
    if (revision < _changesFrom || revision > _revision) {
      return null;
    }
    return [
      for (final (at, change) in _changes)
        if (at > revision && at <= _revision) change,
    ];
  }

  ConnectionLog _next() {
    _list = null;
    _resolved = null;
    return ConnectionLog._(
      closedCapacity,
      _lineage,
      _byId,
      _closedOrder,
      _trimmed,
      _changes,
      _changesFrom,
      _changeCount,
      _revision + 1,
      _seq,
      _late,
      _failed,
      _latestStart,
      _forgottenBy,
    );
  }

  void _record(ConnectionChangeKind kind, String id) {
    _changeCount++;
    final at = _revision + 1;
    _changes.add((at, (kind: kind, id: id)));
    while (_changes.length > _changesKept) {
      _changesFrom = _changes.removeFirst().$1;
    }
  }

  ConnectionLog open(Iterable<TrackerInfo> trackerInfos) {
    var changed = false;
    for (final trackerInfo in trackerInfos) {
      if (_byId[trackerInfo.id] case final entry?) {
        if (trackerInfo.dnsQueries.isNotEmpty &&
            entry.info.dnsQueries.isEmpty) {
          _replace(
            entry,
            _infoOf(entry).copyWith(dnsQueries: trackerInfo.dnsQueries),
          );
          _record(ConnectionChangeKind.changed, entry.info.id);
          changed = true;
        }
        continue;
      }
      _append(trackerInfo);
      changed = true;
    }
    if (!changed) {
      return this;
    }
    _trim();
    return _next();
  }

  ConnectionLog updateTraffic(Map<String, RequestTraffic> traffic) {
    var changed = false;
    traffic.forEach((id, totals) {
      final entry = _byId[id];
      if (entry == null ||
          entry.info.upload == totals.upload &&
              entry.info.download == totals.download) {
        return;
      }
      entry.info = entry.info.copyWith(
        upload: totals.upload,
        download: totals.download,
      );
      changed = true;
    });
    return changed ? _next() : this;
  }

  ConnectionLog close(Iterable<String> ids, DateTime at) {
    var changed = false;
    for (final id in ids) {
      changed = _close(id, at) || changed;
    }
    if (!changed) {
      return this;
    }
    _trim();
    return _next();
  }

  ConnectionLog closeAll(DateTime at) => close([
    for (final entry in _byId.values)
      if (entry.info.isActive) entry.info.id,
  ], at);

  /// [requestedAt] is when [open] was asked for: a connection opened after
  /// it is missing from the snapshot however late the answer comes.
  ConnectionLog sync(List<TrackerInfo> open, DateTime requestedAt) {
    final listed = <String>{};
    var changed = false;
    for (final trackerInfo in open) {
      listed.add(trackerInfo.id);
      final entry = _byId[trackerInfo.id];
      if (entry == null) {
        if (_trimmed.containsKey(trackerInfo.id)) {
          continue;
        }
        _append(trackerInfo);
        changed = true;
      } else if (entry.info.isActive) {
        changed = _takeSnapshot(entry, trackerInfo) || changed;
      }
    }
    final settled = requestedAt.subtract(_openingGrace);
    final gone = [
      for (final entry in _byId.values)
        if (entry.info.isActive &&
            !listed.contains(entry.info.id) &&
            entry.info.start.isBefore(settled))
          entry.info.id,
    ];
    for (final id in gone) {
      changed = _close(id, requestedAt) || changed;
    }
    if (!changed) {
      return this;
    }
    _trim();
    return _next();
  }

  TrackerInfo _infoOf(_Entry entry) => entry.info;

  bool _takeSnapshot(_Entry entry, TrackerInfo snapshot) {
    final known = _infoOf(entry);
    final next = _keepingKnown(snapshot, known);
    if (identical(next, known)) {
      return false;
    }
    _replace(entry, next);
    _record(ConnectionChangeKind.changed, next.id);
    return true;
  }

  /// An unranked snapshot keeps the last speeds, and one without DNS queries
  /// keeps those its opening event named.
  static TrackerInfo _keepingKnown(TrackerInfo next, TrackerInfo known) {
    final ranked = next.uploadSpeed != null || next.downloadSpeed != null;
    final keepsQueries = next.dnsQueries.isEmpty && known.dnsQueries.isNotEmpty;
    if (ranked && !keepsQueries) {
      return next;
    }
    return next.copyWith(
      uploadSpeed: ranked ? next.uploadSpeed : known.uploadSpeed,
      downloadSpeed: ranked ? next.downloadSpeed : known.downloadSpeed,
      dnsQueries: keepsQueries ? known.dnsQueries : next.dnsQueries,
    );
  }

  bool _close(String id, DateTime at) {
    final entry = _byId[id];
    if (entry == null || !entry.info.isActive) {
      return false;
    }
    _replace(
      entry,
      entry.info.copyWith(closedAt: at, uploadSpeed: null, downloadSpeed: null),
    );
    _closedOrder.add(id);
    _record(ConnectionChangeKind.closed, id);
    return true;
  }

  void _replace(_Entry entry, TrackerInfo info) {
    if ((entry.info.failure != null) != (info.failure != null)) {
      _failed += info.failure != null ? 1 : -1;
    }
    entry.info = info;
  }

  void _append(TrackerInfo trackerInfo) {
    final entry = _Entry(trackerInfo, _seq++);
    _byId[trackerInfo.id] = entry;
    if (trackerInfo.failure != null) {
      _failed++;
    }
    if (!trackerInfo.isActive) {
      _closedOrder.add(trackerInfo.id);
      _forgottenBy = trackerInfo.closedAt ?? trackerInfo.start;
    }
    if (_latestStart case final latest?) {
      if (trackerInfo.start.isBefore(latest)) {
        _late = true;
      }
    }
    if (_latestStart == null || trackerInfo.start.isAfter(_latestStart!)) {
      _latestStart = trackerInfo.start;
    }
    _record(ConnectionChangeKind.opened, trackerInfo.id);
  }

  void _trim() {
    if (_closedOrder.length <= closedCapacity) {
      return;
    }
    while (_closedOrder.length > closedCapacity) {
      final id = _closedOrder.removeFirst();
      final entry = _byId.remove(id);
      if (entry == null) {
        continue;
      }
      _trimmed[id] = entry.info;
      _forgottenBy = entry.info.closedAt ?? _forgottenBy;
      if (entry.info.failure != null) {
        _failed--;
      }
      while (_trimmed.length > closedCapacity) {
        _trimmed.remove(_trimmed.keys.first);
      }
      _record(ConnectionChangeKind.removed, id);
    }
  }

  @override
  bool operator ==(Object other) =>
      other is ConnectionLog &&
      identical(other._byId, _byId) &&
      other._revision == _revision;

  @override
  int get hashCode => Object.hash(identityHashCode(_byId), _revision);
}
