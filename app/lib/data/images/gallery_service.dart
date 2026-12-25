import 'dart:typed_data';

import 'package:flutter/services.dart';

/// Item 5 — persists a chat image into the system gallery
/// (Pictures/RemotePi) through the `remotepi/gallery` platform channel.
/// Returns false when the platform doesn't implement the channel or the
/// insert fails; callers show a localized failure toast.
class GalleryService {
  static const _ch = MethodChannel('remotepi/gallery');

  const GalleryService();

  Future<bool> saveImage(Uint8List bytes, String filename) async {
    try {
      final ok = await _ch.invokeMethod<bool>('saveImage', {
        'bytes': bytes,
        'filename': filename,
      });
      return ok ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }
}
