import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../huddle/huddle_session.dart';
import 'speech_text.dart';

enum ReadAloudResult { done, nothingToRead, inCall, failed }

/// One of the phone's installed speech voices.
class ReadAloudVoice {
  const ReadAloudVoice({
    required this.id,
    required this.name,
    required this.language,
    required this.quality,
    required this.selected,
  });

  factory ReadAloudVoice.fromMap(Map<Object?, Object?> map) => ReadAloudVoice(
    id: map['id']! as String,
    name: map['name']! as String,
    language: map['language']! as String,
    quality: map['quality']! as String,
    selected: map['selected'] == true,
  );

  final String id;
  final String name;
  final String language;
  final String quality;
  final bool selected;
}

/// The id of the message being read aloud, or null when silent.
final readAloudProvider = NotifierProvider<ReadAloudNotifier, String?>(
  ReadAloudNotifier.new,
);

/// Reads one message at a time with the iPhone's built-in voice.
class ReadAloudNotifier extends Notifier<String?> {
  static const _channel = MethodChannel('buzz/read_aloud');
  int _request = 0;

  static bool get isSupported => defaultTargetPlatform == TargetPlatform.iOS;

  @override
  String? build() {
    // A call owns the microphone and speaker.
    ref.listen(huddleSessionProvider.select((s) => s.isInSession), (_, inCall) {
      if (inCall && state != null) stop();
    });
    return null;
  }

  /// Completes when the message has been read, stopped or replaced.
  ///
  /// [speaker] is who wrote it; each speaker keeps a voice of their own.
  Future<ReadAloudResult> read(
    String messageId,
    String markdown, {
    String? speaker,
  }) async {
    if (ref.read(huddleSessionProvider).isInSession) {
      return ReadAloudResult.inCall;
    }
    final text = speechText(markdown);
    if (text.isEmpty) return ReadAloudResult.nothingToRead;
    final request = ++_request;
    state = messageId;
    try {
      await _channel.invokeMethod<void>('speak', {
        'text': text,
        'speaker': ?speaker?.toLowerCase(),
      });
      return ReadAloudResult.done;
    } on PlatformException catch (error) {
      debugPrint('read aloud failed: ${error.code}');
      return ReadAloudResult.failed;
    } finally {
      // A newer message may already be playing.
      if (ref.mounted && request == _request) state = null;
    }
  }

  /// Keeps the screen on while a spoken conversation is running.
  static Future<void> keepAwake(bool on) async {
    try {
      await _channel.invokeMethod<void>('keepAwake', {'on': on});
    } on PlatformException catch (error) {
      debugPrint('keep awake failed: ${error.code}');
    }
  }

  /// Plays a soft repeating chime while voice mode waits for a reply.
  static Future<void> thinkingTone(bool on) async {
    if (!isSupported) return;
    try {
      await _channel.invokeMethod<void>('thinkingTone', {'on': on});
    } on PlatformException catch (error) {
      debugPrint('thinking tone failed: ${error.code}');
    }
  }

  /// Installed voices in the phone's language, best quality first.
  ///
  /// With [speaker], the marked voice is the one picked for that speaker.
  static Future<List<ReadAloudVoice>> voices({String? speaker}) async {
    if (!isSupported) return const [];
    try {
      final list =
          await _channel.invokeListMethod<Object?>('voices', {
            'speaker': ?speaker?.toLowerCase(),
          }) ??
          [];
      return [
        for (final item in list)
          if (item is Map) ReadAloudVoice.fromMap(item),
      ];
    } on PlatformException catch (error) {
      debugPrint('read aloud voices failed: ${error.code}');
      return const [];
    }
  }

  /// Saves the voice to read with; null goes back to the automatic pick.
  ///
  /// With [speaker], the voice is for that speaker alone.
  static Future<void> setVoice(String? id, {String? speaker}) async {
    try {
      await _channel.invokeMethod<void>('setVoice', {
        'id': id ?? '',
        'speaker': ?speaker?.toLowerCase(),
      });
    } on PlatformException catch (error) {
      debugPrint('read aloud set voice failed: ${error.code}');
    }
  }

  Future<void> stop() async {
    _request++;
    state = null;
    try {
      await _channel.invokeMethod<void>('stop');
    } on PlatformException catch (error) {
      debugPrint('read aloud stop failed: ${error.code}');
    }
  }
}
