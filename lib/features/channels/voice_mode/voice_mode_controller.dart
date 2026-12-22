import 'dart:async';
import 'dart:io';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../../shared/huddle/huddle_session.dart';
import '../../../shared/read_aloud/read_aloud.dart';
import '../../../shared/profile/user_cache_provider.dart';
import '../../../shared/read_aloud/speech_text.dart';
import '../../../shared/relay/relay.dart';
import '../../../shared/transcription/device_transcription.dart';
import '../channel.dart';
import '../channel_management_provider.dart';
import '../channel_messages_provider.dart';
import '../channels_provider.dart';
import '../send_message_provider.dart';
import '../thread_replies_provider.dart';
import '../voice_note_recording.dart';
import 'voice_channel_switch.dart';
import 'voice_endpointer.dart';
import 'voice_mentions.dart';

/// Where a spoken conversation is in its turn.
enum VoicePhase {
  off,

  /// The microphone is open for the user's turn.
  listening,

  /// The turn is being transcribed on the device and sent.
  sending,

  /// The message is sent and no reply has arrived yet.
  waiting,

  /// A reply is being read aloud.
  speaking,

  /// Nobody spoke for a while; a tap opens the microphone again.
  paused,
  failed,
}

@immutable
class VoiceModeState {
  const VoiceModeState({
    this.channelId,
    this.channelName,
    this.phase = VoicePhase.off,
    this.heard,
    this.error,
  });

  final String? channelId;

  /// Name of the channel being talked to, shown and spoken on a switch.
  final String? channelName;
  final VoicePhase phase;

  /// The user's last sent turn, shown so a mishearing is visible.
  final String? heard;
  final String? error;

  bool get isActive => phase != VoicePhase.off;

  VoiceModeState copyWith({VoicePhase? phase, String? heard, String? error}) =>
      VoiceModeState(
        channelId: channelId,
        channelName: channelName,
        phase: phase ?? this.phase,
        heard: heard ?? this.heard,
        error: error,
      );
}

/// Sends one spoken turn and reports the published event's id.
typedef VoiceModeSend =
    Future<void> Function(
      Channel channel,
      String text,
      void Function(String eventId) onPublished,
    );

final voiceModeSendProvider = Provider<VoiceModeSend>((ref) {
  return (channel, text, onPublished) => ref
      .read(sendMessageProvider)
      .call(
        channelId: channel.id,
        content: text,
        channel: channel,
        beforePublish: (event) => onPublished(event.id),
      );
});

/// The conversation's loaded top-level events, as voice mode reads them.
final voiceModeTimelineProvider = Provider.autoDispose
    .family<List<NostrEvent>, String>(
      (ref, channelId) => ref.watch(
        channelMessagesProvider(
          channelId,
        ).select((messages) => messages.value ?? const <NostrEvent>[]),
      ),
    );

/// Replies in the thread under one of the user's spoken turns.
final voiceModeThreadProvider = Provider.autoDispose
    .family<List<NostrEvent>, ThreadRepliesArgs>(
      (ref, args) => ref.watch(threadLiveRepliesProvider(args)),
    );

final voiceModeProvider = NotifierProvider<VoiceModeNotifier, VoiceModeState>(
  VoiceModeNotifier.new,
);

/// A hands-free conversation in one channel: listen, send what was said,
/// read the replies aloud, then listen again. Speech is recognized and
/// spoken on the device.
class VoiceModeNotifier extends Notifier<VoiceModeState> {
  /// Microphone level for the listening animation, 0..1.
  final level = ValueNotifier<double>(0);

  int _session = 0;
  Channel? _channel;

  /// The channel voice mode was last in, kept after it ends so closing the
  /// sheet can open a channel switched to by voice.
  Channel? get lastChannel => _lastChannel;
  Channel? _lastChannel;
  String? _me;
  VoiceNoteRecorder? _recorder;
  StreamSubscription<double>? _levels;
  Timer? _tick;
  VoiceEndpointer? _endpointer;
  bool _ending = false;
  bool _draining = false;
  final _seen = <String>{};
  final _queue = <NostrEvent>[];
  final _subscriptions = <ProviderSubscription<Object?>>[];

  static bool get isSupported => ReadAloudNotifier.isSupported;

  @override
  VoiceModeState build() {
    ref.onDispose(() {
      _session++;
      _release();
      level.dispose();
      unawaited(ReadAloudNotifier.thinkingTone(false));
    });
    // A call owns the microphone and speaker.
    ref.listen(huddleSessionProvider.select((s) => s.isInSession), (_, inCall) {
      if (inCall && state.isActive) stop();
    });
    // A soft chime while the agent works, so silence does not feel stuck.
    listenSelf((previous, next) {
      final was = previous?.phase == VoicePhase.waiting;
      final now = next.phase == VoicePhase.waiting;
      if (was != now) unawaited(ReadAloudNotifier.thinkingTone(now));
    });
    return const VoiceModeState();
  }

  Future<void> start(Channel channel) async {
    await stop();
    final session = _session;
    _channel = channel;
    _lastChannel = channel;
    _me = ref.read(myPubkeyProvider);
    state = VoiceModeState(
      channelId: channel.id,
      channelName: channel.name,
      phase: VoicePhase.listening,
    );
    if (ref.read(huddleSessionProvider).isInSession) {
      _fail(session, 'Leave the huddle to use voice mode');
      return;
    }
    final available = await ref
        .read(deviceTranscriptionProvider)()
        .isAvailable()
        .catchError((_) => false);
    if (session != _session) return;
    if (!available) {
      _fail(session, 'Voice mode needs on-device dictation (iOS 26 or later)');
      return;
    }
    // Only messages that arrive from now on are read.
    final timeline = voiceModeTimelineProvider(channel.id);
    _seen.addAll(ref.read(timeline).map((event) => event.id));
    _subscriptions.add(
      ref.listen<List<NostrEvent>>(
        timeline,
        (_, events) => _onEvents(session, events),
      ),
    );
    unawaited(ReadAloudNotifier.keepAwake(true));
    await _listen(session);
  }

  Future<void> stop() async {
    _session++;
    final wasActive = state.isActive;
    _release();
    state = const VoiceModeState();
    if (wasActive) {
      await ref.read(readAloudProvider.notifier).stop();
      await ReadAloudNotifier.keepAwake(false);
    }
  }

  /// Opens the microphone now, cutting off any reply being read.
  Future<void> talk() async {
    final session = _session;
    if (!state.isActive || state.phase == VoicePhase.listening) return;
    if (state.phase == VoicePhase.sending) return;
    _queue.clear();
    _draining = false;
    if (state.phase == VoicePhase.speaking) {
      // Leaving speaking first tells the drain loop it was interrupted.
      state = state.copyWith(phase: VoicePhase.listening);
      await ref.read(readAloudProvider.notifier).stop();
    }
    if (session != _session) return;
    await _listen(session);
  }

  /// Ends the user's turn without waiting for the pause.
  Future<void> sendNow() async {
    if (state.phase != VoicePhase.listening) return;
    await _finishTurn(_session);
  }

  Future<void> _listen(int session) async {
    _stopMicrophone();
    state = state.copyWith(phase: VoicePhase.listening);
    final recorder = ref.read(voiceNoteRecorderFactoryProvider)();
    _recorder = recorder;
    _ending = false;
    try {
      await recorder.start();
    } catch (error) {
      debugPrint('voice mode microphone failed: $error');
      _fail(session, 'Buzz needs microphone access for voice mode');
      return;
    }
    if (session != _session || !identical(_recorder, recorder)) {
      unawaited(recorder.cancel().then((_) => recorder.dispose()));
      return;
    }
    final endpointer = VoiceEndpointer(startedAt: clock.now());
    _endpointer = endpointer;
    void decide(VoiceEndpoint endpoint) {
      if (session != _session || !identical(_recorder, recorder)) return;
      switch (endpoint) {
        case VoiceEndpoint.keepListening:
          break;
        case VoiceEndpoint.endTurn:
          unawaited(_finishTurn(session));
        case VoiceEndpoint.giveUp:
          _stopMicrophone();
          state = state.copyWith(phase: VoicePhase.paused);
          _drain(session);
      }
    }

    _levels = recorder.levels.listen((value) {
      level.value = value;
      decide(endpointer.add(value, clock.now()));
    });
    _tick = Timer.periodic(
      const Duration(milliseconds: 250),
      (_) => decide(endpointer.check(clock.now())),
    );
    // A reply that came in while the microphone was opening.
    _drain(session);
  }

  Future<void> _finishTurn(int session) async {
    final recorder = _recorder;
    if (recorder == null || _ending) return;
    _ending = true;
    _levels?.cancel();
    _tick?.cancel();
    level.value = 0;
    state = state.copyWith(phase: VoicePhase.sending);
    String text;
    try {
      final recording = await recorder.stop();
      final transcriber = ref.read(deviceTranscriptionProvider)();
      final path = recording.file.path;
      try {
        text = await transcriber.transcribe(path);
      } finally {
        unawaited(_deleteQuietly(path));
      }
    } catch (error) {
      debugPrint('voice mode transcription failed: $error');
      if (session == _session) await _listen(session);
      return;
    } finally {
      unawaited(recorder.dispose());
      if (identical(_recorder, recorder)) _recorder = null;
    }
    if (session != _session) return;
    if (text.isEmpty) {
      await _listen(session);
      return;
    }
    if (isVoiceModeStopPhrase(text)) {
      await stop();
      return;
    }
    if (voiceSwitchTarget(text) case final target?) {
      final strict = text.trim().toLowerCase().startsWith('switch');
      if (await _switchChannel(session, target, strict: strict)) return;
      if (session != _session) return;
    }
    text = voiceMentionText(text, await _memberNames(_channel!.id));
    if (session != _session) return;
    state = state.copyWith(phase: VoicePhase.sending, heard: text);
    try {
      await ref.read(voiceModeSendProvider)(_channel!, text, (eventId) {
        if (session != _session) return;
        _seen.add(eventId);
        final thread = voiceModeThreadProvider(
          ThreadRepliesArgs(channelId: _channel!.id, rootId: eventId),
        );
        _subscriptions.add(
          ref.listen<List<NostrEvent>>(
            thread,
            (_, events) => _onEvents(session, events),
          ),
        );
      });
    } catch (error) {
      debugPrint('voice mode send failed: $error');
      _fail(session, 'Could not send. Check the connection and try again');
      return;
    }
    if (session != _session) return;
    state = state.copyWith(phase: VoicePhase.waiting);
    _drain(session);
  }

  /// Display names of the channel's members, for spoken call-outs.
  Future<List<String>> _memberNames(String channelId) async {
    try {
      final members = await ref.read(channelMembersProvider(channelId).future);
      final cache = ref.read(userCacheProvider);
      return [
        for (final member in members)
          ?(cache[member.pubkey.toLowerCase()]?.displayName ??
              member.displayName),
      ];
    } catch (error) {
      debugPrint('voice mode member names failed: $error');
      return const [];
    }
  }

  /// Moves the conversation to another joined channel, said by name.
  ///
  /// False when [target] names no channel and the words should be sent as
  /// an ordinary message ("go to bed"); only "switch to" always counts.
  Future<bool> _switchChannel(
    int session,
    String target, {
    required bool strict,
  }) async {
    final channels = ref.read(channelsProvider).value ?? const <Channel>[];
    final match = matchVoiceChannel(target, channels);
    if (match == null && !strict) return false;
    if (match == null || match.id == _channel?.id) {
      final line = match == null
          ? 'I could not find a channel called $target.'
          : 'You are already in ${match.name}.';
      if (await _say(session, line)) await _listen(session);
      return true;
    }
    final spoken = match.name.replaceAll(RegExp(r'[-_]+'), ' ');
    if (await _say(session, 'Switching to $spoken.')) await start(match);
    return true;
  }

  /// Speaks [line]; false when the user cut in or voice mode ended.
  Future<bool> _say(int session, String line) async {
    if (session != _session) return false;
    _stopMicrophone();
    state = state.copyWith(phase: VoicePhase.speaking);
    await ref
        .read(readAloudProvider.notifier)
        .read('voice-mode-${clock.now().microsecondsSinceEpoch}', line);
    return session == _session && state.phase == VoicePhase.speaking;
  }

  void _onEvents(int session, List<NostrEvent> events) {
    if (session != _session) return;
    for (final event in events) {
      if (!_seen.add(event.id)) continue;
      if (event.pubkey == _me ||
          !EventKind.channelMessageEventKinds.contains(event.kind) ||
          speechText(event.content).isEmpty) {
        continue;
      }
      _queue.add(event);
    }
    _drain(session);
  }

  /// Reads queued replies when the conversation is ready to hear them.
  void _drain(int session) {
    if (_queue.isEmpty || _draining) return;
    final phase = state.phase;
    final interruptible =
        phase == VoicePhase.waiting ||
        phase == VoicePhase.paused ||
        // Before the user starts talking, a reply still takes the turn.
        (phase == VoicePhase.listening &&
            !_ending &&
            _endpointer?.heardSpeech == false);
    if (!interruptible) return;
    unawaited(_speakQueue(session));
  }

  Future<void> _speakQueue(int session) async {
    _draining = true;
    _stopMicrophone();
    try {
      while (_queue.isNotEmpty && session == _session) {
        final event = _queue.removeAt(0);
        state = state.copyWith(phase: VoicePhase.speaking);
        final result = await ref
            .read(readAloudProvider.notifier)
            .read(event.id, event.content, speaker: event.pubkey);
        if (session != _session || state.phase != VoicePhase.speaking) {
          return;
        }
        if (result == ReadAloudResult.inCall) {
          await stop();
          return;
        }
        // Agents often follow a short note with the full answer.
        if (_queue.isEmpty) {
          await Future<void>.delayed(const Duration(milliseconds: 800));
        }
      }
    } finally {
      _draining = false;
    }
    if (session != _session || state.phase != VoicePhase.speaking) return;
    await _listen(session);
  }

  void _fail(int session, String message) {
    if (session != _session) return;
    _stopMicrophone();
    state = state.copyWith(phase: VoicePhase.failed, error: message);
  }

  void _stopMicrophone() {
    _levels?.cancel();
    _levels = null;
    _tick?.cancel();
    _tick = null;
    _endpointer = null;
    level.value = 0;
    final recorder = _recorder;
    _recorder = null;
    if (recorder != null) {
      unawaited(
        recorder.cancel().then((_) => recorder.dispose(), onError: (_) {}),
      );
    }
  }

  void _release() {
    _stopMicrophone();
    for (final subscription in _subscriptions) {
      subscription.close();
    }
    _subscriptions.clear();
    _queue.clear();
    _seen.clear();
    _draining = false;
    _ending = false;
    _channel = null;
  }
}

Future<void> _deleteQuietly(String path) async {
  try {
    final file = File(path);
    if (await file.exists()) await file.delete();
  } catch (_) {}
}
