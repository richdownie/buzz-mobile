part of 'message_actions_test.dart';

void _messageActionsReadAloudTests() {
  testWidgets(
    'read aloud speaks a message, stops on request and yields to a huddle',
    (tester) async {
      const channel = MethodChannel('buzz/read_aloud');
      final spoken = <Object?>[];
      var stops = 0;
      Completer<void>? playing;
      var fail = false;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        if (call.method == 'stop') {
          stops++;
          playing?.complete();
          playing = null;
          return null;
        }
        if (fail) throw PlatformException(code: 'audio_session_failed');
        spoken.add((call.arguments as Map)['text']);
        playing = Completer<void>();
        await playing!.future;
        return null;
      });
      final harness = await _pumpMessageActionsPopover(
        tester,
        message: _message(),
        prefs: await _mockPrefs(),
      );
      void setHuddle(HuddleSessionPhase phase) =>
          harness.container.read(huddleSessionProvider.notifier).state =
              HuddleSessionState(phase: phase);
      Future<void> reopen() async {
        await tester.tap(
          find.byKey(const ValueKey('open-message-actions-popover')),
        );
        await tester.pumpAndSettle();
      }

      await tester.tap(find.text('Read aloud'));
      await tester.pumpAndSettle();
      expect(spoken, ['hello world.']);
      expect(find.byType(BottomSheet), findsNothing);

      await reopen();
      await tester.tap(find.text('Stop reading'));
      await tester.pumpAndSettle();
      expect(stops, 1);

      // Finishing on its own also returns the row to Read aloud.
      await reopen();
      await tester.tap(find.text('Read aloud'));
      await tester.pumpAndSettle();
      playing!.complete();
      await tester.pumpAndSettle();
      await reopen();
      await tester.tap(find.text('Read aloud'));
      await tester.pumpAndSettle();
      expect(spoken, hasLength(3));

      setHuddle(HuddleSessionPhase.connecting);
      await tester.pumpAndSettle();
      expect(stops, 2);
      await reopen();
      await tester.tap(find.text('Read aloud'));
      await tester.pumpAndSettle();
      expect(
        find.text('Leave the huddle to read messages aloud'),
        findsOneWidget,
      );
      expect(spoken, hasLength(3));

      setHuddle(HuddleSessionPhase.idle);
      fail = true;
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      await reopen();
      await tester.tap(find.text('Read aloud'));
      await tester.pumpAndSettle();
      expect(find.text('Could not read this message aloud'), findsOneWidget);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets('read aloud is offered only where the voice exists', (
    tester,
  ) async {
    await _pumpMessageActionsPopover(
      tester,
      message: _message(),
      prefs: await _mockPrefs(),
    );
    expect(find.text('Copy text'), findsOneWidget);
    expect(find.text('Read aloud'), findsNothing);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
}
