import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:path/path.dart' as p;

/// A file the user dragged onto the app, copied into the app sandbox.
///
/// The receiving composer owns [path] and must delete it after use.
@immutable
class DroppedFile {
  final String path;
  final String name;
  final String mimeType;

  const DroppedFile({
    required this.path,
    required this.name,
    required this.mimeType,
  });
}

/// The result of one drag-and-drop operation.
@immutable
class ComposerDrop {
  final List<DroppedFile> files;

  /// Items the platform offered but could not copy or would not accept.
  final int failures;

  /// The drop target generation the platform accepted this drop under.
  final int generation;

  const ComposerDrop({
    required this.files,
    this.failures = 0,
    this.generation = 0,
  });
}

const _dropsDirectoryName = 'composer-drops';

/// Deletes the sandbox copies of [files] and their per-drop directories.
/// With [keepFiles], only directories already emptied are removed.
Future<void> deleteDroppedFiles(
  Iterable<DroppedFile> files, {
  bool keepFiles = false,
}) async {
  for (final file in files) {
    if (!keepFiles) {
      try {
        await File(file.path).delete();
      } on FileSystemException {
        // Already gone.
      }
    }
    await releaseDropDirectory(file.path);
  }
}

/// Removes the per-drop directory that held [path] once it is empty. Native
/// copies each file into its own directory under composer-drops; any other
/// path is left alone.
Future<void> releaseDropDirectory(String path) async {
  final directory = File(path).parent;
  if (p.basename(directory.parent.path) != _dropsDirectoryName) return;
  try {
    await directory.delete();
  } on FileSystemException {
    // Still holds a file the composer owns, or already gone.
  }
}

/// Routes native drag-and-drop file drops to the most recently registered
/// composer. The platform only accepts drops while a composer is registered.
///
/// Every registration change starts a new generation. A drop still loading
/// when the target changes (the user navigated, or the composer was covered)
/// comes back with the old generation and is deleted instead of attaching to
/// whatever composer is current by then.
class ComposerFileDrop {
  ComposerFileDrop({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel('buzz/composer_drop') {
    _channel.setMethodCallHandler(_handleCall);
  }

  final MethodChannel _channel;
  final _handlers = <ValueChanged<ComposerDrop>>[];
  var _generation = 0;

  @visibleForTesting
  int get generation => _generation;

  /// Registers [handler] as the active drop target until the returned
  /// callback is invoked.
  VoidCallback register(ValueChanged<ComposerDrop> handler) {
    _handlers.add(handler);
    _publish();
    return () {
      if (_handlers.remove(handler)) _publish();
    };
  }

  void dispose() => _channel.setMethodCallHandler(null);

  void _publish() {
    _generation++;
    unawaited(_setTarget(_handlers.isNotEmpty, _generation));
  }

  Future<void> _setTarget(bool enabled, int generation) async {
    try {
      await _channel.invokeMethod<void>('setTarget', {
        'enabled': enabled,
        'generation': generation,
      });
    } on MissingPluginException {
      // Platforms without native drop support.
    } on PlatformException {
      // Drop support is best effort.
    }
  }

  @visibleForTesting
  Future<void> handleCall(MethodCall call) => _handleCall(call);

  Future<void> _handleCall(MethodCall call) async {
    if (call.method != 'didDrop') return;
    final drop = parseDrop(call.arguments);
    if (_handlers.isEmpty || drop.generation != _generation) {
      await deleteDroppedFiles(drop.files);
      return;
    }
    _handlers.last(drop);
  }

  @visibleForTesting
  static ComposerDrop parseDrop(Object? arguments) {
    if (arguments is! Map) return const ComposerDrop(files: [], generation: -1);
    final rawFiles = arguments['files'];
    final failures = arguments['failures'];
    final generation = arguments['generation'];
    final files = <DroppedFile>[];
    if (rawFiles is List) {
      for (final raw in rawFiles) {
        if (raw is! Map) continue;
        final path = raw['path'];
        if (path is! String || path.isEmpty) continue;
        final name = raw['name'];
        final mimeType = raw['mimeType'];
        files.add(
          DroppedFile(
            path: path,
            name: name is String && name.isNotEmpty
                ? name
                : path.split(Platform.pathSeparator).last,
            mimeType: mimeType is String && mimeType.isNotEmpty
                ? mimeType
                : 'application/octet-stream',
          ),
        );
      }
    }
    return ComposerDrop(
      files: files,
      failures: failures is int ? failures : 0,
      generation: generation is int ? generation : -1,
    );
  }
}

final composerFileDropProvider = Provider<ComposerFileDrop>((ref) {
  final drop = ComposerFileDrop();
  ref.onDispose(drop.dispose);
  return drop;
});
