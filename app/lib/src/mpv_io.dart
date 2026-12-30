import 'package:media_kit/media_kit.dart';

/// Direct libmpv access for features media_kit does not wrap
/// (hwdec, ab-loop, sub-delay, picture controls, frame stepping).
Future<void> setMpvProperty(
  Player player,
  String property,
  String value,
) async {
  final platform = player.platform;
  if (platform is NativePlayer) {
    await platform.setProperty(property, value);
  }
}

Future<void> mpvCommand(Player player, List<String> command) async {
  final platform = player.platform;
  if (platform is NativePlayer) {
    await platform.command(command);
  }
}
