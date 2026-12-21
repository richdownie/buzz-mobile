import '../channel.dart';

/// The channel name in a spoken "switch to ..." command, or null.
String? voiceSwitchTarget(String text) {
  final words = _words(text);
  final match = RegExp(
    r'^(?:please )?(?:switch|go|change|move|jump)(?: over)? to (?:the )?(.+?)(?: channel)?$|^open (?:the )?(.+?)(?: channel)?$',
  ).firstMatch(words);
  if (match == null) return null;
  final target = (match.group(1) ?? match.group(2) ?? '').trim();
  return target.isEmpty ? null : target;
}

/// The joined channel whose name best matches what was said, or null.
Channel? matchVoiceChannel(String spoken, Iterable<Channel> channels) {
  final want = _squash(spoken);
  if (want.isEmpty) return null;
  Channel? best;
  var bestScore = 0;
  for (final channel in channels) {
    if (channel.isDm || channel.isArchived || !channel.isMember) continue;
    final full = _squash(channel.name);
    // "5-dan-mell-properties" is also reachable as "dan mell properties".
    final bare = _squash(channel.name.replaceFirst(RegExp(r'^\d+[-_ ]*'), ''));
    final score = full == want || bare == want
        ? 3
        : bare.startsWith(want) || full.startsWith(want)
        ? 2
        : want.length >= 3 && full.contains(want)
        ? 1
        : 0;
    if (score > bestScore ||
        (score == bestScore &&
            score > 0 &&
            channel.name.length < best!.name.length)) {
      best = channel;
      bestScore = score;
    }
  }
  return best;
}

String _words(String text) => text
    .toLowerCase()
    .replaceAll(RegExp(r'[^a-z0-9 ]'), ' ')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

String _squash(String text) =>
    text.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
