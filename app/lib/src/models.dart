// Pure-Dart helpers shared by every platform. No platform imports here,
// so this file is unit-testable and web-safe.

/// Extensions treated as playable media when scanning / picking files.
const Set<String> kMediaExtensions = {
  // video
  'mp4', 'mkv', 'avi', 'mov', 'wmv', 'flv', 'webm', 'm4v', 'ts', 'm2ts',
  'mts', 'mpg', 'mpeg', 'rmvb', 'rm', '3gp', 'ogv', 'vob', 'iso', 'swf',
  // audio
  'mp3', 'flac', 'wav', 'aac', 'ogg', 'oga', 'opus', 'm4a', 'wma', 'ape',
  'ac3', 'dts', 'aiff', 'alac',
};

const Set<String> kSubtitleExtensions = {
  'srt',
  'ass',
  'ssa',
  'sub',
  'vtt',
  'smi',
  'idx',
};

bool isNetworkUri(String uri) {
  final lower = uri.toLowerCase();
  return lower.startsWith('http://') ||
      lower.startsWith('https://') ||
      lower.startsWith('rtmp://') ||
      lower.startsWith('rtsp://') ||
      lower.startsWith('udp://') ||
      lower.startsWith('ftp://') ||
      lower.startsWith('smb://') ||
      lower.startsWith('webdav://') ||
      lower.startsWith('webdavs://');
}

/// Display title for a media URI: last path segment, URL-decoded.
String titleOfUri(String uri) {
  var s = uri.trim();
  if (s.isEmpty) return '未命名';
  // Strip query / fragment for network URLs.
  final q = s.indexOf('?');
  if (q > 0) s = s.substring(0, q);
  s = s.replaceAll('\\', '/');
  while (s.endsWith('/')) {
    s = s.substring(0, s.length - 1);
  }
  final slash = s.lastIndexOf('/');
  var name = slash >= 0 ? s.substring(slash + 1) : s;
  try {
    name = Uri.decodeComponent(name);
  } catch (_) {
    // Keep raw name if it is not valid percent-encoding.
  }
  return name.isEmpty ? uri : name;
}

String extensionOf(String uri) {
  final name = titleOfUri(uri);
  final dot = name.lastIndexOf('.');
  if (dot < 0 || dot == name.length - 1) return '';
  return name.substring(dot + 1).toLowerCase();
}

bool isMediaUri(String uri) =>
    isNetworkUri(uri) || kMediaExtensions.contains(extensionOf(uri));

/// 1:02:03 / 12:34 formatting for the seek bar.
String formatDuration(Duration d) {
  if (d.isNegative) d = Duration.zero;
  final h = d.inHours;
  final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
  final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
  return h > 0 ? '$h:$m:$s' : '$m:$s';
}

/// One history entry: what was played, where it stopped, when.
class HistoryEntry {
  const HistoryEntry({
    required this.uri,
    required this.title,
    required this.positionMs,
    required this.durationMs,
    required this.updatedAtMs,
  });

  final String uri;
  final String title;
  final int positionMs;
  final int durationMs;
  final int updatedAtMs;

  double get progress =>
      durationMs <= 0 ? 0 : (positionMs / durationMs).clamp(0.0, 1.0);

  /// Finished (or nearly) items restart from the beginning.
  bool get isFinished => durationMs > 0 && progress > 0.95;

  Map<String, Object?> toJson() => {
    'uri': uri,
    'title': title,
    'positionMs': positionMs,
    'durationMs': durationMs,
    'updatedAtMs': updatedAtMs,
  };

  static HistoryEntry? fromJson(Map<String, Object?> json) {
    final uri = json['uri'];
    if (uri is! String || uri.isEmpty) return null;
    return HistoryEntry(
      uri: uri,
      title: (json['title'] as String?) ?? titleOfUri(uri),
      positionMs: (json['positionMs'] as num?)?.toInt() ?? 0,
      durationMs: (json['durationMs'] as num?)?.toInt() ?? 0,
      updatedAtMs: (json['updatedAtMs'] as num?)?.toInt() ?? 0,
    );
  }
}
