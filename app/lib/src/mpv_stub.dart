import 'package:media_kit/media_kit.dart';

/// Web has no libmpv property access; these become no-ops there.
Future<void> setMpvProperty(
  Player player,
  String property,
  String value,
) async {}

Future<void> mpvCommand(Player player, List<String> command) async {}
