import 'package:buzz/features/channels/voice_mode/voice_endpointer.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final t0 = DateTime(2026, 12, 21, 12);
  DateTime at(int ms) => t0.add(Duration(milliseconds: ms));

  test('ends the turn after a pause that follows speech', () {
    final e = VoiceEndpointer(startedAt: t0);
    expect(e.add(0.5, at(200)), VoiceEndpoint.keepListening);
    expect(e.add(0.01, at(400)), VoiceEndpoint.keepListening);
    expect(e.check(at(1900)), VoiceEndpoint.keepListening);
    expect(e.check(at(2000)), VoiceEndpoint.endTurn);
  });

  test('speech resets the pause timer', () {
    final e = VoiceEndpointer(startedAt: t0);
    e.add(0.5, at(0));
    e.add(0.0, at(100));
    e.add(0.5, at(1500));
    e.add(0.0, at(1600));
    expect(e.check(at(3000)), VoiceEndpoint.keepListening);
    expect(e.check(at(3200)), VoiceEndpoint.endTurn);
  });

  test('gives up when nobody speaks', () {
    final e = VoiceEndpointer(startedAt: t0);
    expect(e.add(0.05, at(9000)), VoiceEndpoint.keepListening);
    expect(e.check(at(10000)), VoiceEndpoint.giveUp);
    expect(e.heardSpeech, isFalse);
  });

  test('caps a long turn', () {
    final e = VoiceEndpointer(startedAt: t0);
    e.add(0.9, at(0));
    expect(e.add(0.9, at(90000)), VoiceEndpoint.endTurn);
  });

  test('stop phrases end voice mode', () {
    expect(isVoiceModeStopPhrase('Stop.'), isTrue);
    expect(isVoiceModeStopPhrase('  End voice mode! '), isTrue);
    expect(isVoiceModeStopPhrase('stop the build'), isFalse);
  });
}
