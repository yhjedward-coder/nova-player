import 'dart:io';

import 'models.dart';

/// Look in the media file's own folder for a same-name subtitle file
/// (movie.mkv -> movie.srt / movie.zh.ass / ...). Returns its path.
Future<String?> findSameNameSubtitle(String mediaPath) async {
  try {
    final file = File(mediaPath);
    final dir = file.parent;
    if (!await dir.exists()) return null;
    final names = <String>[];
    await for (final entity in dir.list(followLinks: false)) {
      if (entity is File &&
          kSubtitleExtensions.contains(extensionOf(entity.path))) {
        names.add(entity.path);
      }
    }
    return pickSameNameSubtitle(mediaPath, names);
  } catch (_) {
    // Unreadable folder (permissions etc.): auto-load just does not happen.
    return null;
  }
}
