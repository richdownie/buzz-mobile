/// Turns message Markdown into text worth hearing: formatting, emoji and
/// addresses go, and each line ends in punctuation so the voice pauses there.
/// Returns an empty string when nothing is left to read.
String speechText(String markdown) {
  final withoutBlocks = markdown
      .replaceAll(
        RegExp(
          r'^[ \t]*(```|~~~)[\s\S]*?(^[ \t]*\1[^\n]*$|(?![\s\S]))',
          multiLine: true,
        ),
        '\nCode block.\n',
      )
      .replaceAll(RegExp(r'\|\|[\s\S]+?\|\|'), ' spoiler ')
      .replaceAll(RegExp(r'!\[[^\]]*\]\([^)]*\)'), '')
      .replaceAllMapped(RegExp(r'\[([^\]]+)\]\([^)]*\)'), (match) => match[1]!)
      .replaceAllMapped(
        RegExp(r'<?(?:https?|buzz|nostr|wss?):[^\s<>)\]]+>?'),
        (match) =>
            'link${RegExp(r'[.,!?;:]+>?$').stringMatch(match[0]!) ?? ''}',
      );
  return withoutBlocks
      .split('\n')
      .map(_speechLine)
      .where((line) => line.isNotEmpty)
      .join('\n');
}

final _tableRule = RegExp(r'^\s*\|?[\s:|-]*-{3,}[\s:|-]*$');
final _blockMarker = RegExp(r'^\s*(?:>\s*)*(?:#{1,6}\s+|[-*+]\s+)?');
final _emphasis = RegExp(r'\*+|~~|`+');
final _underscoreEmphasis = RegExp(r'(?<!\w)_+(?=\S)|(?<=\S)_+(?!\w)');
final _emoji = RegExp(
  r'[\u{1F000}-\u{1FAFF}\u{2600}-\u{27BF}\u{2B00}-\u{2BFF}\u{FE0F}\u{200D}\u{20E3}]',
  unicode: true,
);

String _speechLine(String raw) {
  if (_tableRule.hasMatch(raw)) return '';
  var line = raw.replaceFirst(_blockMarker, '');
  if (line.trimLeft().startsWith('|')) {
    line = line
        .split('|')
        .map((cell) => cell.trim())
        .where((cell) => cell.isNotEmpty)
        .join(', ');
  }
  line = line
      // Checklists lose their meaning if the boxes are dropped silently.
      .replaceAll(RegExp(r'✅|\[[xX]\]'), ' done: ')
      .replaceAll(RegExp(r'⬜|\[ \]'), ' not done: ')
      .replaceAll(_emphasis, '')
      .replaceAll(_underscoreEmphasis, '')
      .replaceAll(_emoji, '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  if (!RegExp(r'[\p{L}\p{N}]', unicode: true).hasMatch(line)) return '';
  return RegExp(r'[.!?:;,…]["”’)]*$').hasMatch(line) ? line : '$line.';
}
