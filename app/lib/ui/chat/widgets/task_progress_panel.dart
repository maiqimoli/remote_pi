import 'dart:async';
import 'dart:math' as math;

import 'package:app/data/preferences/preferences.dart';
import 'package:app/data/preferences/task_dismissal_store.dart';
import 'package:app/l10n/app_localizations.dart';
import 'package:app/protocol/protocol.dart';
import 'package:app/ui/core/themes/themes.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/semantics.dart' show CustomSemanticsAction;

class TaskProgressPanel extends StatefulWidget {
  const TaskProgressPanel({
    super.key,
    required this.roomKey,
    required this.runs,
    required this.disconnected,
    this.store,
    this.clearUndoSeconds = Preferences.defaultTaskClearUndoSeconds,
    this.layoutBuilder,
  });

  // Null while this chat has no owned snapshot. Keeping the panel mounted
  // preserves local choices through reconnects or a temporarily empty feed.
  final (String peer, String room)? roomKey;
  final List<TaskProgressRun> runs;
  final bool disconnected;

  /// Durable dismissal bookkeeping (+4027). When null the panel falls back
  /// to an ephemeral in-memory store with pre-4027 session-local behavior.
  final TaskDismissalStore? store;
  final int clearUndoSeconds;

  /// Lets the chat lay out the panel and header action from the same observed
  /// snapshot, without giving the header a second dismissal-state owner.
  final Widget Function(
    BuildContext context,
    Widget panel,
    ({int count, bool expanded, VoidCallback onPressed})? hiddenTasks,
  )?
  layoutBuilder;

  @override
  State<TaskProgressPanel> createState() => _TaskProgressPanelState();
}

class _TaskProgressPanelState extends State<TaskProgressPanel> {
  late TaskDismissalStore _store;
  Timer? _expiry;
  final _expanded = <(String, String)>{};
  final _previewedHiddenIds = <String>{};
  final _pending =
      <
        ((String, String), String),
        ({int number, Timer timer, bool fromPreview, bool Function() restore})
      >{};
  int _nextUndoNumber = 0;

  @override
  void initState() {
    super.initState();
    _initStore();
    _syncStore();
  }

  @override
  void didUpdateWidget(covariant TaskProgressPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.roomKey != widget.roomKey) _previewedHiddenIds.clear();
    if (!identical(oldWidget.store, widget.store)) {
      _previewedHiddenIds.clear();
      _cancelUndoTimers();
      _initStore();
    }
    _syncStore();
  }

  @override
  void dispose() {
    _expiry?.cancel();
    _cancelUndoTimers();
    super.dispose();
  }

  void _initStore() {
    final store = _store = widget.store ?? TaskDismissalStore();
    if (!store.hydrated) {
      unawaited(
        store.load().then((_) {
          if (mounted && identical(store, _store)) setState(_syncStore);
        }),
      );
    }
  }

  /// Observe before building so hidden terminal rows never flash visible.
  /// Reconcile at the next deadline even if no new snapshot arrives.
  void _syncStore({bool observeSnapshot = true}) {
    _expiry?.cancel();
    final room = widget.roomKey;
    if (room == null || !_store.hydrated) return;
    if (observeSnapshot) {
      _store.observeSnapshot(room.$1, room.$2, widget.runs);
    }
    _prunePreview(room);
    final delay = _store.nextSnapshotExpiry(room.$1, room.$2, widget.runs);
    if (delay != null) _expiry = Timer(delay, () => setState(_syncStore));
  }

  void _prunePreview((String, String) room) {
    if (_previewedHiddenIds.isEmpty) return;
    final hidden = _hiddenIds(room).toSet();
    // Undo may put a cleared row back in this preview, even at count zero.
    // Collapsing or switching rooms drops its membership independently of Undo.
    _previewedHiddenIds.removeWhere(
      (id) => !hidden.contains(id) && _pending[(room, id)]?.fromPreview != true,
    );
  }

  void _cancelUndoTimers() {
    for (final entry in _pending.values) {
      entry.timer.cancel();
    }
    _pending.clear();
  }

  void _clear((String, String) room, String id) {
    if (!_canSwipe(room, id)) return;
    final fromPreview = _isPreviewed(room, id);
    final restore = _store.clearWithUndo(
      room.$1,
      room.$2,
      id,
      fromPreview: fromPreview,
    );
    if (restore == null) return;
    setState(() {
      final key = (room, id);
      _pending.remove(key)?.timer.cancel();
      final seconds = widget.clearUndoSeconds;
      if (seconds > 0) {
        // Keep each deadline independent: neither a new clear nor a settings
        // change affects any pending timer. Cap handles as for stored records.
        if (_pending.length >= TaskDismissalStore.maxEntries) {
          _pending.remove(_pending.keys.first)?.timer.cancel();
        }
        if (_pending.isEmpty) _nextUndoNumber = 0;
        _pending[key] = (
          number: ++_nextUndoNumber,
          fromPreview: fromPreview,
          restore: restore,
          timer: Timer(Duration(seconds: seconds), () {
            setState(() {
              _pending.remove(key);
              if (widget.roomKey == room) _prunePreview(room);
            });
          }),
        );
      }
      _syncStore();
    });
  }

  void _undoClear(((String, String), String) key) {
    if (widget.roomKey != key.$1) return;
    final undo = _pending.remove(key);
    if (undo == null) return;
    undo.timer.cancel();
    setState(() {
      undo.restore();
      // Hidden Undo restores the actual marker, not a new observation of it.
      _syncStore(observeSnapshot: !undo.fromPreview);
    });
  }

  bool _canSwipe((String, String) room, String id) =>
      widget.roomKey == room &&
      widget.runs.any((run) => run.id == id && _allowsSwipe(run.status));

  void _dismiss((String, String) room, String id) {
    if (_canSwipe(room, id)) {
      setState(() {
        _store.dismiss(room.$1, room.$2, id);
        _syncStore();
      });
    }
  }

  Iterable<String> _hiddenIds((String, String) room) sync* {
    for (final run in widget.runs) {
      if (run.status.isTerminal && _store.isHidden(room.$1, room.$2, run.id)) {
        yield run.id;
      }
    }
  }

  bool _isPreviewed((String, String) room, String id) =>
      _previewedHiddenIds.contains(id) && _store.isHidden(room.$1, room.$2, id);

  // Pending clear IDs remain eligible for Undo, but are not preview rows.
  bool _hasPreviewedRows((String, String) room) =>
      _hiddenIds(room).any(_previewedHiddenIds.contains);

  void _toggleHidden((String, String) room) {
    if (widget.roomKey != room || !_store.hydrated) return;
    setState(() {
      if (!_hasPreviewedRows(room)) {
        // Only reveal rows already hidden at this tap. A subsequent swipe on
        // a normal row must still take that row out of sight immediately.
        _previewedHiddenIds.addAll(_hiddenIds(room));
      } else {
        _previewedHiddenIds.clear();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final room = widget.roomKey;
    final panel = _buildPanel(context, room);
    final layoutBuilder = widget.layoutBuilder;
    if (layoutBuilder == null) return panel;

    final hidden = room != null && _store.hydrated
        ? _store.hiddenCount(room.$1, room.$2, widget.runs)
        : 0;
    return layoutBuilder(
      context,
      panel,
      room != null && hidden > 0
          ? (
              count: hidden,
              expanded: _hasPreviewedRows(room),
              onPressed: () => _toggleHidden(room),
            )
          : null,
    );
  }

  Widget _buildPanel(BuildContext context, (String, String)? room) {
    if (room == null) return const SizedBox.shrink();

    final minimized = !_expanded.contains(room);
    final activeCount = widget.runs
        .where((run) => !run.status.isTerminal)
        .length;
    final hasActive = activeCount > 0;
    // Until hydration settles, terminal rows stay hidden (no cold flash).
    // Active task disclosure does not depend on hydration.
    final hydrated = _store.hydrated;
    final runs = widget.runs.where((run) {
      if (run.status.isTerminal) {
        return hydrated &&
            (_isPreviewed(room, run.id) ||
                !_store.isDismissed(room.$1, room.$2, run.id));
      }
      return !minimized;
    }).toList();
    final pending = _pending.entries
        .where((entry) => entry.key.$1 == room)
        .toList();
    if (runs.isEmpty && !hasActive && pending.isEmpty) {
      return const SizedBox.shrink();
    }

    return ConstrainedBox(
      key: ValueKey(room),
      constraints: BoxConstraints(
        maxHeight: math.max(
          hasActive ? _ActiveTasksHandle.height : 0,
          math.min(240, MediaQuery.sizeOf(context).height / 3),
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (hasActive)
            _ActiveTasksHandle(
              minimized: minimized,
              count: activeCount,
              disconnected: widget.disconnected,
              onToggle: () => setState(() {
                if (minimized) {
                  _expanded.add(room);
                } else {
                  _expanded.remove(room);
                }
              }),
            ),
          if (runs.isNotEmpty)
            Flexible(
              key: const ValueKey('task-progress-rows'),
              child: ListView.builder(
                primary: false,
                padding: EdgeInsets.zero,
                shrinkWrap: true,
                // Avoid caching offscreen animated rows. Flutter 3.41 lacks
                // scrollCacheExtent; use its equivalent until the App raises its floor.
                // ignore: deprecated_member_use
                cacheExtent: 0,
                itemCount: runs.length,
                findChildIndexCallback: (key) {
                  final index = runs.indexWhere(
                    (run) => ValueKey(run.id) == key,
                  );
                  return index < 0 ? null : index;
                },
                itemBuilder: (context, index) {
                  final run = runs[index];
                  final canClear = _allowsSwipe(run.status);
                  final canHide = canClear && !_isPreviewed(room, run.id);
                  return _TaskRow(
                    key: ValueKey(run.id),
                    run: run,
                    disconnected: widget.disconnected,
                    onHide: canHide ? () => _dismiss(room, run.id) : null,
                    onClear: canClear ? () => _clear(room, run.id) : null,
                  );
                },
              ),
            ),
          if (pending.isNotEmpty)
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final entry in pending)
                    Padding(
                      key: ValueKey(entry.key),
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: ActionChip(
                        visualDensity: VisualDensity.compact,
                        avatar: const Icon(Icons.undo, size: 16),
                        label: Text(
                          pending.length == 1
                              ? AppLocalizations.of(
                                  context,
                                )!.taskProgressUndoClear
                              : AppLocalizations.of(
                                  context,
                                )!.taskProgressUndoClearNumber(
                                  entry.value.number,
                                ),
                        ),
                        onPressed: () => _undoClear(entry.key),
                      ),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _ActiveTasksHandle extends StatefulWidget {
  const _ActiveTasksHandle({
    required this.minimized,
    required this.count,
    required this.disconnected,
    required this.onToggle,
  });

  static const height = 48.0;
  final bool minimized;
  final int count;
  final bool disconnected;
  final VoidCallback onToggle;

  @override
  State<_ActiveTasksHandle> createState() => _ActiveTasksHandleState();
}

class _ActiveTasksHandleState extends State<_ActiveTasksHandle> {
  double _dragY = 0;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final minimized = widget.minimized;
    return GestureDetector(
      // Only the handle participates in vertical drags, not the task list.
      behavior: HitTestBehavior.opaque,
      excludeFromSemantics: true,
      onVerticalDragStart: (_) => _dragY = 0,
      onVerticalDragUpdate: (details) => _dragY += details.delta.dy,
      onVerticalDragEnd: (_) {
        if ((!minimized && _dragY <= -24) || (minimized && _dragY >= 24)) {
          widget.onToggle();
        }
      },
      child: Semantics(
        button: true,
        expanded: !minimized,
        hint: minimized
            ? l10n.taskProgressShowActive
            : l10n.taskProgressMinimizeActive,
        child: InkWell(
          onTap: widget.onToggle,
          child: SizedBox(
            height: _ActiveTasksHandle.height,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Flexible(
                    child: Text(
                      widget.disconnected
                          ? l10n.taskProgressActiveDisconnected(widget.count)
                          : l10n.taskProgressActiveSummary(widget.count),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  Icon(
                    minimized
                        ? Icons.keyboard_arrow_down
                        : Icons.keyboard_arrow_up,
                    color: context.colors.muted,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// Rejected runs are terminal for display and the existing 24h auto-hide,
// but only success, failure and cancellation have manual swipe actions.
bool _allowsSwipe(TaskProgressStatus status) => switch (status) {
  TaskProgressStatus.complete ||
  TaskProgressStatus.failed ||
  TaskProgressStatus.stopped => true,
  _ => false,
};

class _TaskRow extends StatelessWidget {
  const _TaskRow({
    super.key,
    required this.run,
    required this.disconnected,
    required this.onHide,
    required this.onClear,
  });

  final TaskProgressRun run;
  final bool disconnected;
  final VoidCallback? onHide;
  final VoidCallback? onClear;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final status = run.status;
    final frozen = disconnected && !status.isTerminal;
    final hide = onHide;
    final clear = onClear;
    final row = ExpansionTile(
      dense: true,
      title: Semantics(
        customSemanticsActions: hide == null && clear == null
            ? null
            : {
                CustomSemanticsAction(label: l10n.taskProgressDismiss): ?hide,
                CustomSemanticsAction(label: l10n.taskProgressClearAction):
                    ?clear,
              },
        child: Text(l10n.taskProgressTask),
      ),
      subtitle: !frozen && status == TaskProgressStatus.failed
          ? Text(l10n.taskProgressFailed)
          : null,
      trailing: SizedBox(
        width: 32,
        child: Center(
          widthFactor: 1,
          heightFactor: 1,
          child: Semantics(
            label: frozen
                ? l10n.taskProgressDisconnected
                : _statusLabel(l10n, status),
            excludeSemantics: true,
            child: _StatusMark(status: status, disconnected: frozen),
          ),
        ),
      ),
      childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      expandedCrossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (frozen)
          Text(l10n.taskProgressLastKnown(_statusLabel(l10n, status)))
        else if (status != TaskProgressStatus.failed)
          Text(_statusLabel(l10n, status)),
        for (final stage in run.stages)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ExcludeSemantics(
                child: SizedBox(
                  width: 24,
                  child: Text(_stageMark(stage.status)),
                ),
              ),
              Expanded(
                child: Text(switch (stage.number) {
                  final number? => l10n.taskProgressStage(
                    number,
                    _statusLabel(l10n, stage.status),
                  ),
                  null => _statusLabel(l10n, stage.status),
                }),
              ),
            ],
          ),
      ],
    );
    if (clear == null) return row;
    return _TerminalSwipe(onHide: hide, onClear: clear, child: row);
  }
}

class _TerminalSwipe extends StatefulWidget {
  const _TerminalSwipe({
    required this.onHide,
    required this.onClear,
    required this.child,
  });

  final VoidCallback? onHide;
  final VoidCallback onClear;
  final Widget child;

  @override
  State<_TerminalSwipe> createState() => _TerminalSwipeState();
}

class _TerminalSwipeState extends State<_TerminalSwipe> {
  static const _threshold = 0.4;
  static const _minimumEdge = 24.0;
  double _distance = 0;

  double get _offset =>
      widget.onHide == null ? math.max(0, _distance) : _distance;

  void _reset() => setState(() => _distance = 0);

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final colors = Theme.of(context).colorScheme;
    final insets = MediaQuery.systemGestureInsetsOf(context);
    final clearing = _offset > 0;
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        return RawGestureDetector(
          behavior: HitTestBehavior.opaque,
          gestures: {
            _InsetHorizontalDrag:
                GestureRecognizerFactoryWithHandlers<_InsetHorizontalDrag>(
                  _InsetHorizontalDrag.new,
                  (drag) => drag
                    ..interiorStart = math.max(_minimumEdge, insets.left)
                    ..interiorEnd = width - math.max(_minimumEdge, insets.right)
                    ..dragStartBehavior = DragStartBehavior.down
                    ..onUpdate = (details) {
                      setState(() {
                        _distance = (_distance + details.delta.dx).clamp(
                          -width,
                          width,
                        );
                      });
                    }
                    ..onCancel = _reset
                    ..onEnd = (_) {
                      final distance = _offset;
                      _reset();
                      // Require distance at release, not velocity or peak travel.
                      // Signed x is physical and never changes with reading order.
                      if (distance >= width * _threshold) {
                        widget.onClear();
                      } else if (distance <= -width * _threshold) {
                        widget.onHide?.call();
                      }
                    },
                ),
          },
          child: ClipRect(
            child: Stack(
              children: [
                if (_offset != 0)
                  Positioned(
                    left: clearing ? 0 : null,
                    right: clearing ? null : 0,
                    top: 0,
                    bottom: 0,
                    width: _offset.abs(),
                    child: ExcludeSemantics(
                      child: ColoredBox(
                        color: clearing
                            ? colors.errorContainer
                            : colors.secondaryContainer,
                        child: ClipRect(
                          child: OverflowBox(
                            alignment: clearing
                                ? Alignment.centerLeft
                                : Alignment.centerRight,
                            minWidth: 0,
                            maxWidth: width,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                              ),
                              child: Text(
                                clearing
                                    ? l10n.taskProgressSwipeClear
                                    : l10n.taskProgressSwipeHide,
                                maxLines: 1,
                                style: TextStyle(
                                  color: clearing
                                      ? colors.onErrorContainer
                                      : colors.onSecondaryContainer,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                Transform.translate(
                  offset: Offset(_offset, 0),
                  child: widget.child,
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Edge-originating drags never join the horizontal arena, leaving system
/// back gestures (and ordinary taps on the tile) alone.
class _InsetHorizontalDrag extends HorizontalDragGestureRecognizer {
  double interiorStart = 0;
  double interiorEnd = 0;

  @override
  bool isPointerAllowed(PointerEvent event) {
    final x = event.localPosition.dx;
    return x >= interiorStart &&
        x <= interiorEnd &&
        super.isPointerAllowed(event);
  }
}

String _statusLabel(AppLocalizations l10n, TaskProgressStatus status) =>
    switch (status) {
      TaskProgressStatus.queued => l10n.taskProgressQueued,
      TaskProgressStatus.running => l10n.taskProgressRunning,
      TaskProgressStatus.complete => l10n.taskProgressComplete,
      TaskProgressStatus.failed => l10n.taskProgressFailed,
      TaskProgressStatus.paused => l10n.taskProgressPaused,
      TaskProgressStatus.stopped => l10n.taskProgressStopped,
      TaskProgressStatus.rejected => l10n.taskProgressRejected,
      TaskProgressStatus.unknown => l10n.taskProgressUnknown,
    };

String _stageMark(TaskProgressStatus status) => switch (status) {
  TaskProgressStatus.complete => '●',
  TaskProgressStatus.running => '◉',
  TaskProgressStatus.queued => '○',
  TaskProgressStatus.failed => '×',
  _ => '–',
};

class _StatusMark extends StatelessWidget {
  const _StatusMark({required this.status, required this.disconnected});

  final TaskProgressStatus status;
  final bool disconnected;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    const size = 18.0;
    if (disconnected) {
      return Icon(Icons.link_off, size: size, color: colors.muted);
    }
    return switch (status) {
      TaskProgressStatus.running => _BrailleSpinner(color: colors.accent),
      TaskProgressStatus.paused => _braille('⠸', colors.warning),
      TaskProgressStatus.complete => Icon(
        Icons.check_circle,
        size: size,
        color: colors.success,
      ),
      TaskProgressStatus.failed => Icon(
        Icons.close,
        size: size,
        color: colors.error,
      ),
      TaskProgressStatus.stopped => Icon(
        Icons.stop_circle_outlined,
        size: size,
        color: colors.muted,
      ),
      TaskProgressStatus.rejected => Icon(
        Icons.block,
        size: size,
        color: colors.error,
      ),
      TaskProgressStatus.queued => Icon(
        Icons.schedule,
        size: size,
        color: colors.muted,
      ),
      TaskProgressStatus.unknown => Icon(
        Icons.help_outline,
        size: size,
        color: colors.muted,
      ),
    };
  }
}

Widget _braille(String frame, Color color) => Text(
  frame,
  style: TextStyle(color: color, fontSize: 18, height: 1),
  textScaler: TextScaler.noScaling, // A fixed-size status icon, not body text.
);

class _BrailleSpinner extends StatefulWidget {
  const _BrailleSpinner({required this.color});

  final Color color;

  @override
  State<_BrailleSpinner> createState() => _BrailleSpinnerState();
}

class _BrailleSpinnerState extends State<_BrailleSpinner>
    with SingleTickerProviderStateMixin {
  static const _frames = ['⠦', '⠧', '⠇', '⠏', '⠋', '⠙', '⠹', '⠼', '⠴'];
  static const _reducedMotionFrame = '⠿';
  late final _controller = AnimationController(
    vsync: this,
    duration: Duration(milliseconds: 80 * _frames.length),
  )..addListener(_onTick);
  final _frame = ValueNotifier(0);
  late final AppLifecycleListener _lifecycle;
  bool _resumed = false;
  bool _canAnimate = false;

  @override
  void initState() {
    super.initState();
    final state = WidgetsBinding.instance.lifecycleState;
    _resumed = state == null || state == AppLifecycleState.resumed;
    _lifecycle = AppLifecycleListener(
      onStateChange: (state) {
        _resumed = state == AppLifecycleState.resumed;
        _updateTicker();
      },
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _canAnimate =
        !MediaQuery.disableAnimationsOf(context) &&
        TickerMode.valuesOf(context).enabled;
    _updateTicker();
  }

  void _updateTicker() {
    if (_canAnimate && _resumed) {
      if (!_controller.isAnimating) _controller.repeat();
    } else {
      _controller.stop();
    }
  }

  void _onTick() {
    // Only the glyph changes, and only when entering a different frame.
    _frame.value =
        (_controller.value * _frames.length).floor() % _frames.length;
  }

  @override
  Widget build(BuildContext context) => MediaQuery.disableAnimationsOf(context)
      ? _braille(_reducedMotionFrame, widget.color)
      : ValueListenableBuilder<int>(
          valueListenable: _frame,
          builder: (context, index, _) =>
              _braille(_frames[index], widget.color),
        );

  @override
  void dispose() {
    _lifecycle.dispose();
    _controller.dispose();
    _frame.dispose();
    super.dispose();
  }
}
