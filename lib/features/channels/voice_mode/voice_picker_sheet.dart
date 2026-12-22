import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../../shared/read_aloud/read_aloud.dart';
import '../../../shared/relay/relay.dart';
import '../../../shared/theme/buzz_icons.dart';
import '../../../shared/theme/theme.dart';
import '../../../shared/widgets/modal_presentation.dart';
import '../channel_identity_names_provider.dart';
import '../channel_management_provider.dart';

/// Lets the user pick which installed voice reads replies aloud, for
/// everyone or for one member of [channelId].
Future<void> showVoicePickerSheet(BuildContext context, {String? channelId}) {
  return showBuzzModalBottomSheet<void>(
    context: context,
    title: 'Voice',
    isScrollControlled: true,
    builder: (_) => VoicePickerSheet(channelId: channelId),
  );
}

class VoicePickerSheet extends HookConsumerWidget {
  const VoicePickerSheet({super.key, this.channelId});

  /// The conversation whose members can each get a voice of their own.
  final String? channelId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final reload = useState(0);
    // Null picks the voice for everyone without one of their own.
    final speaker = useState<String?>(null);
    final agents = channelId == null
        ? const <(String, String)>[]
        : ref.watch(_voiceSpeakersProvider(channelId!));
    final voices = useMemoized(
      () => ReadAloudNotifier.voices(speaker: speaker.value),
      [reload.value, speaker.value],
    );
    final snapshot = useFuture(voices);
    final colors = context.colors;
    final list = snapshot.data;
    if (list == null) {
      return const Padding(
        padding: EdgeInsets.all(Grid.lg),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    final automatic = !list.any((voice) => voice.selected);
    Future<void> choose(String? id) async {
      await ReadAloudNotifier.setVoice(id, speaker: speaker.value);
      reload.value++;
    }

    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.7,
      ),
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.only(bottom: Grid.lg),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              Grid.gutter,
              0,
              Grid.gutter,
              Grid.xs,
            ),
            child: Text(
              'More voices: Settings > Accessibility > Read & Speak > Voices. '
              'Premium voices sound the most natural.',
              style: context.textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
          ),
          if (agents.isNotEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: Grid.gutter),
              child: Wrap(
                spacing: Grid.xs,
                children: [
                  ChoiceChip(
                    key: const ValueKey('voice-picker-speaker-everyone'),
                    label: const Text('Everyone'),
                    selected: speaker.value == null,
                    onSelected: (_) => speaker.value = null,
                  ),
                  for (final (pubkey, name) in agents)
                    ChoiceChip(
                      key: ValueKey('voice-picker-speaker-$pubkey'),
                      label: Text(name),
                      selected: speaker.value == pubkey,
                      onSelected: (_) => speaker.value = pubkey,
                    ),
                ],
              ),
            ),
          ListTile(
            key: const ValueKey('voice-picker-automatic'),
            title: const Text('Automatic'),
            subtitle: Text(
              speaker.value == null
                  ? 'Best downloaded voice'
                  : 'A voice no one else is using',
            ),
            trailing: automatic ? const Icon(BuzzIcons.check) : null,
            onTap: () => choose(null),
          ),
          for (final voice in list)
            ListTile(
              key: ValueKey('voice-picker-${voice.id}'),
              title: Text(voice.name),
              subtitle: Text('${voice.quality} · ${voice.language}'),
              trailing: voice.selected ? const Icon(BuzzIcons.check) : null,
              onTap: () => choose(voice.id),
            ),
        ],
      ),
    );
  }
}

/// The channel's other members as (pubkey, name), by name.
final _voiceSpeakersProvider = Provider.autoDispose
    .family<List<(String, String)>, String>((ref, channelId) {
      final members =
          ref.watch(channelMembersProvider(channelId)).asData?.value ??
          const <ChannelMember>[];
      final names = ref.watch(channelIdentityNamesProvider(channelId));
      final me = ref.watch(myPubkeyProvider)?.toLowerCase();
      final speakers = [
        for (final member in members)
          if (member.pubkey.toLowerCase() != me)
            (member.pubkey.toLowerCase(), names.labelFor(member.pubkey)),
      ];
      return speakers..sort((a, b) => a.$2.compareTo(b.$2));
    });
