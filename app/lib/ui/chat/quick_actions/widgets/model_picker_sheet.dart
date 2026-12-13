import 'dart:async';

import 'package:app/config/dependencies.dart';
import 'package:app/routing/adaptive.dart';
import 'package:app/ui/chat/quick_actions/widgets/dismiss_on_session_change.dart';
import 'package:flutter/foundation.dart';
import 'package:app/data/actions/actions_repository.dart';
import 'package:app/l10n/app_localizations.dart';
import 'package:app/protocol/protocol.dart';
import 'package:app/ui/core/themes/themes.dart';
import 'package:app/ui/chat/quick_actions/viewmodels/quick_actions_viewmodel.dart';
import 'package:material_ui/material_ui.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:provider/provider.dart';

/// Plan/28 Wave C — Model sub-picker pushed from the Quick Actions sheet.
/// Lists every model the Pi reports as available, optionally filtered by
/// provider. Tapping a row dispatches `model_set` via the parent
/// [QuickActionsViewModel] and closes the sub-picker on success.
Future<void> showModelPickerSheet(
  BuildContext context, {
  QuickActionsViewModel? vm,
}) {
  final selection = vm == null ? context.read<SessionSelection>() : null;
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: context.colors.bg,
    barrierColor: Colors.black.withValues(alpha: 0.6),
    isScrollControlled: true,
    showDragHandle: false,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
    ),
    builder: (ctx) {
      if (vm == null) {
        return DismissOnSessionChange(
          selection: selection!,
          child: ChangeNotifierProvider<QuickActionsViewModel>(
            create: (_) => injector.get<QuickActionsViewModel>(),
            child: const _ModelPickerBody(standalone: true),
          ),
        );
      }
      return ChangeNotifierProvider<QuickActionsViewModel>.value(
        value: vm,
        child: const _ModelPickerBody(),
      );
    },
  );
}

class _ModelPickerBody extends StatefulWidget {
  const _ModelPickerBody({this.standalone = false});

  final bool standalone;

  @override
  State<_ModelPickerBody> createState() => _ModelPickerBodyState();
}

class _ModelPickerBodyState extends State<_ModelPickerBody>
    with WidgetsBindingObserver {
  late final QuickActionsViewModel _vm;
  late ActiveRoomMeta _target;
  ModelsCatalogue? _catalogue;
  Object? _error;
  String? _pickError;
  Future<void>? _inFlight;
  Timer? _timer;
  int _revision = 0;
  bool _foreground = true;
  bool _validated = false;
  String? _providerFilter;

  bool get _canRefresh => _foreground && _target.online;

  @override
  void initState() {
    super.initState();
    _vm = context.read<QuickActionsViewModel>();
    _target = _vm.modelsContext;
    _catalogue = _vm.cachedModels;
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    _foreground = lifecycle == null || lifecycle == AppLifecycleState.resumed;
    WidgetsBinding.instance.addObserver(this);
    _vm.addListener(_onContext);
    _bindRefresh();
  }

  void _onContext() {
    if (!mounted || _target == _vm.modelsContext) return;
    final next = _vm.modelsContext;
    final changedTarget =
        next.peerEpk != _target.peerEpk || next.roomId != _target.roomId;
    _target = next;
    _revision++;
    _inFlight = null;
    setState(() {
      if (changedTarget) {
        _catalogue = _vm.cachedModels;
        _providerFilter = null;
      }
      _validated = false;
      _error = null;
      _pickError = null;
    });
    _bindRefresh();
  }

  void _bindRefresh() {
    _timer?.cancel();
    _timer = null;
    if (!_canRefresh) return;
    unawaited(_refresh());
    _timer = Timer.periodic(const Duration(seconds: 5), (_) {
      unawaited(_refresh());
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final foreground = state == AppLifecycleState.resumed;
    if (_foreground == foreground) return;
    setState(() {
      _foreground = foreground;
      _validated = false;
    });
    _bindRefresh();
  }

  Future<void> _refresh() {
    if (!_canRefresh) return Future.value();
    if (_inFlight != null) return _inFlight!;
    final revision = _revision;
    late final Future<void> flight;
    flight = (() async {
      try {
        final cat = await _vm.loadModels(forceRefresh: true);
        if (!mounted || revision != _revision) return;
        // Keep the existing list subtree and scroll position on equal data.
        final equal =
            _catalogue?.current == cat.current &&
            listEquals(_catalogue?.models, cat.models);
        setState(() {
          if (!equal) _catalogue = cat;
          _validated = _foreground;
          _error = null;
        });
      } on ActionFailure catch (e) {
        if (!mounted || revision != _revision) return;
        setState(() {
          _error = e;
          _validated = false;
        });
      } finally {
        if (identical(_inFlight, flight)) _inFlight = null;
      }
    })();
    _inFlight = flight;
    return flight;
  }

  @override
  void dispose() {
    _revision++;
    _timer?.cancel();
    _vm.removeListener(_onContext);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _onPick(WireModel model) async {
    final vm = _vm;
    if (!vm.modelsContext.online || !_foreground) return;
    try {
      await vm.setModel(model);
      if (!mounted) return;
      Navigator.of(context).pop();
    } on ActionFailure catch (e) {
      // The parent sheet handles its own errors. Direct entry keeps the
      // feedback visible in the picker, above the chat's covered snackbar area.
      if (!mounted || !widget.standalone) return;
      setState(() => _pickError = e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final mq = MediaQuery.of(context);
    final maxHeight = mq.size.height * 0.78;
    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: Padding(
          padding: EdgeInsets.only(bottom: mq.viewInsets.bottom),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(height: 10),
              _DragHandle(),
              const SizedBox(height: 8),
              _Header(onRefresh: _refresh),
              if (_pickError case final message?)
                Semantics(
                  liveRegion: true,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                    child: Text(
                      message,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: context.typo.sansBody.copyWith(
                        color: colors.error,
                      ),
                    ),
                  ),
                ),
              Divider(color: colors.border, height: 1, thickness: 1),
              Flexible(
                child: _catalogue == null
                    ? (!_target.online || _error != null
                          ? _ErrorState(
                              message: !_target.online
                                  ? AppLocalizations.of(context)!.offlineHint
                                  : (_error as ActionFailure).message,
                              onRetry: _refresh,
                            )
                          : const _LoadingState())
                    : Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (!_validated || _error != null || !_target.online)
                            Padding(
                              padding: const EdgeInsets.all(8),
                              child: Text(
                                '${AppLocalizations.of(context)!.modelsLastKnown}'
                                '${!_target.online ? " — ${AppLocalizations.of(context)!.offlineHint}" : ""}'
                                '${_error != null ? " — ${(_error as ActionFailure).message}" : ""}',
                                style: context.typo.sansBody.copyWith(
                                  color: colors.muted,
                                ),
                              ),
                            ),
                          Flexible(
                            child: _catalogue!.models.isEmpty
                                ? const _EmptyState()
                                : _ProviderTabs(
                                    catalogue: ModelsCatalogue(
                                      models: _catalogue!.models,
                                      current: _vm.currentModel,
                                    ),
                                    selectedProvider: _providerFilter,
                                    onProviderTap: (p) =>
                                        setState(() => _providerFilter = p),
                                    onModelPick: _canRefresh ? _onPick : null,
                                  ),
                          ),
                        ],
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------

class _DragHandle extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return Container(
      width: 36,
      height: 4,
      decoration: BoxDecoration(
        color: context.colors.border,
        borderRadius: BorderRadius.circular(2),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  final VoidCallback onRefresh;
  const _Header({required this.onRefresh});

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 6, 8, 10),
      child: Row(
        children: [
          IconButton(
            icon: Icon(LucideIcons.arrowLeft, size: 18, color: colors.muted),
            onPressed: () => Navigator.of(context).pop(),
            tooltip: AppLocalizations.of(context)!.backTooltip,
          ),
          const SizedBox(width: 4),
          Expanded(
            child: Text(
              AppLocalizations.of(context)!.chooseModel,
              style: TextStyle(
                fontFamily: kMonoFamily,
                fontSize: 13,
                color: colors.text,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          IconButton(
            key: const Key('model-picker-refresh'),
            icon: Icon(LucideIcons.refreshCw, size: 18, color: colors.muted),
            onPressed: onRefresh,
            tooltip: 'Refresh',
          ),
        ],
      ),
    );
  }
}

class _ProviderTabs extends StatelessWidget {
  final ModelsCatalogue catalogue;
  final String? selectedProvider;
  final ValueChanged<String?> onProviderTap;
  final ValueChanged<WireModel>? onModelPick;
  const _ProviderTabs({
    required this.catalogue,
    required this.selectedProvider,
    required this.onProviderTap,
    required this.onModelPick,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final providers = <String>{
      for (final m in catalogue.models) m.provider,
    }.toList()..sort();
    final filtered = selectedProvider == null
        ? catalogue.models
        : catalogue.models
              .where((m) => m.provider == selectedProvider)
              .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (providers.length > 1)
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            child: Row(
              children: [
                _Chip(
                  label: 'all',
                  selected: selectedProvider == null,
                  onTap: () => onProviderTap(null),
                ),
                const SizedBox(width: 6),
                for (final p in providers) ...[
                  _Chip(
                    label: p,
                    selected: selectedProvider == p,
                    onTap: () => onProviderTap(p),
                  ),
                  const SizedBox(width: 6),
                ],
              ],
            ),
          ),
        Flexible(
          child: ListView.separated(
            padding: const EdgeInsets.only(bottom: 18),
            shrinkWrap: true,
            itemCount: filtered.length,
            separatorBuilder: (_, _) =>
                Divider(color: colors.border, height: 1, thickness: 1),
            itemBuilder: (_, i) {
              final m = filtered[i];
              final isCurrent =
                  catalogue.current?.id == m.id &&
                  catalogue.current?.provider == m.provider;
              return _ModelTile(
                model: m,
                current: isCurrent,
                onTap: onModelPick == null ? null : () => onModelPick!(m),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _Chip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;
  const _Chip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          border: Border.all(color: selected ? colors.accent : colors.border),
          color: selected ? colors.accent.withValues(alpha: 0.12) : colors.bg,
          borderRadius: BorderRadius.circular(4),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontFamily: kMonoFamily,
            fontSize: 11,
            color: selected ? colors.accent : colors.muted,
          ),
        ),
      ),
    );
  }
}

class _ModelTile extends StatelessWidget {
  final WireModel model;
  final bool current;
  final VoidCallback? onTap;
  const _ModelTile({
    required this.model,
    required this.current,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          model.name,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontFamily: kMonoFamily,
                            fontSize: 13,
                            color: current ? colors.accent : colors.text,
                          ),
                        ),
                      ),
                      if (model.reasoning) ...[
                        const SizedBox(width: 6),
                        const _Badge(label: 'reasoning'),
                      ],
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    _subtitle(model),
                    style: TextStyle(
                      fontFamily: kMonoFamily,
                      fontSize: 10,
                      color: colors.muted,
                    ),
                  ),
                ],
              ),
            ),
            if (current)
              Icon(LucideIcons.check, color: colors.accent, size: 18),
          ],
        ),
      ),
    );
  }

  static String _subtitle(WireModel m) {
    final ctx = m.contextWindow;
    if (ctx <= 0) return m.provider;
    final humanized = ctx >= 1000 ? '${(ctx / 1000).round()}k' : '$ctx';
    return '${m.provider} · ctx $humanized';
  }
}

class _Badge extends StatelessWidget {
  final String label;
  const _Badge({required this.label});
  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        color: colors.accent.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(3),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontFamily: kMonoFamily,
          fontSize: 9,
          color: colors.accent,
        ),
      ),
    );
  }
}

class _LoadingState extends StatelessWidget {
  const _LoadingState();
  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 120,
      child: Center(
        child: SizedBox(
          width: 18,
          height: 18,
          child: CircularProgressIndicator(
            strokeWidth: 1.6,
            color: context.colors.accent,
          ),
        ),
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState();
  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 120,
      child: Center(
        child: Text(
          AppLocalizations.of(context)!.noModels,
          style: TextStyle(
            fontFamily: kMonoFamily,
            fontSize: 12,
            color: context.colors.muted,
          ),
        ),
      ),
    );
  }
}

class _ErrorState extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;
  const _ErrorState({required this.message, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            message,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontFamily: kMonoFamily,
              fontSize: 12,
              color: colors.error,
            ),
          ),
          const SizedBox(height: 14),
          OutlinedButton(
            onPressed: onRetry,
            style: OutlinedButton.styleFrom(
              foregroundColor: colors.accent,
              side: BorderSide(color: colors.border),
            ),
            child: Text(
              AppLocalizations.of(context)!.retryLabel,
              style: const TextStyle(fontFamily: kMonoFamily, fontSize: 12),
            ),
          ),
        ],
      ),
    );
  }
}
