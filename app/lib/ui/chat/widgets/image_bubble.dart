import 'dart:convert';
import 'dart:typed_data';

import 'package:app/data/images/gallery_service.dart';
import 'package:app/domain/session_state.dart';
import 'package:app/l10n/app_localizations.dart';
import 'package:app/ui/core/themes/themes.dart';
import 'package:material_ui/material_ui.dart';

/// A compact link to an attached image. Decode only when the user opens it.
class ImageBubble extends StatelessWidget {
  const ImageBubble({
    super.key,
    required this.image,
    this.caption = '',
    this.isFailed = false,
  });

  final MessageImage image;
  final String caption;
  final bool isFailed;

  @override
  Widget build(BuildContext context) {
    final caption = this.caption.trim();
    final colors = context.colors;
    final label =
        MessageImage.safeFilename(image.filename) ??
        AppLocalizations.of(context)!.chatImageLabel;
    return Material(
      color: colors.userBubble,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: isFailed ? BorderSide(color: colors.error) : BorderSide.none,
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Semantics(
            button: true,
            child: InkWell(
              onTap: () => _openPreview(context, label),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 13,
                  vertical: 8,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.image_outlined, color: colors.text, size: 18),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: context.typo.sansBody.copyWith(
                          color: colors.text,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (caption.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(13, 0, 13, 10),
              child: Text(
                caption,
                style: context.typo.sansBody.copyWith(color: colors.text),
              ),
            ),
        ],
      ),
    );
  }

  void _openPreview(BuildContext context, String label) {
    Uint8List? bytes;
    try {
      bytes = base64Decode(image.data);
    } on FormatException {
      // The preview shows the same placeholder as a codec failure.
    }
    final data = bytes;
    final gallery = GalleryService();
    Future<void> save() async {
      if (data == null || data.isEmpty) return;
      final messenger = ScaffoldMessenger.of(context);
      final l10n2 = AppLocalizations.of(context)!;
      final ok = await gallery.saveImage(
        data,
        MessageImage.safeFilename(image.filename) ?? 'remote-pi-image.png',
      );
      messenger.showSnackBar(
        SnackBar(
          content: Text(ok ? l10n2.savedToGallery : l10n2.saveFailed),
          duration: const Duration(seconds: 2),
        ),
      );
    }
    showDialog<void>(
      context: context,
      useSafeArea: false,
      builder: (context) {
        final l10n = AppLocalizations.of(context)!;
        final broken = Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.broken_image_outlined, size: 32),
              const SizedBox(height: 8),
              Text(l10n.attachmentLoadFailed),
            ],
          ),
        );
        return Dialog.fullscreen(
          child: Scaffold(
            appBar: AppBar(
              leading: IconButton(
                tooltip: l10n.closeLabel,
                icon: const Icon(Icons.close),
                onPressed: () => Navigator.of(context).pop(),
              ),
              title: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
              actions: [
                if (data != null && data.isNotEmpty)
                  IconButton(
                    tooltip: AppLocalizations.of(context)!.saveImage,
                    icon: const Icon(Icons.download_outlined),
                    onPressed: save,
                  ),
              ],
            ),
            body: SafeArea(
              top: false,
              child: data == null || data.isEmpty
                  ? broken
                  : InteractiveViewer(
                      maxScale: 4,
                      child: SizedBox.expand(
                        child: Image.memory(
                          data,
                          fit: BoxFit.contain,
                          excludeFromSemantics: true,
                          errorBuilder: (_, _, _) => broken,
                        ),
                      ),
                    ),
            ),
          ),
        );
      },
    );
  }
}
