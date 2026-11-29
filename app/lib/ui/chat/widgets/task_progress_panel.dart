import 'dart:math' as math;

import 'package:app/l10n/app_localizations.dart';
import 'package:app/protocol/protocol.dart';
import 'package:app/ui/core/themes/themes.dart';
import 'package:flutter/material.dart';

class TaskProgressPanel extends StatelessWidget {
  const TaskProgressPanel({
    super.key,
    required this.runs,
    required this.disconnected,
  });

  final List<TaskProgressRun> runs;
  final bool disconnected;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: BoxConstraints(
      maxHeight: math.min(240, MediaQuery.sizeOf(context).height / 3),
    ),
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
        return _TaskRow(
          key: ValueKey(run.id),
          run: run,
          disconnected: disconnected,
        );
      },
    ),
  );
}

class _TaskRow extends StatelessWidget {
  const _TaskRow({super.key, required this.run, required this.disconnected});

  final TaskProgressRun run;
  final bool disconnected;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final status = run.status;
    final frozen = disconnected && !status.isTerminal;
    return ExpansionTile(
      dense: true,
      title: Text(l10n.taskProgressTask),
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
