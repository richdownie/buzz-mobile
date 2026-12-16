part of '../compose_bar.dart';

const _droppedImageMimeTypes = {
  'image/jpeg',
  'image/png',
  'image/gif',
  'image/webp',
  'image/heic',
  'image/heif',
};

/// Images and videos take the sanitizing media paths; everything else uploads
/// as a generic file attachment.
DraftAttachmentKind _droppedAttachmentKind(String? mimeType) {
  final normalized = mimeType?.toLowerCase() ?? '';
  if (_droppedImageMimeTypes.contains(normalized)) {
    return DraftAttachmentKind.image;
  }
  if (normalized == 'video/mp4' || normalized == 'video/quicktime') {
    return DraftAttachmentKind.video;
  }
  return DraftAttachmentKind.file;
}

class _ComposerDropRouteAware extends RouteAware {
  _ComposerDropRouteAware(this.onChanged);

  final VoidCallback onChanged;

  @override
  void didPushNext() => onChanged();

  @override
  void didPopNext() => onChanged();
}

/// Makes this composer the target for files dropped onto the app (iOS only)
/// while its route is on top and it isn't locked. Re-registering on a draft
/// scope change starts a new drop generation, so a drop still loading when
/// the user moves to another conversation is discarded, not misdelivered.
void _useComposerFileDrop({
  required BuildContext context,
  required WidgetRef ref,
  required bool interactionLocked,
  required String draftKey,
  required String draftIdentity,
  required _DraftAttachments attachments,
  required bool Function() rejectsAttachment,
  required ObjectRef<_ComposerVoiceNote> voiceNote,
  required ValueNotifier<String?> uploadError,
  required ObjectRef<int> draftRevision,
  required Future<void> Function(Future<void> Function()) prepare,
}) {
  // A sheet on the root navigator covers a composer in a nested conversation
  // navigator without changing its own route, so every enclosing route must
  // be on top. Their observers rebuild this composer when that changes.
  ModalRoute.of(context);
  final routes = <ModalRoute<dynamic>>[];
  BuildContext? routeContext = context;
  while (routeContext != null) {
    if (ModalRoute.of(routeContext) case final route?) routes.add(route);
    routeContext = routeContext
        .findAncestorStateOfType<NavigatorState>()
        ?.context;
  }
  final coverChanges = useState(0);
  final routeAware = useMemoized(
    () => _ComposerDropRouteAware(() {
      if (context.mounted) coverChanges.value++;
    }),
  );
  useEffect(() {
    for (final route in routes) {
      appRouteObserver.subscribe(routeAware, route);
    }
    return () => appRouteObserver.unsubscribe(routeAware);
  }, [routeAware, ...routes]);
  final accepting =
      defaultTargetPlatform == TargetPlatform.iOS &&
      routes.every((route) => route.isCurrent) &&
      !interactionLocked;
  final accept = useRef<ValueChanged<ComposerDrop>?>(null);
  accept.value = (drop) => unawaited(
    prepare(
      () => _acceptComposerDrop(
        context,
        drop,
        attachments,
        rejectsAttachment,
        voiceNote,
        uploadError,
        draftRevision,
      ),
    ),
  );
  final fileDrop = ref.watch(composerFileDropProvider);
  useEffect(() {
    if (!accepting) return null;
    return fileDrop.register((drop) => accept.value!(drop));
  }, [fileDrop, accepting, draftKey, draftIdentity]);
}

Future<void> _acceptComposerDrop(
  BuildContext context,
  ComposerDrop drop,
  _DraftAttachments attachments,
  bool Function() rejectsAttachment,
  ObjectRef<_ComposerVoiceNote> voiceNote,
  ValueNotifier<String?> uploadError,
  ObjectRef<int> draftRevision,
) async {
  final owned = <XFile>[];
  var queued = false;
  try {
    if (!context.mounted) return;
    if (drop.files.isEmpty) {
      if (drop.failures > 0) uploadError.value = 'Unable to read dropped file.';
      return;
    }
    if (rejectsAttachment()) {
      uploadError.value = "Files can't be attached right now.";
      return;
    }
    if (_rejectsNonVoiceAttachment(voiceNote.value, attachments, uploadError) ||
        !attachments.accepts(drop.files.length)) {
      return;
    }
    // Move each copy into the draft's own storage, as a camera capture is,
    // keeping the dropped file's name.
    for (final file in drop.files) {
      final dropped = XFile(
        file.path,
        name: file.name,
        mimeType: file.mimeType,
      );
      owned.add(
        attachments.queuedEdit
            ? dropped
            : await attachments.files.adopt(attachments.scope, dropped),
      );
    }
    queued =
        context.mounted &&
        !rejectsAttachment() &&
        _queueDroppedFiles(
          owned,
          voiceNote.value,
          attachments,
          uploadError,
          draftRevision,
        );
    if (queued && drop.failures > 0 && uploadError.value == null) {
      uploadError.value = drop.failures == 1
          ? 'One dropped file could not be attached.'
          : '${drop.failures} dropped files could not be attached.';
    }
  } catch (error) {
    if (context.mounted) uploadError.value = _formatUploadError(error);
  } finally {
    if (!queued) {
      for (final file in owned) {
        await _deleteXFile(file);
      }
    }
    // A queued file the draft could not adopt stays where it is, owned by
    // the composer; everything else of this drop goes now.
    await deleteDroppedFiles(drop.files, keepFiles: queued);
  }
}

bool _queueDroppedFiles(
  List<XFile> files,
  _ComposerVoiceNote voiceNote,
  _DraftAttachments attachments,
  ValueNotifier<String?> uploadError,
  ObjectRef<int> draftRevision,
) {
  if (files.isEmpty ||
      _rejectsNonVoiceAttachment(voiceNote, attachments, uploadError)) {
    return false;
  }
  draftRevision.value += 1;
  uploadError.value = null;
  attachments.add([
    for (final file in files)
      _PendingAttachment(
        file: file,
        kind: _droppedAttachmentKind(file.mimeType),
        deleteAfterUse: true,
      ),
  ]);
  return true;
}
