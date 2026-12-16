import 'dart:io';

import 'package:buzz/features/channels/composer_file_drop.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('test/composer_drop');
  final targets = <Object?>[];

  setUp(() {
    targets.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          targets.add(call.arguments);
          return null;
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  MethodCall dropCall(
    List<Map<String, Object?>> files, {
    required int generation,
  }) => MethodCall('didDrop', {'files': files, 'generation': generation});

  test('parses dropped files and fills missing names and types', () {
    final drop = ComposerFileDrop.parseDrop({
      'files': [
        {
          'path': '/tmp/a/report.pdf',
          'name': 'report.pdf',
          'mimeType': 'application/pdf',
        },
        {'path': '/tmp/b/blob'},
        {'path': ''},
        'junk',
      ],
      'failures': 2,
      'generation': 7,
    });

    expect(drop.files.map((file) => file.name), ['report.pdf', 'blob']);
    expect(drop.files.last.mimeType, 'application/octet-stream');
    expect(drop.failures, 2);
    expect(drop.generation, 7);
    expect(ComposerFileDrop.parseDrop(null).files, isEmpty);
    expect(ComposerFileDrop.parseDrop({'files': []}).generation, -1);
  });

  test(
    'publishes a new target generation on every registration change',
    () async {
      final fileDrop = ComposerFileDrop(channel: channel);
      final unregisterFirst = fileDrop.register((_) {});
      final unregisterSecond = fileDrop.register((_) {});
      unregisterFirst();
      unregisterFirst();
      unregisterSecond();
      await pumpEventQueue();
      expect(targets, [
        {'enabled': true, 'generation': 1},
        {'enabled': true, 'generation': 2},
        {'enabled': true, 'generation': 3},
        {'enabled': false, 'generation': 4},
      ]);
    },
  );

  test('routes a drop to the most recently registered composer', () async {
    final fileDrop = ComposerFileDrop(channel: channel);
    final first = <ComposerDrop>[];
    final second = <ComposerDrop>[];
    fileDrop.register(first.add);
    final unregisterSecond = fileDrop.register(second.add);

    await fileDrop.handleCall(
      dropCall([
        {'path': '/tmp/x.txt'},
      ], generation: fileDrop.generation),
    );
    expect(first, isEmpty);
    expect(second.single.files.single.path, '/tmp/x.txt');

    unregisterSecond();
    await fileDrop.handleCall(
      dropCall([
        {'path': '/tmp/y.txt'},
      ], generation: fileDrop.generation),
    );
    expect(first.single.files.single.path, '/tmp/y.txt');
  });

  test('deletes dropped copies nobody can take', () async {
    final root = Directory.systemTemp.createTempSync('composer-drop');
    addTearDown(() => root.deleteSync(recursive: true));
    File copy(String name) {
      final directory = Directory('${root.path}/composer-drops/$name')
        ..createSync(recursive: true);
      return File('${directory.path}/$name.txt')..writeAsStringSync('x');
    }

    final fileDrop = ComposerFileDrop(channel: channel);
    final orphan = copy('orphan');
    await fileDrop.handleCall(
      dropCall([
        {'path': orphan.path},
      ], generation: fileDrop.generation),
    );
    expect(orphan.parent.existsSync(), isFalse);

    final received = <ComposerDrop>[];
    fileDrop.register(received.add);
    final stale = copy('stale');
    await fileDrop.handleCall(
      dropCall([
        {'path': stale.path},
      ], generation: fileDrop.generation - 1),
    );
    expect(received, isEmpty);
    expect(stale.parent.existsSync(), isFalse);
    expect(Directory('${root.path}/composer-drops').existsSync(), isTrue);
  });
}
