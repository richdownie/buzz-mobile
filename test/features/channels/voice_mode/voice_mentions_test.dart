import 'package:buzz/features/channels/voice_mode/voice_mentions.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const names = ['QA', 'FizzFable', 'Fizz', 'RB', 'Penny'];

  test('writes a spoken call-out as a mention', () {
    expect(
      voiceMentionText('At QA agent, can you run some tests?', names),
      '@QA, can you run some tests?',
    );
    expect(voiceMentionText('at qa run the tests', names), '@QA run the tests');
    expect(voiceMentionText('At Penny.', names), '@Penny.');
  });

  test('joins a name dictation split into words', () {
    expect(
      voiceMentionText('At Fizz Fable, how do we fix this?', names),
      '@FizzFable, how do we fix this?',
    );
    expect(voiceMentionText('At Fizz, hello', names), '@Fizz, hello');
  });

  test('finds call-outs after a greeting or a later sentence', () {
    expect(
      voiceMentionText('Hey, at QA agent can you look?', names),
      'Hey, @QA can you look?',
    );
    expect(
      voiceMentionText('Thanks. At Penny, what is the total?', names),
      'Thanks. @Penny, what is the total?',
    );
  });

  test('leaves ordinary speech alone', () {
    expect(
      voiceMentionText('Take a look at QA results', names),
      'Take a look at QA results',
    );
    expect(voiceMentionText('At noon we ship', names), 'At noon we ship');
    expect(voiceMentionText('At QA', const []), 'At QA');
  });

  test('uses the first word of a longer display name', () {
    expect(
      voiceMentionText('At Rich Downie, ready', const ['Rich Downie']),
      '@Rich, ready',
    );
  });
}
