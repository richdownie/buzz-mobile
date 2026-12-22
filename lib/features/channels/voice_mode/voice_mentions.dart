/// Turns a spoken call-out into a written mention.
///
/// Dictation writes "At QA agent, can you run the tests" where the speaker
/// meant "@QA". A call-out only counts at the start of a sentence or clause,
/// so "look at QA results" stays as said. [names] are the display names of
/// the channel's members.
String voiceMentionText(String text, Iterable<String> names) {
  final known = <String, String>{};
  for (final name in names) {
    final trimmed = name.trim();
    final key = _squash(trimmed);
    if (key.isNotEmpty) known.putIfAbsent(key, () => trimmed);
  }
  if (known.isEmpty) return text;
  return text.replaceAllMapped(_callOut, (match) {
    final lead = match.group(1)!;
    final words = match.group(2)!.split(' ');
    // Longest name first, so "at Fizz Fable" finds FizzFable before Fizz.
    for (var count = words.length; count > 0; count--) {
      final spoken = words.take(count).toList();
      final rest = words.skip(count).toList();
      final full = known[_squash(spoken.join())];
      if (full == null) continue;
      // "QA agent" names QA unless a member is really called "QA Agent".
      if (rest.isNotEmpty && _isAgentWord(rest.first)) rest.removeAt(0);
      // Written mentions resolve on a display name's first word.
      final name = full.split(RegExp(r'\s+')).first;
      return '$lead@$name${rest.isEmpty ? '' : ' ${rest.join(' ')}'}';
    }
    return match.group(0)!;
  });
}

/// "at" opening a sentence or clause, then up to four words of a name.
final _callOut = RegExp(
  r"((?:^|[.!?,;:]\s+)(?:(?:hey|hi|hello|ok|okay|and|also|so|yo),?\s+)?)at\s+([A-Za-z0-9']+(?: [A-Za-z0-9']+){0,3})",
  caseSensitive: false,
);

bool _isAgentWord(String word) =>
    const {'agent', 'agents', 'bot'}.contains(word.toLowerCase());

String _squash(String text) =>
    text.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
