// Live content keeps its original Markdown and thinking, with no progress row.

import 'package:app/domain/session_state.dart';
import 'package:app/ui/chat/widgets/agent_markdown.dart';
import 'package:app/ui/chat/widgets/streaming_bubble.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Future<void> pump(WidgetTester tester, StreamingMessage m) {
    return tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: StreamingBubble(m, isWorking: true),
          ),
        ),
      ),
    );
  }

  testWidgets('Plan 101: an empty buffer paints nothing', (tester) async {
    await pump(tester, const StreamingMessage(inReplyTo: 'x'));
    expect(find.byKey(const Key('streaming-cursor')), findsNothing);
    expect(find.byType(Text), findsNothing);
    expect(tester.getSize(find.byType(StreamingBubble)).height, 0);
  });

  testWidgets('Plan 101: the streaming row is only the original Markdown', (
    tester,
  ) async {
    const reply = '**first**\n\nsecond';
    await pump(tester, const StreamingMessage(inReplyTo: 'x', buffer: reply));
    expect(find.byKey(const Key('streaming-cursor')), findsNothing);
    final markdown = find.byType(AgentMarkdown);
    expect(tester.widget<AgentMarkdown>(markdown).data, reply);
    final row = tester.getRect(find.byType(StreamingBubble));
    final content = tester.getRect(markdown);
    expect(content.topLeft, row.topLeft);
    expect(content.bottom, row.bottom);
  });
}
