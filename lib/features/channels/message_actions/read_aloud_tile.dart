part of '../message_actions.dart';

class _ReadAloudTile extends ConsumerWidget {
  final TimelineMessage message;

  /// Captured from the page, since the sheet closes before reading ends.
  final ScaffoldMessengerState? messenger;

  const _ReadAloudTile({required this.message, required this.messenger});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final reading = ref.watch(
      readAloudProvider.select((messageId) => messageId == message.id),
    );
    return ListTile(
      leading: AppListRowIcon(reading ? BuzzIcons.volumeX : BuzzIcons.volume2),
      title: Text(reading ? 'Stop reading' : 'Read aloud'),
      onTap: () {
        if (!_selectMessageAction(context)) return;
        final readAloud = ref.read(readAloudProvider.notifier);
        unawaited(reading ? readAloud.stop() : _read(readAloud));
      },
    );
  }

  Future<void> _read(ReadAloudNotifier readAloud) async {
    final notice = switch (await readAloud.read(message.id, message.content)) {
      ReadAloudResult.done => null,
      ReadAloudResult.nothingToRead => 'There is no text to read',
      ReadAloudResult.inCall => 'Leave the huddle to read messages aloud',
      ReadAloudResult.failed => 'Could not read this message aloud',
    };
    final messenger = this.messenger;
    if (notice == null || messenger == null || !messenger.mounted) return;
    messenger.showFeedbackSnackBar(
      SnackBar(content: Text(notice)),
      kind: ToastKind.error,
    );
  }
}
