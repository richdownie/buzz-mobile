/// What the microphone loop should do after a level sample or a tick.
enum VoiceEndpoint { keepListening, endTurn, giveUp }

/// Decides when a spoken turn is over from microphone levels alone, so no
/// audio leaves the device before the user stops talking.
///
/// Levels are the recorder's normalized 0..1 meter. A turn ends after
/// [endSilence] of quiet that follows speech, or at [maxTurn]. With no speech
/// at all for [noSpeech], listening gives up.
class VoiceEndpointer {
  VoiceEndpointer({
    required DateTime startedAt,
    this.speechLevel = 0.15,
    this.endSilence = const Duration(milliseconds: 1600),
    this.noSpeech = const Duration(seconds: 10),
    this.maxTurn = const Duration(seconds: 90),
  }) : _startedAt = startedAt;

  final double speechLevel;
  final Duration endSilence;
  final Duration noSpeech;
  final Duration maxTurn;
  final DateTime _startedAt;
  DateTime? _quietSince;
  bool _heardSpeech = false;

  bool get heardSpeech => _heardSpeech;

  VoiceEndpoint add(double level, DateTime at) {
    if (level >= speechLevel) {
      _heardSpeech = true;
      _quietSince = null;
    } else if (_heardSpeech) {
      _quietSince ??= at;
    }
    return check(at);
  }

  VoiceEndpoint check(DateTime at) {
    final elapsed = at.difference(_startedAt);
    if (!_heardSpeech) {
      return elapsed >= noSpeech
          ? VoiceEndpoint.giveUp
          : VoiceEndpoint.keepListening;
    }
    if (elapsed >= maxTurn) return VoiceEndpoint.endTurn;
    final quietSince = _quietSince;
    if (quietSince != null && at.difference(quietSince) >= endSilence) {
      return VoiceEndpoint.endTurn;
    }
    return VoiceEndpoint.keepListening;
  }
}

/// Spoken phrases that end voice mode instead of being sent.
bool isVoiceModeStopPhrase(String text) {
  final words = text
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z ]'), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  return const {
    'stop',
    'stop voice mode',
    'end voice mode',
    'exit voice mode',
    'goodbye',
    'bye',
  }.contains(words);
}
