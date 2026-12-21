import 'package:buzz/shared/read_aloud/speech_text.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('speechText keeps the words and drops the markup', () {
    const cases = {
      'hello world': 'hello world.',
      'Is **1.0.6** _live_? ~~No~~ Yes!': 'Is 1.0.6 live? No Yes!',
      '## Next steps\n1. Tap **Verify**\n- Enter `Acme Labs`':
          'Next steps.\n1. Tap Verify.\nEnter Acme Labs.',
      '> quoted\n\n---\n\n* item': 'quoted.\nitem.',
      'Run:\n```bash\nrm -rf build\n```\nthen wait':
          'Run:\nCode block.\nthen wait.',
      'Unclosed\n~~~\ncode': 'Unclosed.\nCode block.',
      'See [the plan](https://example.org/a_b) or https://example.org/x.':
          'See the plan or link.',
      'Open buzz://message?channel=1&id=2 now': 'Open link now.',
      '![shot](https://example.org/a.png)': '',
      '![shot](<https://example.org/a.png>)\nDone': 'Done.',
      '| Day | Price |\n|---|---:|\n| Mon | \$5 |': 'Day, Price.\nMon, \$5.',
      '✅ Milk\n⬜ Eggs\n- [x] Bread\n- [ ] Jam':
          'done: Milk.\nnot done: Eggs.\ndone: Bread.\nnot done: Jam.',
      'Ship it 🚀 👍🏽': 'Ship it.',
      '🎉': '',
      'keep snake_case_name and 2 * 3': 'keep snake_case_name and 2 3.',
      'The ending is ||secret||': 'The ending is spoiler.',
      'Das ist schön – 東京': 'Das ist schön – 東京.',
    };
    for (final MapEntry(key: markdown, value: spoken) in cases.entries) {
      expect(speechText(markdown), spoken, reason: markdown);
    }
  });
}
