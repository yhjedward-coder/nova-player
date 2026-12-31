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

/// Playback rate bounds (v0.2 raised the cap from 6x to 10x).
const double kMinRate = 0.1;
const double kMaxRate = 10.0;

double clampRate(double rate) => rate.clamp(kMinRate, kMaxRate).toDouble();

/// Video-only extensions (same-name subtitle auto-load applies to these).
const Set<String> kVideoExtensions = {
  'mp4',
  'mkv',
  'avi',
  'mov',
  'wmv',
  'flv',
  'webm',
  'm4v',
  'ts',
  'm2ts',
  'mts',
  'mpg',
  'mpeg',
  'rmvb',
  'rm',
  '3gp',
  'ogv',
  'vob',
  'iso',
};

bool isVideoUri(String uri) => kVideoExtensions.contains(extensionOf(uri));

String _stemOf(String uri) {
  final name = titleOfUri(uri);
  final dot = name.lastIndexOf('.');
  return dot > 0 ? name.substring(0, dot) : name;
}

/// Pick the best same-name external subtitle for [mediaUri] among
/// [candidates] (file names or paths from the same folder).
///
/// Matches `movie.srt`, `movie.zh.srt`, `movie_chs.ass`, `movie-中文.srt`
/// etc. Exact stem beats language-suffixed; Chinese suffixes beat others;
/// ASS beats SRT beats VTT. Returns null when nothing matches.
String? pickSameNameSubtitle(String mediaUri, Iterable<String> candidates) {
  final mediaStem = _stemOf(mediaUri).toLowerCase();
  if (mediaStem.isEmpty) return null;
  const formatRank = {
    'ass': 5,
    'ssa': 5,
    'srt': 4,
    'vtt': 3,
    'smi': 2,
    'sub': 1,
    'idx': 0,
  };
  const chineseHints = [
    'zh',
    'chi',
    'chs',
    'cht',
    'cn',
    'sc',
    'tc',
    '中文',
    '简体',
    '繁体',
    '简中',
    '繁中',
  ];
  String? best;
  var bestScore = -1;
  for (final candidate in candidates) {
    final ext = extensionOf(candidate);
    if (!kSubtitleExtensions.contains(ext)) continue;
    final stem = _stemOf(candidate).toLowerCase();
    int score;
    if (stem == mediaStem) {
      score = 100;
    } else if (stem.startsWith('$mediaStem.') ||
        stem.startsWith('${mediaStem}_') ||
        stem.startsWith('$mediaStem-')) {
      final suffix = stem.substring(mediaStem.length + 1);
      score = 60;
      if (chineseHints.any(suffix.contains)) {
        score += 30;
      } else if (suffix.contains('en') || suffix.contains('eng')) {
        score += 10;
      }
    } else {
      continue;
    }
    score += formatRank[ext] ?? 0;
    final better =
        score > bestScore ||
        (score == bestScore &&
            best != null &&
            (candidate.length < best.length ||
                (candidate.length == best.length &&
                    candidate.compareTo(best) < 0)));
    if (better) {
      best = candidate;
      bestScore = score;
    }
  }
  return best;
}

/// Subtitle style defaults / bounds (persisted in the store).
const double kSubFontSizeDefault = 32;
const double kSubFontSizeMin = 16;
const double kSubFontSizeMax = 64;
const double kSubOutlineDefault = 1.5;
const double kSubOutlineMax = 4;
const double kSubBottomDefault = 24;
const double kSubBottomMax = 240;
const int kSubColorDefault = 0xFFFFFFFF;

/// Selectable subtitle colours: (display name, ARGB value).
const List<(String, int)> kSubtitleColors = [
  ('白色', 0xFFFFFFFF),
  ('黄色', 0xFFFFFF00),
  ('青色', 0xFF00FFFF),
  ('绿色', 0xFF7CFC00),
  ('粉色', 0xFFFFC0CB),
];
