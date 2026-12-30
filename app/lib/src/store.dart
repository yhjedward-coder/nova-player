import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'models.dart';

/// Local persistence: history + resume positions + player preferences.
/// Everything stays on-device; there is no account and no paywall.
class NovaStore {
  NovaStore(this._prefs);

  final SharedPreferences _prefs;

  static const _kHistory = 'history_v1';
  static const _kVolume = 'volume';
  static const _kRate = 'rate';
  static const _kHwdec = 'hwdec';
  static const int _maxHistory = 200;

  static Future<NovaStore> load() async =>
      NovaStore(await SharedPreferences.getInstance());

  List<HistoryEntry> get history {
    final raw = _prefs.getStringList(_kHistory) ?? const [];
    final entries = <HistoryEntry>[];
    for (final line in raw) {
      try {
        final decoded = jsonDecode(line);
        if (decoded is Map<String, Object?>) {
          final entry = HistoryEntry.fromJson(decoded);
          if (entry != null) entries.add(entry);
        }
      } catch (_) {
        // Skip corrupted rows instead of losing the whole history.
      }
    }
    entries.sort((a, b) => b.updatedAtMs.compareTo(a.updatedAtMs));
    return entries;
  }

  HistoryEntry? entryFor(String uri) {
    for (final e in history) {
      if (e.uri == uri) return e;
    }
    return null;
  }

  Future<void> saveProgress({
    required String uri,
    required Duration position,
    required Duration duration,
  }) async {
    if (uri.isEmpty || duration <= Duration.zero) return;
    final entries = history.where((e) => e.uri != uri).toList();
    entries.insert(
      0,
      HistoryEntry(
        uri: uri,
        title: titleOfUri(uri),
        positionMs: position.inMilliseconds,
        durationMs: duration.inMilliseconds,
        updatedAtMs: DateTime.now().millisecondsSinceEpoch,
      ),
    );
    final trimmed = entries.take(_maxHistory);
    await _prefs.setStringList(
      _kHistory,
      trimmed.map((e) => jsonEncode(e.toJson())).toList(),
    );
  }

  Future<void> removeHistory(String uri) async {
    final entries = history.where((e) => e.uri != uri);
    await _prefs.setStringList(
      _kHistory,
      entries.map((e) => jsonEncode(e.toJson())).toList(),
    );
  }

  Future<void> clearHistory() => _prefs.remove(_kHistory);

  double get volume => _prefs.getDouble(_kVolume) ?? 80;
  Future<void> setVolume(double v) => _prefs.setDouble(_kVolume, v);

  double get rate => _prefs.getDouble(_kRate) ?? 1;
  Future<void> setRate(double v) => _prefs.setDouble(_kRate, v);

  /// Hardware decoding on/off (applied to libmpv `hwdec`).
  bool get hwdec => _prefs.getBool(_kHwdec) ?? true;
  Future<void> setHwdec(bool v) => _prefs.setBool(_kHwdec, v);
}
