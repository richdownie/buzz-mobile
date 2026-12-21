import 'package:buzz/features/channels/channel.dart';
import 'package:buzz/features/channels/voice_mode/voice_channel_switch.dart';
import 'package:flutter_test/flutter_test.dart';

Channel _channel(String name, {bool member = true, String type = 'stream'}) =>
    Channel(
      id: name,
      name: name,
      channelType: type,
      visibility: 'open',
      description: '',
      createdBy: 'x',
      createdAt: DateTime(2026),
      memberCount: 2,
      isMember: member,
    );

void main() {
  test('reads the target from switch phrases', () {
    expect(voiceSwitchTarget('Switch to Olver.'), 'olver');
    expect(voiceSwitchTarget('go to the general channel'), 'general');
    expect(
      voiceSwitchTarget('Open Dan Mell properties'),
      'dan mell properties',
    );
    expect(voiceSwitchTarget('switch over to 1 agent44'), '1 agent44');
    expect(voiceSwitchTarget('what is the weather'), isNull);
    expect(voiceSwitchTarget('I want to go to the store later'), isNull);
  });

  final channels = [
    _channel('general'),
    _channel('1-agent44'),
    _channel('5-dan-mell-properties'),
    _channel('olver-dev'),
    _channel('olver'),
    _channel('secret', member: false),
    _channel('rb', type: 'dm'),
  ];

  test('matches joined channels by name', () {
    expect(matchVoiceChannel('olver', channels)?.name, 'olver');
    expect(
      matchVoiceChannel('dan mell', channels)?.name,
      '5-dan-mell-properties',
    );
    expect(matchVoiceChannel('agent44', channels)?.name, '1-agent44');
    expect(matchVoiceChannel('1 agent44', channels)?.name, '1-agent44');
    expect(matchVoiceChannel('General', channels)?.name, 'general');
  });

  test('skips DMs, channels not joined, and no match', () {
    expect(matchVoiceChannel('secret', channels), isNull);
    expect(matchVoiceChannel('rb', channels), isNull);
    expect(matchVoiceChannel('pizza', channels), isNull);
  });
}
