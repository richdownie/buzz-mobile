import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';

import '../../../shared/read_aloud/read_aloud.dart';
import '../../../shared/theme/buzz_icons.dart';
import '../../../shared/theme/theme.dart';
import '../../../shared/widgets/modal_presentation.dart';

/// Lets the user pick which installed voice reads replies aloud.
Future<void> showVoicePickerSheet(BuildContext context) {
  return showBuzzModalBottomSheet<void>(
    context: context,
    title: 'Voice',
    isScrollControlled: true,
    builder: (_) => const VoicePickerSheet(),
  );
}

class VoicePickerSheet extends HookWidget {
  const VoicePickerSheet({super.key});

  @override
  Widget build(BuildContext context) {
    final reload = useState(0);
    final voices = useMemoized(ReadAloudNotifier.voices, [reload.value]);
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
      await ReadAloudNotifier.setVoice(id);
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
          ListTile(
            key: const ValueKey('voice-picker-automatic'),
            title: const Text('Automatic'),
            subtitle: const Text('Best downloaded voice'),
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
