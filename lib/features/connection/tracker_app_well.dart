import 'package:collection/collection.dart';
import 'package:rainclash/common/common.dart';
import 'package:rainclash/models/models.dart';
import 'package:rainclash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';

class TrackerAppWell extends StatelessWidget {
  final TrackerInfo trackerInfo;
  final double size;
  final bool showsState;

  const TrackerAppWell({
    super.key,
    required this.trackerInfo,
    required this.size,
    this.showsState = true,
  });

  Widget _buildWell(BuildContext context) {
    final process = trackerInfo.metadata.process;
    final initial = (process.isNotEmpty ? process : trackerInfo.title)
        .characters
        .firstOrNull
        ?.toUpperCase();
    final body = size * 0.72;
    return SizedBox.square(
      dimension: size,
      child: Center(
        child: InsetWell(
          size: body,
          label: initial ?? '',
          style:
              (body < 24
                      ? AppTextStyle.caption2
                      : body < 36
                      ? AppTextStyle.subheadline
                      : AppTextStyle.body)
                  .of(context, emphasized: true),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final process = trackerInfo.metadata.process;
    final letter = _buildWell(context);
    final well = process.isEmpty
        ? letter
        : Stack(
            fit: StackFit.passthrough,
            children: [
              letter,
              PackageIcon(packageName: process, size: size),
            ],
          );
    if (!showsState || !trackerInfo.isActive) {
      return well;
    }
    final colorScheme = context.colorScheme;
    final small = size < 24;
    final dot = small ? 6.0 : 10.0;
    final inset = (size - size * 0.72) / 2;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        well,
        PositionedDirectional(
          end: inset - (small ? 1 : 2),
          bottom: inset - (small ? 1 : 2),
          child: Semantics(
            label: context.appLocalizations.connectionsActive,
            child: Container(
              width: dot,
              height: dot,
              decoration: ShapeDecoration(
                color: colorScheme.success,
                shape: CircleBorder(
                  side: BorderSide(
                    color: context.raisedSurfaceLevel.colorOf(colorScheme),
                    width: small ? 1 : 2,
                    strokeAlign: BorderSide.strokeAlignOutside,
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
