import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import 'fullscreen.dart' as fs;
import 'models.dart';
import 'mpv.dart';
import 'scan_folder.dart';
import 'subtitle_autoload.dart';
import 'store.dart';

class PlayerPage extends StatefulWidget {
  const PlayerPage({super.key, required this.store});

  final NovaStore store;

  @override
  State<PlayerPage> createState() => _PlayerPageState();
}

class _PlayerPageState extends State<PlayerPage> {
  late final Player _player = Player(
    configuration: const PlayerConfiguration(
      // Larger demuxer cache than the 32 MB default: network streams
      // (especially HLS with small segments) stutter far less.
      bufferSize: 128 * 1024 * 1024,
    ),
  );
  late final VideoController _controller = VideoController(_player);
  final List<StreamSubscription<Object?>> _subs = [];
  final FocusNode _focus = FocusNode();

  bool _controlsVisible = true;
  bool _fullscreen = false;
  bool _muted = false;
  double _volumeBeforeMute = 80;
  BoxFit _fit = BoxFit.contain;
  int _rotate = 0;
  double? _abA;
  double? _abB;
  late double _subDelay = _store.subDelay;
  late double _audioDelay = _store.audioDelay;
  late double _subFontSize = _store.subFontSize;
  late int _subColor = _store.subColor;
  late double _subOutline = _store.subOutline;
  late double _subBottom = _store.subBottom;
  final Set<String> _subtitleAutoTried = {};
  final Set<String> _resumeApplied = {};
  Timer? _hideTimer;
  Timer? _saveTimer;
  DateTime _lastErrorAt = DateTime.fromMillisecondsSinceEpoch(0);
  int _networkRetries = 0;
  DateTime _lastRetryAt = DateTime.fromMillisecondsSinceEpoch(0);

  NovaStore get _store => widget.store;
  String? get _currentUri {
    final playlist = _player.state.playlist;
    if (playlist.medias.isEmpty) return null;
    final index = playlist.index.clamp(0, playlist.medias.length - 1);
    return playlist.medias[index].uri;
  }

  @override
  void initState() {
    super.initState();
    _player.setVolume(_store.volume);
    _player.setRate(_store.rate);
    _applyHwdec();
    _applyNetworkTuning();
    _applyDelays();
    _applySubtitleStyleMpv();
    _subs.add(_player.stream.error.listen(_onError));
    _subs.add(
      _player.stream.duration.listen((_) {
        _maybeResume();
      }),
    );
    _subs.add(
      _player.stream.playlist.listen((_) {
        if (mounted) setState(() {});
        _maybeResume();
        _maybeAutoLoadSubtitle();
      }),
    );
    _saveTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (_player.state.playing) _saveProgress();
    });
  }

  @override
  void dispose() {
    _saveProgress();
    _hideTimer?.cancel();
    _saveTimer?.cancel();
    for (final sub in _subs) {
      sub.cancel();
    }
    _focus.dispose();
    _player.dispose();
    super.dispose();
  }

  void _onError(String message) {
    // Network streams (HLS etc.) often drop mid-playback with errors like
    // "tcp: ffurl_read returned ...". Recover by reopening the same URI
    // at the saved position instead of leaving the user on a dead player.
    final uri = _currentUri;
    final isNetwork = uri != null && uri.contains('://');
    final now = DateTime.now();
    if (now.difference(_lastRetryAt) > const Duration(minutes: 5)) {
      _networkRetries = 0;
    }
    if (isNetwork &&
        _networkRetries < 5 &&
        now.difference(_lastRetryAt) > const Duration(seconds: 5)) {
      _networkRetries++;
      _lastRetryAt = now;
      _saveProgress();
      _resumeApplied.remove(uri);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('网络中断，正在重连（第 $_networkRetries 次）…')),
        );
      }
      final playlist = _player.state.playlist;
      final uris = playlist.medias.map((m) => m.uri).toList();
      final index = playlist.index.clamp(0, uris.length - 1);
      Future.delayed(const Duration(seconds: 2), () async {
        if (!mounted) return;
        try {
          await _player.open(
            Playlist(uris.map(Media.new).toList(), index: index),
          );
        } catch (_) {
          // Next error event will retry again or surface to the user.
        }
      });
      return;
    }
    if (now.difference(_lastErrorAt) < const Duration(seconds: 3)) return;
    _lastErrorAt = now;
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text('播放出错：$message')));
  }

  /// Buffering/network tuning for HLS and other network streams.
  Future<void> _applyNetworkTuning() async {
    const options = <String, String>{
      'cache': 'yes',
      'cache-secs': '180',
      'demuxer-readahead-secs': '120',
      'demuxer-max-back-bytes': '64MiB',
      // Wait for a few seconds of buffer before starting/resuming
      // instead of stuttering segment by segment.
      'cache-pause-initial': 'yes',
      'cache-pause-wait': '3',
      'network-timeout': '30',
      // Many CDNs throttle or block the default libmpv user agent.
      'user-agent':
          'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 '
          '(KHTML, like Gecko) Chrome/124.0 Mobile Safari/537.36',
      'stream-lavf-o': 'reconnect=1,reconnect_streamed=1,reconnect_delay_max=5',
    };
    for (final entry in options.entries) {
      await setMpvProperty(_player, entry.key, entry.value);
    }
  }

  Future<void> _applyHwdec() async {
    await setMpvProperty(_player, 'hwdec', _store.hwdec ? 'auto-safe' : 'no');
  }

  Future<void> _applyDelays() async {
    await setMpvProperty(_player, 'sub-delay', _subDelay.toString());
    await setMpvProperty(_player, 'audio-delay', _audioDelay.toString());
  }

  /// Subtitles are rendered by the Flutter layer (see
  /// [_subtitleViewConfiguration]); mirror the style into libmpv too so
  /// any mpv-rendered path matches.
  Future<void> _applySubtitleStyleMpv() async {
    final hex =
        '#${(_subColor & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';
    await setMpvProperty(
      _player,
      'sub-font-size',
      (_subFontSize * 1.7).round().toString(),
    );
    await setMpvProperty(_player, 'sub-color', hex);
    await setMpvProperty(_player, 'sub-border-size', _subOutline.toString());
    await setMpvProperty(_player, 'sub-border-color', '#000000');
  }

  SubtitleViewConfiguration get _subtitleViewConfiguration {
    final o = _subOutline;
    return SubtitleViewConfiguration(
      style: TextStyle(
        height: 1.4,
        fontSize: _subFontSize,
        color: Color(_subColor),
        backgroundColor: const Color(0x66000000),
        shadows: o <= 0
            ? const []
            : [
                for (final (dx, dy) in [
                  (-o, 0.0),
                  (o, 0.0),
                  (0.0, -o),
                  (0.0, o),
                  (-o, -o),
                  (o, -o),
                  (-o, o),
                  (o, o),
                ])
                  Shadow(offset: Offset(dx, dy), color: Colors.black),
              ],
      ),
      padding: EdgeInsets.fromLTRB(16, 0, 16, _subBottom),
    );
  }

  /// Same-name external subtitle auto-load for local video files
  /// (movie.mkv -> movie.srt / movie.zh.ass in the same folder).
  /// Tried once per URI per session so it never overrides a subtitle
  /// choice the user made afterwards.
  Future<void> _maybeAutoLoadSubtitle() async {
    final uri = _currentUri;
    if (uri == null || isNetworkUri(uri) || !isVideoUri(uri)) return;
    if (!_subtitleAutoTried.add(uri)) return;
    var path = uri;
    if (path.startsWith('file://')) {
      try {
        path = Uri.parse(path).toFilePath();
      } catch (_) {
        return;
      }
    }
    final subtitle = await findSameNameSubtitle(path);
    if (subtitle == null || !mounted) return;
    // Let the media finish opening before swapping the subtitle track.
    await Future<void>.delayed(const Duration(milliseconds: 800));
    if (!mounted || _currentUri != uri) return;
    try {
      await _player.setSubtitleTrack(SubtitleTrack.uri(subtitle));
      _toast('已自动加载同名字幕：${titleOfUri(subtitle)}');
    } catch (_) {
      // Embedded subtitles remain available; auto-load is best-effort.
    }
  }

  void _saveProgress() {
    final uri = _currentUri;
    if (uri == null) return;
    _store.saveProgress(
      uri: uri,
      position: _player.state.position,
      duration: _player.state.duration,
    );
  }

  void _maybeResume() {
    final uri = _currentUri;
    final duration = _player.state.duration;
    if (uri == null || duration <= Duration.zero) return;
    if (_resumeApplied.contains(uri)) return;
    _resumeApplied.add(uri);
    final entry = _store.entryFor(uri);
    if (entry == null || entry.isFinished) return;
    final target = Duration(milliseconds: entry.positionMs);
    if (target > const Duration(seconds: 5) &&
        target < duration - const Duration(seconds: 10)) {
      _player.seek(target);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('已从 ${formatDuration(target)} 继续播放')),
        );
      }
    }
  }

  Future<void> _openUris(List<String> uris, {bool append = false}) async {
    if (uris.isEmpty) return;
    _saveProgress();
    for (final uri in uris) {
      _resumeApplied.remove(uri);
    }
    try {
      if (append && _player.state.playlist.medias.isNotEmpty) {
        for (final uri in uris) {
          await _player.add(Media(uri));
        }
        if (mounted) setState(() {});
        return;
      }
      await _player.open(Playlist(uris.map(Media.new).toList()));
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('打开失败：$e')));
      }
      return;
    }
    _pokeControls();
  }

  Future<void> _pickFiles({bool append = false}) async {
    final files = await FilePicker.pickFiles(
      dialogTitle: '选择媒体文件',
      type: FileType.custom,
      allowedExtensions: kMediaExtensions.toList(),
    );
    final uris = <String>[];
    for (final file in files) {
      final path = file.path;
      if (path != null && path.isNotEmpty) uris.add(path);
    }
    if (uris.isEmpty && files.isNotEmpty && mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('当前平台无法直接读取所选文件路径')));
    }
    await _openUris(uris, append: append);
  }

  Future<void> _pickFolder() async {
    final dirUri = await FilePicker.pickDirectory(dialogTitle: '选择文件夹');
    if (dirUri == null) return;
    final dir = dirUri.scheme == 'file' ? dirUri.toFilePath() : dirUri.path;
    final uris = await scanFolderForMedia(dir);
    if (uris.isEmpty && mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('该文件夹中没有找到可播放的媒体文件')));
      return;
    }
    await _openUris(uris);
  }

  Future<void> _openUrlDialog() async {
    final controller = TextEditingController();
    final url = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('打开 URL'),
        content: TextField(
          controller: controller,
          autofocus: true,
          keyboardType: TextInputType.url,
          decoration: const InputDecoration(
            hintText: 'http(s)://… / rtsp://… / smb://… / .m3u8',
          ),
          onSubmitted: (v) => Navigator.pop(context, v.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text.trim()),
            child: const Text('播放'),
          ),
        ],
      ),
    );
    if (url != null && url.isNotEmpty) await _openUris([url]);
  }

  void _pokeControls() {
    if (!_controlsVisible && mounted) setState(() => _controlsVisible = true);
    _hideTimer?.cancel();
    _hideTimer = Timer(const Duration(seconds: 3), () {
      if (mounted && _player.state.playing) {
        setState(() => _controlsVisible = false);
      }
    });
  }

  Future<void> _toggleFullscreen() async {
    final next = !_fullscreen;
    await fs.setFullscreen(next);
    if (mounted) setState(() => _fullscreen = next);
    _pokeControls();
  }

  void _seekBy(Duration delta) {
    final target = _player.state.position + delta;
    _player.seek(target < Duration.zero ? Duration.zero : target);
    _pokeControls();
  }

  Future<void> _setRate(double rate) async {
    final clamped = clampRate(rate);
    await _player.setRate(clamped);
    await _store.setRate(clamped);
  }

  Future<void> _toggleMute() async {
    if (_muted) {
      await _player.setVolume(_volumeBeforeMute);
    } else {
      _volumeBeforeMute = _player.state.volume;
      await _player.setVolume(0);
    }
    if (mounted) setState(() => _muted = !_muted);
  }

  Future<void> _cycleLoopMode() async {
    final next = switch (_player.state.playlistMode) {
      PlaylistMode.none => PlaylistMode.loop,
      PlaylistMode.loop => PlaylistMode.single,
      PlaylistMode.single => PlaylistMode.none,
    };
    await _player.setPlaylistMode(next);
    if (mounted) setState(() {});
  }

  Future<void> _frameStep({required bool forward}) async {
    await _player.pause();
    await mpvCommand(_player, [forward ? 'frame-step' : 'frame-back-step']);
  }

  Future<void> _toggleAbLoop() async {
    final pos = _player.state.position.inMilliseconds / 1000.0;
    if (_abA == null) {
      _abA = pos;
      await setMpvProperty(_player, 'ab-loop-a', pos.toString());
      _toast('A 点已设置：${formatDuration(_player.state.position)}');
    } else if (_abB == null) {
      _abB = pos;
      await setMpvProperty(_player, 'ab-loop-b', pos.toString());
      _toast('A-B 循环中，再次点击取消');
    } else {
      _abA = null;
      _abB = null;
      await setMpvProperty(_player, 'ab-loop-a', 'no');
      await setMpvProperty(_player, 'ab-loop-b', 'no');
      _toast('A-B 循环已取消');
    }
    if (mounted) setState(() {});
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.space) {
      _player.playOrPause();
    } else if (key == LogicalKeyboardKey.arrowRight) {
      _seekBy(const Duration(seconds: 10));
    } else if (key == LogicalKeyboardKey.arrowLeft) {
      _seekBy(const Duration(seconds: -10));
    } else if (key == LogicalKeyboardKey.arrowUp) {
      _player.setVolume((_player.state.volume + 5).clamp(0, 100));
    } else if (key == LogicalKeyboardKey.arrowDown) {
      _player.setVolume((_player.state.volume - 5).clamp(0, 100));
    } else if (key == LogicalKeyboardKey.keyF) {
      _toggleFullscreen();
    } else if (key == LogicalKeyboardKey.keyM) {
      _toggleMute();
    } else if (key == LogicalKeyboardKey.comma) {
      _frameStep(forward: false);
    } else if (key == LogicalKeyboardKey.period) {
      _frameStep(forward: true);
    } else if (key == LogicalKeyboardKey.bracketLeft) {
      _setRate(_player.state.rate - 0.25);
    } else if (key == LogicalKeyboardKey.bracketRight) {
      _setRate(_player.state.rate + 0.25);
    } else if (key == LogicalKeyboardKey.escape && _fullscreen) {
      _toggleFullscreen();
    } else {
      return KeyEventResult.ignored;
    }
    _pokeControls();
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 900 && !_fullscreen;
    return Focus(
      focusNode: _focus,
      autofocus: true,
      onKeyEvent: _onKey,
      child: Scaffold(
        backgroundColor: Colors.black,
        appBar: _fullscreen
            ? null
            : AppBar(
                title: Text(
                  _currentUri == null
                      ? '新星播放器 Nova Player'
                      : titleOfUri(_currentUri!),
                  overflow: TextOverflow.ellipsis,
                ),
                actions: [
                  IconButton(
                    tooltip: '打开文件',
                    icon: const Icon(Icons.folder_open),
                    onPressed: () => _pickFiles(),
                  ),
                  if (!kIsWeb)
                    IconButton(
                      tooltip: '打开文件夹',
                      icon: const Icon(Icons.folder),
                      onPressed: _pickFolder,
                    ),
                  IconButton(
                    tooltip: '打开 URL',
                    icon: const Icon(Icons.link),
                    onPressed: _openUrlDialog,
                  ),
                  IconButton(
                    tooltip: '设置',
                    icon: const Icon(Icons.settings),
                    onPressed: _showSettings,
                  ),
                ],
              ),
        drawer: wide ? null : Drawer(child: _sidePanel()),
        body: Row(
          children: [
            Expanded(child: _stage()),
            if (wide)
              SizedBox(
                width: 320,
                child: Material(
                  color: Theme.of(context).colorScheme.surface,
                  child: _sidePanel(),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _stage() {
    return MouseRegion(
      onHover: (_) => _pokeControls(),
      child: Stack(
        fit: StackFit.expand,
        children: [
          Video(
            controller: _controller,
            fit: _fit,
            controls: NoVideoControls,
            subtitleViewConfiguration: _subtitleViewConfiguration,
          ),
          // Tap toggles controls; double-tap sides seek.
          Row(
            children: [
              Expanded(
                child: GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onTap: () =>
                      setState(() => _controlsVisible = !_controlsVisible),
                  onDoubleTap: () => _seekBy(const Duration(seconds: -10)),
                ),
              ),
              Expanded(
                child: GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onTap: () =>
                      setState(() => _controlsVisible = !_controlsVisible),
                  onDoubleTap: () => _seekBy(const Duration(seconds: 10)),
                ),
              ),
            ],
          ),
          StreamBuilder<bool>(
            stream: _player.stream.buffering,
            builder: (context, snapshot) => (snapshot.data ?? false)
                ? const Center(child: CircularProgressIndicator())
                : const SizedBox.shrink(),
          ),
          if (_player.state.playlist.medias.isEmpty) _emptyHint(),
          AnimatedOpacity(
            opacity: _controlsVisible ? 1 : 0,
            duration: const Duration(milliseconds: 200),
            child: IgnorePointer(
              ignoring: !_controlsVisible,
              child: Align(
                alignment: Alignment.bottomCenter,
                child: _controlBar(),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _emptyHint() {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(
            Icons.play_circle_outline,
            size: 84,
            color: Colors.white54,
          ),
          const SizedBox(height: 16),
          const Text(
            '打开本地文件、文件夹或网络地址开始播放',
            style: TextStyle(color: Colors.white70, fontSize: 16),
          ),
          const SizedBox(height: 8),
          const Text(
            '全部功能免费，无 VIP、无广告',
            style: TextStyle(color: Colors.white38),
          ),
          const SizedBox(height: 24),
          Wrap(
            spacing: 12,
            children: [
              FilledButton.icon(
                onPressed: () => _pickFiles(),
                icon: const Icon(Icons.folder_open),
                label: const Text('打开文件'),
              ),
              OutlinedButton.icon(
                onPressed: _openUrlDialog,
                icon: const Icon(Icons.link),
                label: const Text('打开 URL'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _controlBar() {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 24, 12, 8),
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Colors.transparent, Colors.black87],
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _seekBar(),
          Row(
            children: [
              StreamBuilder<bool>(
                stream: _player.stream.playing,
                builder: (context, snapshot) => IconButton(
                  tooltip: (snapshot.data ?? false) ? '暂停（空格）' : '播放（空格）',
                  icon: Icon(
                    (snapshot.data ?? false) ? Icons.pause : Icons.play_arrow,
                    color: Colors.white,
                    size: 32,
                  ),
                  onPressed: _player.playOrPause,
                ),
              ),
              IconButton(
                tooltip: '上一个',
                icon: const Icon(Icons.skip_previous, color: Colors.white),
                onPressed: _player.previous,
              ),
              IconButton(
                tooltip: '下一个',
                icon: const Icon(Icons.skip_next, color: Colors.white),
                onPressed: _player.next,
              ),
              IconButton(
                tooltip: '后退 10 秒',
                icon: const Icon(Icons.replay_10, color: Colors.white),
                onPressed: () => _seekBy(const Duration(seconds: -10)),
              ),
              IconButton(
                tooltip: '前进 10 秒',
                icon: const Icon(Icons.forward_10, color: Colors.white),
                onPressed: () => _seekBy(const Duration(seconds: 10)),
              ),
              _volumeControl(),
              const Spacer(),
              _rateMenu(),
              IconButton(
                tooltip: '音轨',
                icon: const Icon(Icons.audiotrack, color: Colors.white),
                onPressed: () => _showTrackSheet(audio: true),
              ),
              IconButton(
                tooltip: '字幕',
                icon: const Icon(Icons.subtitles, color: Colors.white),
                onPressed: () => _showTrackSheet(audio: false),
              ),
              IconButton(
                tooltip: switch (_player.state.playlistMode) {
                  PlaylistMode.none => '循环：关',
                  PlaylistMode.loop => '循环：列表',
                  PlaylistMode.single => '循环：单曲',
                },
                icon: Icon(
                  _player.state.playlistMode == PlaylistMode.single
                      ? Icons.repeat_one
                      : Icons.repeat,
                  color: _player.state.playlistMode == PlaylistMode.none
                      ? Colors.white54
                      : Colors.white,
                ),
                onPressed: _cycleLoopMode,
              ),
              IconButton(
                tooltip: 'A-B 循环',
                icon: Icon(
                  Icons.loop,
                  color: _abA == null ? Colors.white54 : Colors.amber,
                ),
                onPressed: _toggleAbLoop,
              ),
              PopupMenuButton<String>(
                tooltip: '更多',
                icon: const Icon(Icons.more_vert, color: Colors.white),
                onSelected: _onMoreAction,
                itemBuilder: (context) => const [
                  PopupMenuItem(value: 'fit', child: Text('画面比例切换')),
                  PopupMenuItem(value: 'rotate', child: Text('旋转画面 90°')),
                  PopupMenuItem(value: 'frame_back', child: Text('上一帧（,）')),
                  PopupMenuItem(value: 'frame_fwd', child: Text('下一帧（.）')),
                  PopupMenuItem(value: 'shuffle', child: Text('随机播放开关')),
                  PopupMenuItem(value: 'append', child: Text('添加文件到列表')),
                  PopupMenuItem(value: 'settings', child: Text('播放设置')),
                ],
              ),
              IconButton(
                tooltip: _fullscreen ? '退出全屏（Esc）' : '全屏（F）',
                icon: Icon(
                  _fullscreen ? Icons.fullscreen_exit : Icons.fullscreen,
                  color: Colors.white,
                ),
                onPressed: _toggleFullscreen,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _seekBar() {
    return StreamBuilder<Duration>(
      stream: _player.stream.position,
      builder: (context, snapshot) {
        final position = snapshot.data ?? Duration.zero;
        final duration = _player.state.duration;
        final max = duration.inMilliseconds.toDouble();
        final value = max <= 0
            ? 0.0
            : position.inMilliseconds.toDouble().clamp(0.0, max).toDouble();
        return Row(
          children: [
            Text(
              formatDuration(position),
              style: const TextStyle(color: Colors.white70),
            ),
            Expanded(
              child: Slider(
                value: value,
                max: max <= 0 ? 1.0 : max,
                onChanged: max <= 0
                    ? null
                    : (v) => _player.seek(Duration(milliseconds: v.round())),
              ),
            ),
            Text(
              formatDuration(duration),
              style: const TextStyle(color: Colors.white70),
            ),
          ],
        );
      },
    );
  }

  Widget _volumeControl() {
    return StreamBuilder<double>(
      stream: _player.stream.volume,
      builder: (context, snapshot) {
        final volume = snapshot.data ?? _player.state.volume;
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              tooltip: '静音（M）',
              icon: Icon(
                volume <= 0 ? Icons.volume_off : Icons.volume_up,
                color: Colors.white,
              ),
              onPressed: _toggleMute,
            ),
            SizedBox(
              width: 90,
              child: Slider(
                value: volume.clamp(0, 100),
                max: 100,
                onChanged: (v) {
                  _player.setVolume(v);
                  _store.setVolume(v);
                  if (_muted && v > 0) setState(() => _muted = false);
                },
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _rateMenu() {
    return StreamBuilder<double>(
      stream: _player.stream.rate,
      builder: (context, snapshot) {
        final rate = snapshot.data ?? _player.state.rate;
        return PopupMenuButton<double>(
          tooltip: '倍速',
          initialValue: rate,
          onSelected: _setRate,
          itemBuilder: (context) => [
            for (final r in [
              0.25,
              0.5,
              0.75,
              1.0,
              1.25,
              1.5,
              2.0,
              3.0,
              4.0,
              6.0,
              8.0,
              10.0,
            ])
              PopupMenuItem(value: r, child: Text('${r}x')),
          ],
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Text(
              '${rate.toStringAsFixed(2).replaceAll(RegExp(r'\.?0+$'), '')}x',
              style: const TextStyle(color: Colors.white, fontSize: 15),
            ),
          ),
        );
      },
    );
  }

  void _onMoreAction(String action) {
    switch (action) {
      case 'fit':
        setState(() {
          _fit = switch (_fit) {
            BoxFit.contain => BoxFit.cover,
            BoxFit.cover => BoxFit.fill,
            _ => BoxFit.contain,
          };
        });
        _toast('画面比例：${_fit.name}');
      case 'rotate':
        _rotate = (_rotate + 90) % 360;
        setMpvProperty(_player, 'video-rotate', _rotate.toString());
      case 'frame_back':
        _frameStep(forward: false);
      case 'frame_fwd':
        _frameStep(forward: true);
      case 'shuffle':
        _player.setShuffle(!_player.state.shuffle);
        _toast(_player.state.shuffle ? '随机播放已关' : '随机播放已开');
      case 'append':
        _pickFiles(append: true);
      case 'settings':
        _showSettings();
    }
  }

  Future<void> _showTrackSheet({required bool audio}) async {
    final tracks = _player.state.tracks;
    final current = _player.state.track;
    await showModalBottomSheet<void>(
      context: context,
      builder: (context) {
        final items = audio ? tracks.audio : tracks.subtitle;
        return SafeArea(
          child: ListView(
            shrinkWrap: true,
            children: [
              ListTile(
                title: Text(
                  audio ? '选择音轨' : '选择字幕',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              if (items.isEmpty) const ListTile(title: Text('当前媒体没有可选轨道')),
              for (final track in items)
                ListTile(
                  leading: Icon(
                    (audio ? current.audio.id : current.subtitle.id) == track.id
                        ? Icons.check_circle
                        : Icons.circle_outlined,
                  ),
                  title: Text(
                    track.title ??
                        track.language ??
                        '${audio ? '音轨' : '字幕'} ${track.id}',
                  ),
                  subtitle: Text(
                    [
                      if (track.language != null) track.language!,
                      if (track.codec != null) track.codec!,
                    ].join(' · '),
                  ),
                  onTap: () {
                    if (audio) {
                      _player.setAudioTrack(track as AudioTrack);
                    } else {
                      _player.setSubtitleTrack(track as SubtitleTrack);
                    }
                    Navigator.pop(context);
                  },
                ),
              if (!audio) ...[
                const Divider(),
                ListTile(
                  leading: const Icon(Icons.subtitles_off),
                  title: const Text('关闭字幕'),
                  onTap: () {
                    _player.setSubtitleTrack(SubtitleTrack.no());
                    Navigator.pop(context);
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.file_open),
                  title: const Text('加载外挂字幕文件…'),
                  onTap: () async {
                    Navigator.pop(context);
                    final files = await FilePicker.pickFiles(
                      dialogTitle: '选择字幕文件',
                      type: FileType.custom,
                      allowedExtensions: kSubtitleExtensions.toList(),
                    );
                    final path = files.firstOrNull?.path;
                    if (path != null) {
                      await _player.setSubtitleTrack(SubtitleTrack.uri(path));
                    }
                  },
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  Future<void> _showSettings() async {
    var rate = _player.state.rate;
    var brightness = 0.0;
    var contrast = 0.0;
    var saturation = 0.0;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (context) => StatefulBuilder(
        builder: (context, setSheetState) => SafeArea(
          child: SingleChildScrollView(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('播放设置', style: Theme.of(context).textTheme.titleLarge),
                  const SizedBox(height: 12),
                  _settingSlider(
                    label: '倍速 ${rate.toStringAsFixed(2)}x',
                    value: rate,
                    min: kMinRate,
                    max: kMaxRate,
                    onChanged: (v) {
                      setSheetState(() => rate = v);
                      _setRate(v);
                    },
                  ),
                  _settingSlider(
                    label: '字幕延迟 ${_subDelay.toStringAsFixed(1)} 秒',
                    value: _subDelay,
                    min: -5,
                    max: 5,
                    onChanged: (v) {
                      setSheetState(() => _subDelay = v);
                      _store.setSubDelay(v);
                      setMpvProperty(_player, 'sub-delay', v.toString());
                    },
                  ),
                  _settingSlider(
                    label: '音频延迟 ${_audioDelay.toStringAsFixed(1)} 秒',
                    value: _audioDelay,
                    min: -5,
                    max: 5,
                    onChanged: (v) {
                      setSheetState(() => _audioDelay = v);
                      _store.setAudioDelay(v);
                      setMpvProperty(_player, 'audio-delay', v.toString());
                    },
                  ),
                  const Divider(),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      '字幕样式',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                  _settingSlider(
                    label: '字幕字号 ${_subFontSize.round()}',
                    value: _subFontSize,
                    min: kSubFontSizeMin,
                    max: kSubFontSizeMax,
                    onChanged: (v) {
                      setSheetState(() => _subFontSize = v);
                      setState(() {});
                      _store.setSubFontSize(v);
                      _applySubtitleStyleMpv();
                    },
                  ),
                  _settingSlider(
                    label: '字幕描边 ${_subOutline.toStringAsFixed(1)}',
                    value: _subOutline,
                    min: 0,
                    max: kSubOutlineMax,
                    onChanged: (v) {
                      setSheetState(() => _subOutline = v);
                      setState(() {});
                      _store.setSubOutline(v);
                      _applySubtitleStyleMpv();
                    },
                  ),
                  _settingSlider(
                    label: '字幕距底部 ${_subBottom.round()}',
                    value: _subBottom,
                    min: 0,
                    max: kSubBottomMax,
                    onChanged: (v) {
                      setSheetState(() => _subBottom = v);
                      setState(() {});
                      _store.setSubBottom(v);
                    },
                  ),
                  Row(
                    children: [
                      const SizedBox(width: 150, child: Text('字幕颜色')),
                      for (final (name, argb) in kSubtitleColors)
                        Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: ChoiceChip(
                            label: Text(name),
                            selected: _subColor == argb,
                            onSelected: (_) {
                              setSheetState(() => _subColor = argb);
                              setState(() {});
                              _store.setSubColor(argb);
                              _applySubtitleStyleMpv();
                            },
                          ),
                        ),
                    ],
                  ),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      icon: const Icon(Icons.restart_alt),
                      label: const Text('恢复字幕样式与延迟默认'),
                      onPressed: () {
                        setSheetState(() {
                          _subDelay = 0;
                          _audioDelay = 0;
                          _subFontSize = kSubFontSizeDefault;
                          _subColor = kSubColorDefault;
                          _subOutline = kSubOutlineDefault;
                          _subBottom = kSubBottomDefault;
                        });
                        setState(() {});
                        _store.setSubDelay(0);
                        _store.setAudioDelay(0);
                        _store.setSubFontSize(kSubFontSizeDefault);
                        _store.setSubColor(kSubColorDefault);
                        _store.setSubOutline(kSubOutlineDefault);
                        _store.setSubBottom(kSubBottomDefault);
                        _applyDelays();
                        _applySubtitleStyleMpv();
                      },
                    ),
                  ),
                  const Divider(),
                  _settingSlider(
                    label: '亮度',
                    value: brightness,
                    min: -50,
                    max: 50,
                    onChanged: (v) {
                      setSheetState(() => brightness = v);
                      setMpvProperty(
                        _player,
                        'brightness',
                        v.round().toString(),
                      );
                    },
                  ),
                  _settingSlider(
                    label: '对比度',
                    value: contrast,
                    min: -50,
                    max: 50,
                    onChanged: (v) {
                      setSheetState(() => contrast = v);
                      setMpvProperty(_player, 'contrast', v.round().toString());
                    },
                  ),
                  _settingSlider(
                    label: '饱和度',
                    value: saturation,
                    min: -50,
                    max: 50,
                    onChanged: (v) {
                      setSheetState(() => saturation = v);
                      setMpvProperty(
                        _player,
                        'saturation',
                        v.round().toString(),
                      );
                    },
                  ),
                  SwitchListTile(
                    title: const Text('硬件解码'),
                    subtitle: const Text('关闭后使用软件解码，重启播放生效'),
                    value: _store.hwdec,
                    onChanged: (v) async {
                      await _store.setHwdec(v);
                      await _applyHwdec();
                      setSheetState(() {});
                    },
                  ),
                  const ListTile(
                    leading: Icon(Icons.info_outline),
                    title: Text('新星播放器 Nova Player v0.2.0'),
                    subtitle: Text('全部功能免费，无 VIP、无广告。播放核心 libmpv。'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _settingSlider({
    required String label,
    required double value,
    required double min,
    required double max,
    required ValueChanged<double> onChanged,
  }) {
    return Row(
      children: [
        SizedBox(width: 150, child: Text(label)),
        Expanded(
          child: Slider(value: value, min: min, max: max, onChanged: onChanged),
        ),
      ],
    );
  }

  Widget _sidePanel() {
    return DefaultTabController(
      length: 2,
      child: Column(
        children: [
          const TabBar(
            tabs: [
              Tab(text: '播放列表'),
              Tab(text: '历史记录'),
            ],
          ),
          Expanded(
            child: TabBarView(children: [_playlistView(), _historyView()]),
          ),
        ],
      ),
    );
  }

  Widget _playlistView() {
    final playlist = _player.state.playlist;
    if (playlist.medias.isEmpty) {
      return const Center(child: Text('播放列表为空'));
    }
    return ListView.builder(
      itemCount: playlist.medias.length,
      itemBuilder: (context, index) {
        final uri = playlist.medias[index].uri;
        final active = index == playlist.index;
        return ListTile(
          leading: Icon(
            active ? Icons.play_circle_fill : Icons.movie_outlined,
            color: active ? Theme.of(context).colorScheme.primary : null,
          ),
          title: Text(
            titleOfUri(uri),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: Text(
            isNetworkUri(uri) ? '网络媒体' : uri,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          trailing: IconButton(
            icon: const Icon(Icons.close),
            tooltip: '从列表移除',
            onPressed: () async {
              await _player.remove(index);
              if (mounted) setState(() {});
            },
          ),
          onTap: () => _player.jump(index),
        );
      },
    );
  }

  Widget _historyView() {
    final history = _store.history;
    if (history.isEmpty) return const Center(child: Text('暂无播放记录'));
    return Column(
      children: [
        Align(
          alignment: Alignment.centerRight,
          child: TextButton.icon(
            onPressed: () async {
              await _store.clearHistory();
              if (mounted) setState(() {});
            },
            icon: const Icon(Icons.delete_sweep),
            label: const Text('清空记录'),
          ),
        ),
        Expanded(
          child: ListView.builder(
            itemCount: history.length,
            itemBuilder: (context, index) {
              final entry = history[index];
              return ListTile(
                leading: const Icon(Icons.history),
                title: Text(
                  entry.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      entry.isFinished
                          ? '已播完'
                          : '看到 ${formatDuration(Duration(milliseconds: entry.positionMs))} / '
                                '${formatDuration(Duration(milliseconds: entry.durationMs))}',
                    ),
                    const SizedBox(height: 4),
                    LinearProgressIndicator(value: entry.progress),
                  ],
                ),
                trailing: IconButton(
                  icon: const Icon(Icons.close),
                  onPressed: () async {
                    await _store.removeHistory(entry.uri);
                    if (mounted) setState(() {});
                  },
                ),
                onTap: () => _openUris([entry.uri]),
              );
            },
          ),
        ),
      ],
    );
  }
}
