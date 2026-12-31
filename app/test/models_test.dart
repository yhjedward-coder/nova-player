import 'package:flutter_test/flutter_test.dart';
import 'package:nova_player/src/models.dart';

void main() {
  group('titleOfUri', () {
    test('local windows path', () {
      expect(titleOfUri(r'D:\Movies\星际穿越.mkv'), '星际穿越.mkv');
    });
    test('network url with query', () {
      expect(titleOfUri('https://example.com/a/b%20c.mp4?token=1'), 'b c.mp4');
    });
    test('trailing slash', () {
      expect(titleOfUri('/home/user/Videos/'), 'Videos');
    });
  });

  group('formatDuration', () {
    test('under an hour', () {
      expect(formatDuration(const Duration(minutes: 12, seconds: 34)), '12:34');
    });
    test('over an hour', () {
      expect(
        formatDuration(const Duration(hours: 1, minutes: 2, seconds: 3)),
        '1:02:03',
      );
    });
  });

  group('media detection', () {
    test('extensions and network', () {
      expect(isMediaUri('/a/b.MKV'), isTrue);
      expect(isMediaUri('https://x/live.m3u8'), isTrue);
      expect(isMediaUri('/a/readme.txt'), isFalse);
      expect(isNetworkUri('smb://nas/share/a.mkv'), isTrue);
    });
  });

  group('rate bounds', () {
    test('clamp to 0.1..10', () {
      expect(clampRate(12), 10);
      expect(clampRate(0.01), 0.1);
      expect(clampRate(1.5), 1.5);
    });
  });

  group('pickSameNameSubtitle', () {
    test('exact stem wins', () {
      expect(
        pickSameNameSubtitle('/v/movie.mkv', [
          '/v/movie.zh.srt',
          '/v/movie.srt',
        ]),
        '/v/movie.srt',
      );
    });
    test('chinese suffix beats english, ass beats srt', () {
      expect(
        pickSameNameSubtitle('/v/movie.mkv', [
          '/v/movie.en.srt',
          '/v/movie.zh.srt',
        ]),
        '/v/movie.zh.srt',
      );
      expect(
        pickSameNameSubtitle('/v/movie.mkv', [
          '/v/movie.zh.srt',
          '/v/movie.zh.ass',
        ]),
        '/v/movie.zh.ass',
      );
    });
    test('underscore/dash suffix and case-insensitive stem', () {
      expect(
        pickSameNameSubtitle(r'D:\Movies\Movie.MKV', [
          r'D:\Movies\movie_chs.srt',
        ]),
        r'D:\Movies\movie_chs.srt',
      );
      expect(
        pickSameNameSubtitle('/v/movie.mkv', ['/v/movie-中文.srt']),
        '/v/movie-中文.srt',
      );
    });
    test('no match returns null', () {
      expect(
        pickSameNameSubtitle('/v/movie.mkv', ['/v/other.srt', '/v/movie.txt']),
        isNull,
      );
      expect(pickSameNameSubtitle('/v/movie.mkv', const []), isNull);
    });
  });

  group('HistoryEntry', () {
    test('finished detection and json roundtrip', () {
      const entry = HistoryEntry(
        uri: '/a/b.mkv',
        title: 'b.mkv',
        positionMs: 99000,
        durationMs: 100000,
        updatedAtMs: 1,
      );
      expect(entry.isFinished, isTrue);
      final restored = HistoryEntry.fromJson(entry.toJson());
      expect(restored?.uri, entry.uri);
      expect(restored?.positionMs, entry.positionMs);
    });
  });
}
