import 'dart:async';

import 'package:rainclash/common/app_localizations.dart';
import 'package:rainclash/enum/enum.dart';
import 'package:rainclash/plugins/app.dart';
import 'package:rainclash/plugins/tile.dart';
import 'package:rainclash/providers/providers.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

class TileManager extends ConsumerStatefulWidget {
  final Widget child;

  const TileManager({super.key, required this.child});

  @override
  ConsumerState<TileManager> createState() => _TileContainerState();
}

class _TileContainerState extends ConsumerState<TileManager> with TileListener {
  bool _pendingStart = false;

  @override
  Widget build(BuildContext context) {
    ref.listen(initProvider, (_, ready) {
      if (ready && _pendingStart) _start();
    });
    return widget.child;
  }

  bool get isStart => ref.read(isStartProvider);

  @override
  Future<void> onStart() async {
    if (isStart && ref.read(coreStatusProvider) == CoreStatus.connected) {
      return;
    }
    if (!ref.read(initProvider)) {
      _pendingStart = true;
      return;
    }
    _start();
    super.onStart();
  }

  void _start() {
    _pendingStart = false;
    unawaited(ref.read(setupActionProvider.notifier).setRunning(true));
    unawaited(app?.tip(currentAppLocalizations.startVpn));
  }

  @override
  void initState() {
    super.initState();
    tile?.addListener(this);
  }

  @override
  void dispose() {
    tile?.removeListener(this);
    super.dispose();
  }
}
