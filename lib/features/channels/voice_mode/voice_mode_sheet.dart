import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../../shared/theme/buzz_icons.dart';
import '../../../shared/theme/theme.dart';
import '../../../shared/widgets/modal_presentation.dart';
import '../channel.dart';
import '../open_conversation.dart';
import 'voice_mode_controller.dart';
import 'voice_picker_sheet.dart';

/// Starts a spoken conversation in [channel]; closing the sheet ends it and
/// opens the channel it ended in, when a voice switch moved it.
Future<void> showVoiceModeSheet(
  BuildContext context,
  WidgetRef ref,
  Channel channel,
) async {
  final voice = ref.read(voiceModeProvider.notifier);
  unawaited(voice.start(channel));
  try {
    await showBuzzModalBottomSheet<void>(
      context: context,
      title: 'Voice mode',
      // Sized to its content: the default half-screen cap cut off the Voice
      // and End buttons once the spoken words were shown.
      isScrollControlled: true,
      builder: (_) => const VoiceModeSheet(),
    );
  } finally {
    await voice.stop();
  }
  // A voice "switch to" moved the conversation; land there, not back here.
  final last = voice.lastChannel;
  if (last != null && last.id != channel.id && context.mounted) {
    await openConversation(
      context,
      ConversationTarget(channel: last),
      replacing: true,
    );
  }
}

/// Shows where the spoken conversation is and the one control that fits.
class VoiceModeSheet extends HookConsumerWidget {
  const VoiceModeSheet({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final voice = ref.watch(voiceModeProvider);
    final notifier = ref.read(voiceModeProvider.notifier);
    final level = useValueListenable(notifier.level);
    final colors = context.colors;
    final (status, hint) = switch (voice.phase) {
      VoicePhase.off => ('Starting', null),
      VoicePhase.listening => (
        'Listening',
        'Talk, then pause to send. Say "switch to" a channel to move',
      ),
      VoicePhase.sending => ('Sending', null),
      VoicePhase.waiting => ('Waiting for a reply', 'Tap to talk again'),
      VoicePhase.speaking => ('Reading the reply', 'Tap to interrupt'),
      VoicePhase.paused => ('Paused', 'Tap to talk'),
      VoicePhase.failed => (
        voice.error ?? 'Voice mode stopped',
        'Tap to retry',
      ),
    };
    final (icon, action) = switch (voice.phase) {
      VoicePhase.listening => (BuzzIcons.arrowUp, notifier.sendNow),
      VoicePhase.sending || VoicePhase.off => (BuzzIcons.mic, null),
      // The mic is off while the agent works; show it paused.
      VoicePhase.waiting => (BuzzIcons.pause, notifier.talk),
      _ => (BuzzIcons.mic, notifier.talk),
    };
    final listening = voice.phase == VoicePhase.listening;
    final waiting = voice.phase == VoicePhase.waiting;
    final pulse = useAnimationController(
      duration: const Duration(milliseconds: 1400),
    );
    useEffect(() {
      if (waiting) {
        pulse.repeat(reverse: true);
      } else {
        pulse
          ..stop()
          ..value = 0;
      }
      return null;
    }, [waiting]);
    final breath = useAnimation(pulse);
    final ringScale = listening
        ? 1 + level * 0.35
        : waiting
        ? 1 + Curves.easeInOut.transform(breath) * 0.08
        : 1.0;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        Grid.gutter,
        Grid.xs,
        Grid.gutter,
        Grid.lg,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Semantics(
            liveRegion: true,
            child: Text(
              status,
              key: const ValueKey('voice-mode-status'),
              style: context.textTheme.titleMedium,
              textAlign: TextAlign.center,
            ),
          ),
          if (voice.channelName case final name?) ...[
            const SizedBox(height: Grid.half),
            Text(
              '#$name',
              key: const ValueKey('voice-mode-channel'),
              style: context.textTheme.bodyMedium,
            ),
          ],
          if (hint != null) ...[
            const SizedBox(height: Grid.half),
            Text(
              hint,
              style: context.textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
          ],
          const SizedBox(height: Grid.md),
          AnimatedScale(
            scale: ringScale,
            duration: const Duration(milliseconds: 90),
            child: SizedBox.square(
              dimension: 96,
              child: Material(
                shape: const CircleBorder(),
                color: listening ? colors.primary : colors.surfaceContainerHigh,
                child: InkWell(
                  key: const ValueKey('voice-mode-action'),
                  customBorder: const CircleBorder(),
                  onTap: action == null ? null : () => unawaited(action()),
                  child: Semantics(
                    button: true,
                    label: listening ? 'Send now' : 'Talk',
                    child: Center(
                      child: voice.phase == VoicePhase.sending
                          ? const CircularProgressIndicator()
                          : Icon(
                              icon,
                              key: ValueKey(
                                'voice-mode-icon-${voice.phase.name}',
                              ),
                              size: Grid.md,
                              color: listening
                                  ? colors.onPrimary
                                  : colors.onSurface,
                            ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          if (voice.heard case final heard?) ...[
            const SizedBox(height: Grid.md),
            Text(
              '“$heard”',
              key: const ValueKey('voice-mode-heard'),
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: context.textTheme.bodyMedium?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
          ],
          const SizedBox(height: Grid.sm),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              TextButton(
                key: const ValueKey('voice-mode-voice'),
                onPressed: () => showVoicePickerSheet(
                  context,
                  channelId: notifier.lastChannel?.id,
                ),
                child: const Text('Voice'),
              ),
              TextButton(
                key: const ValueKey('voice-mode-end'),
                onPressed: () => Navigator.of(context).maybePop(),
                child: const Text('End voice mode'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
