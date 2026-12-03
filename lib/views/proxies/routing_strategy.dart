import 'dart:async';
import 'dart:convert';

import 'package:collection/collection.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rainclash/common/common.dart';
import 'package:rainclash/enum/enum.dart';
import 'package:rainclash/features/form/form.dart';
import 'package:rainclash/models/models.dart';
import 'package:rainclash/pages/editor.dart';
import 'package:rainclash/providers/providers.dart';
import 'package:rainclash/ui/icons/icons.dart';
import 'package:rainclash/widgets/widgets.dart';
import 'package:yaml/yaml.dart';

import 'routing.dart';
import 'routing_country.dart';

const _hold = 'version: 1\nlevels:\n  - pick: hold\n';

bool watchGroupBehaviour(WidgetRef ref, Group group) {
  final reported = ref.watch(
    rcxStatusStateProvider.select(
      (status) => status?.strategies.containsKey(group.name) == true,
    ),
  );
  final saved = ref.watch(
    currentRoutingLayerProvider.select(
      (layer) =>
          layer.localGroups.containsKey(group.name) ||
          layer.strategies.containsKey(group.name),
    ),
  );
  if (reported || saved) return true;
  if (group.name == GroupName.GLOBAL.name ||
      ref.watch(rcxGroupProvider(group.name)) != null) {
    return false;
  }
  return scriptedGroupsVisible &&
      ref.watch(appSettingProvider.select((s) => s.editScriptedGroups)) &&
      ref.watch(canScriptGroupsProvider);
}

Future<void> showGroupBehaviour(BuildContext context, String group) {
  return BaseNavigator.push<void>(context, _GroupBehaviourView(group: group));
}

Future<void> showNewStrategyGroup(BuildContext context) {
  return showFormSheet<void>(
    context: context,
    builder: (_) => const ScriptedGroupEditor(),
  );
}

class _GroupBehaviourView extends ConsumerStatefulWidget {
  const _GroupBehaviourView({required this.group});

  final String group;

  @override
  ConsumerState<_GroupBehaviourView> createState() => _GroupBehaviourState();
}

class _GroupBehaviourState extends ConsumerState<_GroupBehaviourView> {
  bool _pending = false;
  String? _error;

  Future<bool> _run(Future<bool> Function() work) async {
    if (_pending) return false;
    setState(() {
      _pending = true;
      _error = null;
    });
    try {
      final applied = await work();
      if (!applied && mounted) {
        setState(() => _error = context.appLocalizations.rcxStrategyNotApplied);
      }
      return applied;
    } catch (_) {
      if (mounted) {
        setState(() => _error = context.appLocalizations.rcxStrategyNotApplied);
      }
      return false;
    } finally {
      if (mounted) setState(() => _pending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final group = widget.group;
    final l = context.appLocalizations;
    final status = ref.watch(rcxStatusStateProvider);
    final report = status?.strategies[group];
    final layer = ref.watch(currentRoutingLayerProvider);
    final local = layer.localGroups[group];
    final supported = ref.watch(canScriptGroupsProvider);
    final profileId = ref.watch(
      currentProfileProvider.select((profile) => profile?.id),
    );
    final proxy = ref.watch(
      groupsProvider.select((state) => state.getGroup(group)),
    );
    final legacy = ref.watch(rcxGroupProvider(group));
    final action = ref.read(rcxRoutingActionProvider.notifier);
    final saved = layer.strategies[group];
    final active = report?.source ?? '';
    final automatic = active == 'user' && saved?.trim() == _hold.trim();
    Future<void> select(String? source) async {
      await _run(() => action.setStrategy(group, source));
    }

    final issue = switch (report) {
      final report? when report.issue.isNotEmpty => l.rcxProblemProfileInvalid(
        report.issue,
      ),
      final report? when report.empty => l.rcxProblemGroupEmpty,
      _ when !supported => l.rcxStrategyCoreUnavailable,
      _ => null,
    };
    Future<void> delete() async {
      final confirmed = await dialogs.showMessage(
        title: l.delete,
        destructive: true,
        message: TextSpan(text: l.rcxDeleteProfile(group)),
      );
      if (confirmed != true || !context.mounted) return;
      final removed = await _run(
        () => action.setLocalStrategyGroup(group, null, null),
      );
      if (!context.mounted) return;
      if (removed) {
        Navigator.of(context).pop();
      }
    }

    return CommonScaffold(
      title: group,
      menuItems: [
        if (local != null)
          CommonPopupMenuItem(
            glyph: AppGlyphs.delete,
            label: l.delete,
            danger: true,
            onPressed: _pending ? null : () => unawaited(delete()),
          ),
      ],
      body: ListView(
        padding:
            EdgeInsets.fromLTRB(16, context.contentTopPadding, 16, 24) +
            context.bodyInsets,
        children: [
          ErrorBanner(message: _error ?? issue),
          if (supported)
            generateSection(
              title: l.rcxBehaviour,
              items: [
                _choice(
                  proxy?.type == GroupType.Selector
                      ? l.rcxModeManual
                      : l.rcxWouldDo,
                  active.isEmpty,
                  () => unawaited(select('')),
                ),
                if (proxy?.type == GroupType.Selector)
                  _choice(
                    l.rcxStrategyAuto,
                    automatic,
                    () => unawaited(select(_hold)),
                  ),
                if (report?.offered == true)
                  _choice(
                    l.rcxSourceProvider,
                    active == 'provider',
                    () => unawaited(select(null)),
                  ),
              ],
            ),
          generateSection(
            items: [
              if (supported && proxy != null)
                ListItem(
                  title: Text(l.rcxStrategyEdit),
                  subtitle: active == 'user' && !automatic
                      ? Text(l.rcxFromYours)
                      : null,
                  trailing: const DisclosureIndicator(),
                  onTap: _pending
                      ? null
                      : () async {
                          String? text = saved;
                          if (text == null || text.isEmpty) {
                            final loaded = await _run(() async {
                              final source = await action.studio({
                                'op': 'source',
                                'kind': 'strategy',
                                'group': group,
                              });
                              text = source?.text;
                              return source != null && source.errors.isEmpty;
                            });
                            if (!loaded) return;
                          }
                          if (!context.mounted) return;
                          if (ref.read(currentProfileProvider)?.id !=
                              profileId) {
                            setState(
                              () => _error = l.rcxStrategyProfileChanged,
                            );
                            return;
                          }
                          await showFormSheet<void>(
                            context: context,
                            builder: (_) => ScriptedGroupEditor(
                              group: group,
                              local: local,
                              source: text,
                            ),
                          );
                        },
                ),
              if (legacy != null)
                ListItem(
                  title: Text(l.rcxGroupProfiles),
                  trailing: const DisclosureIndicator(),
                  onTap: () => unawaited(showRoutingSheet(context, group)),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _choice(String label, bool selected, VoidCallback select) {
    return DecorationListItem(
      isSelected: selected,
      title: Text(label),
      trailing: selected ? const SelectionCheck() : null,
      onPressed: selected || _pending ? null : select,
    );
  }
}

class ScriptedGroupEditor extends ConsumerStatefulWidget {
  const ScriptedGroupEditor({super.key, this.group, this.local, this.source});

  final String? group;
  final RcxLocalStrategyGroup? local;
  final String? source;

  @override
  ConsumerState<ScriptedGroupEditor> createState() => _StrategyEditorState();
}

class _StrategyEditorState extends ConsumerState<ScriptedGroupEditor> {
  late final _name = TextEditingController(text: widget.group);
  late List<String> _members = widget.local?.members ?? [];
  late List<String> _providers = widget.local?.providers ?? [];
  late String _source = widget.source?.isNotEmpty == true
      ? widget.source!
      : _hold;

  late final int? _profileId;
  late bool _includeAll;
  late bool _asText;
  late bool _showFilters;
  final _preferredName = TextEditingController();
  List<String> _excludedCountries = [];
  bool _lowestLatency = false;
  RcxStudioResult? _preview;
  bool _pending = false;
  String? _error;

  bool get _isLocal => widget.group == null || widget.local != null;

  @override
  void initState() {
    super.initState();
    _profileId = ref.read(currentProfileProvider)?.id;
    _asText = !_readSimpleSource(_source);
    _includeAll = widget.local?.includeAll ?? widget.group == null;
    _showFilters =
        _preferredName.text.isNotEmpty || _excludedCountries.isNotEmpty;
  }

  @override
  void dispose() {
    _name.dispose();
    _preferredName.dispose();
    super.dispose();
  }

  Future<void> _apply({required bool save}) async {
    if (_pending) return;
    final group = _name.text.trim();
    final source = _source;
    FocusScope.of(context).unfocus();
    final spec = !_isLocal
        ? null
        : RcxLocalStrategyGroup(
            includeAll: _includeAll,
            members: _includeAll ? const [] : _members,
            providers: _includeAll ? const [] : _providers,
          );
    final action = ref.read(rcxRoutingActionProvider.notifier);
    final l = context.appLocalizations;
    setState(() {
      _pending = true;
      _error = null;
      _preview = null;
    });
    try {
      final preview = await action.studio({
        'kind': 'strategy',
        'op': 'lint',
        'group': group,
        'text': source,
        if (spec != null) 'localGroup': spec.toJson(),
        if (widget.group == null) 'create': true,
      });
      if (!mounted) return;
      setState(() {
        _preview = preview;
        _error = preview == null ? l.rcxStrategyCoreUnavailable : null;
      });
      if (!save || preview == null || preview.errors.isNotEmpty) return;
      if (ref.read(currentProfileProvider)?.id != _profileId) {
        setState(() => _error = l.rcxStrategyProfileChanged);
        return;
      }
      final applied = spec == null
          ? await action.setStrategy(group, source)
          : await action.setLocalStrategyGroup(group, spec, source);
      if (!mounted) return;
      if (applied) {
        Navigator.of(context).pop();
      } else {
        setState(() => _error = l.rcxStrategyNotApplied);
      }
    } catch (error) {
      if (mounted) setState(() => _error = l.rcxStrategyNotApplied);
    } finally {
      if (mounted) setState(() => _pending = false);
    }
  }

  bool _readSimpleSource(String input) {
    try {
      final root = loadYaml(input);
      if (root is! Map || root['levels'] is! List) return false;
      final levels = root['levels'] as List;
      if (levels.isEmpty || levels.first is! Map) return false;
      final level = levels.first as Map;
      final filter = level['match'];
      final exclude = root['exclude'];
      final countries = exclude is Map ? exclude['countries'] : null;
      _excludedCountries = countries is List
          ? countries.map((country) => country.toString()).toList()
          : [];
      _preferredName.text = filter is Map
          ? filter['name-contains']?.toString() ?? ''
          : '';
      _lowestLatency = level['pick'] == 'latency';
      return const DeepCollectionEquality().equals(
        loadYaml(_simpleSource()),
        root,
      );
    } on YamlException {
      return false;
    }
  }

  String _simpleSource() {
    final preferred = _preferredName.text;
    final excluded = _excludedCountries;
    final pick = _lowestLatency ? 'latency' : 'hold';
    return [
      'version: 1',
      if (excluded.isNotEmpty) 'exclude: {countries: ${jsonEncode(excluded)}}',
      'levels:',
      if (preferred.isNotEmpty) ...[
        '  - match: {name-contains: ${jsonEncode(preferred)}}',
        '    pick: $pick',
      ],
      '  - pick: $pick',
      '',
    ].join('\n');
  }

  void _clearPreview(String _) => setState(() {
    _preview = null;
    _error = null;
  });

  Future<void> _editYaml() async {
    final text = await BaseNavigator.push<String>(
      context,
      EditorPage(
        title: context.appLocalizations.rcxStrategyYaml,
        content: _source,
        schema: EditorSchema.groupStrategy,
        onSave: (context, _, content) async {
          final text = await content.readText();
          if (context.mounted) Navigator.of(context).pop(text);
        },
      ),
    );
    if (!mounted || text == null || text == _source) return;
    setState(() {
      _source = text;
      _asText = !_readSimpleSource(text);
      _showFilters =
          _preferredName.text.isNotEmpty || _excludedCountries.isNotEmpty;
      _preview = null;
      _error = null;
    });
  }

  Future<void> _editNames({required bool providers}) async {
    final names = await showInSheet<List<String>>(
      context,
      builder: (_) => ListEditView(
        title: providers
            ? context.appLocalizations.proxyProviders
            : context.appLocalizations.rcxServers,
        items: providers ? _providers : _members,
        titleBuilder: (name) => EmojiText(name),
        itemMaxLength: TextInputLimits.name,
      ),
    );
    if (!mounted || names == null) return;
    if (providers) {
      _providers = names;
    } else {
      _members = names;
    }
    _clearPreview('');
  }

  Future<void> _pickCountries() async {
    final countries = await pickCountries(
      context,
      selected: _excludedCountries,
      groupName: widget.group,
    );
    if (!mounted || countries == null) return;
    _excludedCountries = countries;
    _changeSimpleSource('');
  }

  void _changeSimpleSource(String _) {
    _source = _simpleSource();
    _clearPreview('');
  }

  Widget _input(
    String title,
    TextEditingController controller, {
    String? hint,
    ValueChanged<String>? onChanged,
  }) {
    return FormRow(
      title: title,
      trailing: IgnorePointer(
        ignoring: _pending,
        child: FormRowTextField(
          controller: controller,
          hintText: hint,
          autocorrect: false,
          inputFormatters: TextInputLimits.limit(TextInputLimits.name),
          onChanged: onChanged ?? _clearPreview,
        ),
      ),
    );
  }

  Widget _pick(String label, bool latency) {
    final selected = latency == _lowestLatency;
    return DecorationListItem(
      isSelected: selected,
      title: Text(label),
      trailing: selected ? const SelectionCheck() : null,
      onPressed: selected || _pending
          ? null
          : () {
              _lowestLatency = latency;
              _changeSimpleSource('');
            },
    );
  }

  Widget _namesRow(
    String title,
    List<String> names, {
    required bool providers,
  }) {
    return ListItem(
      title: Text(title),
      subtitle: names.isEmpty ? null : EmojiText(names.join(', '), maxLines: 2),
      trailing: const DisclosureIndicator(),
      onTap: _pending
          ? null
          : () => unawaited(_editNames(providers: providers)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = context.appLocalizations;
    final preview = _preview;
    final filters = [
      if (_preferredName.text.isNotEmpty)
        l.rcxLadderNameHas(_preferredName.text),
      ..._excludedCountries.map((code) => rcxCountryName(context, code)),
    ];
    final errors = [
      ?_error,
      for (final issue in preview?.errors ?? const <RcxIssue>[]) issue.message,
    ];
    return FormPage(
      title: widget.group ?? l.rcxAddGroup,
      saveLabel: widget.group == null ? l.rcxAddGroup : l.save,
      saving: _pending,
      error: errors.isEmpty ? null : errors.join('\n'),
      onSave: _pending || _name.text.trim().isEmpty
          ? null
          : () => unawaited(_apply(save: true)),
      actions: [
        IconButtonData(
          glyph: AppGlyphs.code,
          tooltip: l.rcxStrategyYaml,
          onPressed: _pending ? null : () => unawaited(_editYaml()),
        ),
      ],
      children: [
        if (widget.group == null)
          generateSection(
            items: [_input(l.name, _name, hint: l.rcxCheckGroup)],
          ),
        if (_isLocal)
          generateSection(
            title: l.rcxServers,
            items: [
              FormRow(
                title: l.rcxStrategyAllServers,
                trailing: CommonSwitch(
                  value: _includeAll,
                  onChanged: _pending
                      ? null
                      : (value) {
                          _includeAll = value;
                          _clearPreview('');
                        },
                ),
              ),
              if (!_includeAll) ...[
                _namesRow(l.rcxServers, _members, providers: false),
                _namesRow(l.proxyProviders, _providers, providers: true),
              ],
            ],
          ),
        generateSection(
          title: l.rcxBehaviour,
          items: _asText
              ? [
                  ListItem(
                    title: Text(l.rcxStrategyYaml),
                    trailing: const DisclosureIndicator(),
                    onTap: _pending ? null : () => unawaited(_editYaml()),
                  ),
                ]
              : [
                  _pick(l.rcxStrategyHold, false),
                  _pick(l.rcxStrategyLowestLatency, true),
                ],
        ),
        if (!_asText)
          generateSection(
            items: [
              DecorationListItem(
                title: Text(l.filter),
                subtitle: filters.isNotEmpty && !_showFilters
                    ? Text(filters.join(' · '), maxLines: 2)
                    : null,
                trailing: GlyphIcon(
                  _showFilters ? AppGlyphs.chevronUp : AppGlyphs.chevronDown,
                ),
                onPressed: _pending
                    ? null
                    : () => setState(() => _showFilters = !_showFilters),
              ),
              if (_showFilters) ...[
                _input(
                  l.rcxStrategyPreferNames,
                  _preferredName,
                  hint: l.optional,
                  onChanged: _changeSimpleSource,
                ),
                ListItem(
                  title: Text(l.rcxLadderExceptCountries),
                  subtitle: Text(
                    _excludedCountries.isEmpty
                        ? l.optional
                        : _excludedCountries
                              .map((code) => rcxCountryName(context, code))
                              .join(', '),
                    maxLines: 2,
                  ),
                  trailing: const DisclosureIndicator(),
                  onTap: _pending ? null : () => unawaited(_pickCountries()),
                ),
              ],
            ],
          ),
        TextButton(
          onPressed: _pending ? null : () => unawaited(_apply(save: false)),
          child: Text(l.preview),
        ),
        if (preview != null)
          for (final (index, members) in preview.strategyLevels.indexed)
            generateSection(
              title: l.rcxLadderStep(index + 1),
              footer: l.rcxLadderFits(members.length),
              items: [
                if (members.isNotEmpty)
                  ListItem(
                    title: EmojiText(members.take(3).join(', '), maxLines: 2),
                    trailing: const DisclosureIndicator(),
                    onTap: () => unawaited(
                      BaseNavigator.push<void>(
                        context,
                        _StrategyMembers(
                          title: l.rcxLadderStep(index + 1),
                          names: members,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
      ],
    );
  }
}

class _StrategyMembers extends StatelessWidget {
  const _StrategyMembers({required this.title, required this.names});

  final String title;
  final List<String> names;

  @override
  Widget build(BuildContext context) {
    return CommonScaffold(
      title: title,
      body: ListView.builder(
        padding:
            EdgeInsets.fromLTRB(16, context.contentTopPadding, 16, 24) +
            context.bodyInsets,
        itemCount: names.length,
        itemBuilder: (_, index) => ListItem(title: EmojiText(names[index])),
      ),
    );
  }
}
