import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// flutter_test's [find.byTooltip] is typed against the Flutter SDK's
/// Tooltip class. Since the material_ui migration the widgets in the tree
/// are material_ui's own Tooltip, so the SDK matcher never matches. Use
/// this finder for material_ui tooltips.
Finder muiTooltip(String message) => find.byWidgetPredicate(
  (widget) => widget is Tooltip && widget.message == message,
);
