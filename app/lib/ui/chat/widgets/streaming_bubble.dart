import 'package:app/domain/session_state.dart';
import 'package:app/ui/chat/widgets/agent_markdown.dart';
import 'package:app/ui/chat/widgets/thinking_card.dart';
import 'package:material_ui/material_ui.dart';

/// Renders the original live thinking and Markdown without a status frame.
class StreamingBubble extends StatelessWidget {
  final StreamingMessage? streaming;
  final bool isWorking;

  const StreamingBubble(this.streaming, {super.key, required this.isWorking});

  @override
  Widget build(BuildContext context) {
    final text = streaming?.buffer ?? '';
    final thinking = streaming?.thinking ?? '';
    return SizedBox(
      width: double.infinity,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (thinking.isNotEmpty) ThinkingCard(thinking, live: isWorking),
          if (text.isNotEmpty) AgentMarkdown(text),
        ],
      ),
    );
  }
}
