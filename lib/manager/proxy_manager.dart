import 'package:rainclash/common/proxy.dart';
import 'package:rainclash/providers/state.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

class ProxyManager extends ConsumerStatefulWidget {
  final SystemProxyQueue? proxyQueue;
  final Widget child;

  const ProxyManager({super.key, required this.child, this.proxyQueue});

  @override
  ConsumerState createState() => _ProxyManagerState();
}

class _ProxyManagerState extends ConsumerState<ProxyManager> {
  @override
  void initState() {
    super.initState();
    final queue = widget.proxyQueue ?? systemProxyQueue;
    ref.listenManual(proxyStateProvider, (prev, next) {
      if (prev != next) {
        queue?.apply(next);
      }
    }, fireImmediately: true);
  }

  @override
  Widget build(BuildContext context) {
    return widget.child;
  }
}
