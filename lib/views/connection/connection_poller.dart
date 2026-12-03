import 'package:rainclash/common/common.dart';
import 'package:rainclash/core/method.dart';
import 'package:rainclash/enum/enum.dart';
import 'package:rainclash/features/connection/tracker_speed_ranker.dart';
import 'package:rainclash/models/models.dart';
import 'package:rainclash/providers/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Reads the open connections into the log, ranked by their speed.
class ConnectionPoller {
  var _ranker = TrackerSpeedRanker();
  Object? _lineage;

  Future<void> read(
    WidgetRef ref, {
    required Future<List<TrackerInfo>> Function()? reader,
    required bool Function() mounted,
  }) async {
    final log = ref.read(requestsProvider);
    final lineage = log.lineage;
    if (!identical(lineage, _lineage)) {
      _ranker = TrackerSpeedRanker();
      _lineage = lineage;
    }
    final requestedAt = DateTime.now();
    try {
      final open = reader != null
          ? await reader()
          : ref.read(coreStatusProvider) == CoreStatus.connected
          ? await ref.read(coreHandlerProvider).getConnections()
          : const <TrackerInfo>[];
      if (!mounted()) {
        return;
      }
      ref
          .read(requestsProvider.notifier)
          .sync(_ranker.rank(open, requestedAt), requestedAt: requestedAt);
    } catch (error) {
      commonPrint.log(
        'updateConnections error: $error',
        logLevel: coreFailureLogLevel(error),
      );
    }
  }
}
