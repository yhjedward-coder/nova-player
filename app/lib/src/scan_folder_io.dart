import 'dart:io';

import 'models.dart';

/// Recursively collect playable files under [dir] (bounded, sorted).
Future<List<String>> scanFolderForMedia(String dir) async {
  final root = Directory(dir);
  if (!await root.exists()) return const [];
  final found = <String>[];
  await for (final entity in root.list(recursive: true, followLinks: false)) {
    if (entity is File && kMediaExtensions.contains(extensionOf(entity.path))) {
      found.add(entity.path);
      if (found.length >= 2000) break;
    }
  }
  found.sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
  return found;
}
