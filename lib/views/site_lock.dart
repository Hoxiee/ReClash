import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rainclash/common/common.dart';
import 'package:rainclash/core/desktop/site_lock_policy.dart';
import 'package:rainclash/enum/enum.dart';
import 'package:rainclash/features/form/form.dart';
import 'package:rainclash/l10n/l10n.dart';
import 'package:rainclash/models/models.dart';
import 'package:rainclash/providers/providers.dart';
import 'package:rainclash/ui/icons/icons.dart';
import 'package:rainclash/ui/ui.dart';
import 'package:rainclash/views/chains/issues.dart';
import 'package:rainclash/views/config/network.dart';
import 'package:rainclash/views/site_lock_editor.dart';
import 'package:rainclash/views/site_lock_host.dart';
import 'package:rainclash/views/site_lock_presets.dart';
import 'package:rainclash/widgets/settings/setting_target.dart';
import 'package:rainclash/widgets/widgets.dart';

const _maxLocks = 32;
const _refreshInterval = Duration(seconds: 10);

/// Opens the lock list as a sheet; null [profileId] edits the locks that
/// apply to every profile.
Future<void> showSiteLockSheet(BuildContext context, {int? profileId}) {
  return showSheet<void>(
    context: context,
    props: nestedPagedSheetProps,
    builder: (_) =>
        NestedPagedSheet(builder: (_) => SiteLockView(profileId: profileId)),
  );
}

class SiteLockView extends ConsumerStatefulWidget {
  const SiteLockView({
    super.key,
    this.profileId,
    this.hostFirewall,
    this.androidVpn,
  });

  final int? profileId;

  /// Whether the host firewall status applies; the current platform when null.
  final bool? hostFirewall;

  /// Whether the Android VPN rows apply; the current platform when null.
  final bool? androidVpn;

  @override
  ConsumerState<SiteLockView> createState() => _SiteLockViewState();
}

class _SiteLockViewState extends ConsumerState<SiteLockView> {
  Timer? _timer;
  var _query = SearchQuery('');

  @override
  void initState() {
    super.initState();
    _refresh();
    _timer = Timer.periodic(_refreshInterval, (_) => _refresh());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _refresh() =>
      unawaited(ref.read(siteLockReportStateProvider.notifier).refresh());

  String _label(SiteLock lock) =>
      lock.name.isNotEmpty ? lock.name : lock.entries.firstOrNull ?? lock.id;

  String _names(List<SiteLock> locks, List<String> ids) => [
    for (final lock in locks)
      if (ids.contains(lock.id)) _label(lock),
  ].join(', ');

  void _write(List<SiteLock> locks) {
    final id = widget.profileId;
    if (id == null) {
      ref.read(siteLocksProvider.notifier).value = locks;
    } else {
      ref.read(profileSiteLocksProvider.notifier).setFor(id, locks);
    }
  }

  Future<void> _edit(SiteLock lock, {bool isNew = false}) async {
    final edited = await showSiteLockEditor(
      context,
      lock,
      isNew: isNew,
      profileId: widget.profileId,
    );
    if (!mounted) return;
    if (edited == null) {
      // A refused save left its report behind; the core kept the saved locks.
      _refresh();
      return;
    }
    _write(
      withSiteLock(ref.read(locksForProfileProvider(widget.profileId)), edited),
    );
  }

  Future<void> _add({SiteLockPreset? preset}) => _edit(
    SiteLock(
      id: snowflake.id.toString(),
      enabled: true,
      name: preset?.name ?? '',
      preset: preset?.id ?? '',
    ),
    isNew: true,
  );

  Future<void> _addFromPreset() async {
    final preset = await showSiteLockPresetSheet(context);
    if (preset == null || !mounted) return;
    await _add(preset: preset);
  }

  void _toggle(SiteLock lock, bool enabled) => _write([
    for (final item in ref.read(locksForProfileProvider(widget.profileId)))
      item.id == lock.id ? item.copyWith(enabled: enabled) : item,
  ]);

  Future<void> _delete(SiteLock lock) async {
    final l = context.appLocalizations;
    final confirmed = await dialogs.showMessage(
      message: TextSpan(text: l.siteLockDeleteConfirm(_label(lock))),
      destructive: true,
      confirmText: l.delete,
    );
    if (confirmed != true || !mounted) return;
    _write([
      for (final item in ref.read(locksForProfileProvider(widget.profileId)))
        if (item.id != lock.id) item,
    ]);
  }

  ({String text, Color? color}) _stateOf(
    AppLocalizations l,
    SiteLock lock,
    SiteLockReport? report,
  ) {
    final colorScheme = context.colorScheme;
    final problem = report?.problems
        .where((item) => item.id == lock.id)
        .firstOrNull;
    if (problem != null && problem.message.isNotEmpty) {
      return (text: problem.message, color: colorScheme.error);
    }
    if (!lock.enabled) return (text: l.siteLockOff, color: null);
    final state = report?.locks.where((item) => item.id == lock.id).firstOrNull;
    final exit = state?.exit;
    return switch (state?.status) {
      SiteLockStatus.ready => (
        text: exit == null
            ? l.siteLockReady
            : lock.exits.any(
                (item) => item.type == 'group' && item.name == exit,
              )
            ? '${l.proxyGroup} · $exit'
            : l.siteLockThrough(exit),
        color: null,
      ),
      SiteLockStatus.disabled => (text: l.siteLockOff, color: null),
      SiteLockStatus.noExit => (
        text: l.siteLockNoExit,
        color: colorScheme.error,
      ),
      SiteLockStatus.exitsDown => (
        text: l.siteLockExitsDown,
        color: colorScheme.warning,
      ),
      _ => (text: l.siteLockWaiting, color: null),
    };
  }

  Widget _row(AppLocalizations l, SiteLock lock, SiteLockReport? report) {
    final state = _stateOf(l, lock, report);
    return ContextMenuRegion(
      menuItems: [
        CommonPopupMenuItem(
          danger: true,
          glyph: AppGlyphs.delete,
          label: l.delete,
          onPressed: () => unawaited(_delete(lock)),
        ),
      ],
      child: ListItem(
        title: Text(_label(lock), maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: Text(state.text, style: TextStyle(color: state.color)),
        trailing: CommonSwitch(
          value: lock.enabled,
          onChanged: (value) => _toggle(lock, value),
        ),
        onTap: () => unawaited(_edit(lock)),
      ),
    );
  }

  List<Widget> _banners(
    AppLocalizations l,
    List<SiteLock> locks,
    SiteLockReport? report,
  ) {
    final host = widget.hostFirewall ?? (system.isLinux || system.isWindows);
    final anyEnabled = locks.any((lock) => lock.enabled);
    final tunEnabled = ref.watch(
      patchClashConfigProvider.select((state) => state.tun.enable),
    );
    final hostStatus = ref.watch(siteLockHostStateProvider);
    Widget card(IssueTone tone, String title, String body) =>
        IssueCard(tone: tone, title: title, body: body);
    return [
      if (report != null && !report.applied)
        card(
          IssueTone.error,
          l.siteLockRejectedTitle,
          [
            l.siteLockRejectedBody,
            for (final problem in report.problems)
              if (problem.message.isNotEmpty) problem.message,
          ].join('\n'),
        ),
      if (host && anyEnabled) ...[
        if (hostStatus == SiteLockHostStatus.helperUnavailable)
          card(IssueTone.warning, l.siteLockHelperTitle, l.siteLockHelperBody),
        if (hostStatus == SiteLockHostStatus.failed)
          card(
            IssueTone.error,
            l.siteLockFirewallTitle,
            l.siteLockFirewallBody,
          ),
        if (!tunEnabled)
          card(IssueTone.warning, l.siteLockTunOffTitle, l.siteLockTunOffBody),
      ],
      if ((widget.androidVpn ?? system.isAndroid) && anyEnabled)
        if (_bypassBody(l) case final body?)
          card(IssueTone.warning, l.siteLockExcludedAppsTitle, body),
      if (host &&
          !anyEnabled &&
          (hostStatus == SiteLockHostStatus.helperUnavailable ||
              hostStatus == SiteLockHostStatus.failed))
        card(
          IssueTone.warning,
          l.siteLockStillBlockedTitle,
          l.siteLockStillBlockedBody,
        ),
      for (final warning in report?.warnings ?? const <SiteLockWarning>[])
        if (_names(locks, warning.locks) case final names when names.isNotEmpty)
          switch (warning.code) {
            'core-only' => card(
              IssueTone.warning,
              l.siteLockCoreOnlyTitle,
              l.siteLockCoreOnlyBody(names),
            ),
            _ => const SizedBox.shrink(),
          },
    ];
  }

  String? _bypassBody(AppLocalizations l) {
    final options = ref.watch(
      vpnOptionsProvider.select((state) => state.value),
    );
    if (options == null || !options.enable) return null;
    return switch (options.excludedApps) {
      null => l.siteLockSelectedAppsBody,
      final apps when apps.isNotEmpty => l.siteLockExcludedAppsBody(
        apps.length,
      ),
      _ => null,
    };
  }

  @override
  Widget build(BuildContext context) {
    final l = context.appLocalizations;
    final host = widget.hostFirewall ?? (system.isLinux || system.isWindows);
    final android = widget.androidVpn ?? system.isAndroid;
    final active = ref.watch(currentProfileIdProvider) == widget.profileId;
    final locks = ref.watch(locksForProfileProvider(widget.profileId));
    final report = active ? ref.watch(siteLockReportStateProvider) : null;
    final gap = listHeaderPaddingOf(context).top;
    final visible = _query.isEmpty
        ? locks
        : [
            for (final lock in locks)
              if (_query.matches([_label(lock), ...lock.entries])) lock,
          ];
    final showGroups =
        active &&
        ref.watch(
          rcxStatusStateProvider.select((s) => s?.lockedGroups != null),
        ) &&
        ref.watch(currentProfileProvider.select((p) => p != null)) &&
        (_query.isEmpty || _query.matches([l.siteLockGroups]));
    return CommonScaffold(
      title: l.siteLockTitle,
      searchState: AppBarSearchState(
        onSearch: (value) => setState(() => _query = SearchQuery(value)),
      ),
      searchInBar: true,
      primaryAction: IconButtonData(
        glyph: AppGlyphs.add,
        tooltip: l.siteLockNew,
        onPressed: locks.length >= _maxLocks ? null : () => unawaited(_add()),
      ),
      iconActions: [
        IconButtonData(
          glyph: AppGlyphs.sparkle,
          tooltip: l.siteLockFromPreset,
          onPressed: locks.length >= _maxLocks
              ? null
              : () => unawaited(_addFromPreset()),
        ),
      ],
      body: NullStatusSwitcher(
        isEmpty: visible.isEmpty && !showGroups,
        isSearching: _query.isNotEmpty,
        nullStatus: NullStatus(
          label: l.siteLockEmpty,
          description: l.siteLockEmptyHint,
          illustration: NullStatusIllustration.rules,
          action: TonalButton(
            size: TonalButtonSize.bar,
            glyph: AppGlyphs.addCircle,
            label: l.add,
            onPressed: () => unawaited(_add()),
          ),
        ),
        child: SettingsPageScroll(
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: 16,
            ).copyWith(top: context.sectionsTopPadding, bottom: 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (showGroups)
                  generateSection(
                    items: [
                      ListItem(
                        title: Text(l.siteLockGroups),
                        leading: const GlyphIcon(AppGlyphs.layers),
                        trailing: const GlyphIcon(AppGlyphs.chevronForward),
                        onTap: () => unawaited(
                          showInSheet<void>(
                            context,
                            builder: (_) =>
                                SiteLockGroupsView(profileId: widget.profileId),
                          ),
                        ),
                      ),
                    ],
                    footer: l.siteLockGroupsHint,
                  ),
                if (active)
                  for (final banner in _banners(l, locks, report))
                    Padding(
                      padding: EdgeInsets.only(top: gap),
                      child: banner,
                    ),
                if (visible.isNotEmpty)
                  generateSection(
                    items: [for (final lock in visible) _row(l, lock, report)],
                    footer: [
                      l.siteLockFooter,
                      if (host) l.siteLockFooterDesktop,
                      if (android) l.siteLockFooterAndroid,
                    ].join('\n\n'),
                  ),
                if (active && host) const SiteLockHostGroup(),
                if (active && (android || host))
                  generateSection(
                    items: const [KillSwitchTile()],
                    footer: android
                        ? l.siteLockKillSwitchDesc
                        : l.siteLockKillSwitchDescDesktop,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class SiteLockGroupsView extends ConsumerStatefulWidget {
  const SiteLockGroupsView({super.key, this.profileId});

  final int? profileId;

  @override
  ConsumerState<SiteLockGroupsView> createState() => _SiteLockGroupsState();
}

class _SiteLockGroupsState extends ConsumerState<SiteLockGroupsView> {
  bool _saving = false;
  String? _error;

  Future<void> _toggle(String name, bool enabled) async {
    if (_saving || widget.profileId != ref.read(currentProfileIdProvider)) {
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    var applied = false;
    try {
      applied = await ref
          .read(rcxRoutingActionProvider.notifier)
          .setGroupLock(name, enabled);
    } catch (error) {
      commonPrint.log(
        'Applying group lock failed: $error',
        logLevel: LogLevel.warning,
      );
    } finally {
      if (mounted) {
        setState(() {
          _saving = false;
          if (!applied) {
            _error = context.appLocalizations.siteLockGroupNotApplied;
          }
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.appLocalizations;
    final applied = ref.watch(
      rcxStatusStateProvider.select((s) => s?.lockedGroups),
    );
    final groups = ref.watch(groupsProvider);
    final names = {for (final group in groups) group.name, ...?applied}.toList()
      ..sort();
    return CommonScaffold(
      title: l.siteLockGroups,
      body:
          applied == null ||
              widget.profileId != ref.watch(currentProfileIdProvider)
          ? NullStatus(
              label: l.rcxHubNeedsCore,
              illustration: NullStatusIllustration.proxies,
            )
          : SettingsPageScroll(
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                ).copyWith(top: context.sectionsTopPadding, bottom: 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    ErrorBanner(message: _error),
                    generateSection(
                      items: [
                        for (final name in names)
                          ListItem.toggle(
                            title: EmojiText(name),
                            value: applied.contains(name),
                            onChanged: _saving
                                ? null
                                : (enabled) =>
                                      unawaited(_toggle(name, enabled)),
                          ),
                      ],
                      footer: l.siteLockGroupsHint,
                    ),
                  ],
                ),
              ),
            ),
    );
  }
}
