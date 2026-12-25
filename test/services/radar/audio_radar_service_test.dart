import 'dart:async';
import 'package:audio_session/audio_session.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:streeteye_test/services/radar/audio_radar_service.dart';

const _tts = MethodChannel('flutter_tts');

/// Records when other apps' music is lowered and restored.
class _Session extends Fake implements AudioSession {
  _Session(this.log);

  final List<String> log;
  bool broken = false;

  /// Holds back "restore" until completed.
  Completer<void>? restoreGate;

  @override
  Future<void> configure(AudioSessionConfiguration configuration) async {}

  @override
  Future<bool> setActive(
    bool active, {
    AVAudioSessionSetActiveOptions? avAudioSessionSetActiveOptions,
    AndroidAudioFocusGainType? androidAudioFocusGainType,
    AndroidAudioAttributes? androidAudioAttributes,
    bool? androidWillPauseWhenDucked,
    AudioSessionConfiguration fallbackConfiguration = const AudioSessionConfiguration.music(),
  }) async {
    if (broken) throw PlatformException(code: 'audio');
    if (!active) await restoreGate?.future;
    log.add(active ? 'duck' : 'restore');
    return true;
  }
}

void main() {
  final messenger = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  late List<String> log;
  late _Session session;
  late AudioRadarService audio;

  /// What the fake engine does with a sentence. By default it accepts it.
  late Future<Object?> Function(String text) onSpeak;
  late bool languageFails;

  setUp(() {
    log = [];
    session = _Session(log);
    onSpeak = (_) async => 1;
    languageFails = false;
    messenger.setMockMethodCallHandler(_tts, (call) async {
      if (call.method == 'setLanguage' && languageFails) throw PlatformException(code: 'lang');
      if (call.method != 'speak') return 1;
      log.add(call.arguments as String);
      return onSpeak(call.arguments as String);
    });
    addTearDown(() => messenger.setMockMethodCallHandler(_tts, null));
    audio = AudioRadarService(openSession: () async => session);
  });

  /// Sends an event from the engine, such as `speak.onComplete`.
  Future<void> engine(String event, [Object? arguments = true]) async {
    await messenger.handlePlatformMessage(
      _tts.name,
      _tts.codec.encodeMethodCall(MethodCall(event, arguments)),
      (_) {},
    );
    await pumpEventQueue();
  }

  Future<void> enqueue(List<String> texts) async {
    texts.forEach(audio.enqueue);
    await pumpEventQueue();
  }

  test('reads sentences one after another and restores the music after each', () async {
    await audio.init();
    await enqueue(['1', '2']);
    expect(log, ['duck', '1']);
    await engine('speak.onComplete');
    expect(log, ['duck', '1', 'restore', 'duck', '2']);
    await engine('speak.onComplete');
    expect(log, ['duck', '1', 'restore', 'duck', '2', 'restore']);
  });

  for (final event in ['speak.onError', 'speak.onCancel']) {
    test('keeps reading after $event', () async {
      await audio.init();
      await enqueue(['1']);
      await engine(event, 'Error from TextToSpeech (speak) - -5');
      expect(log, ['duck', '1', 'restore']);

      await enqueue(['2', '3']);
      await engine('speak.onComplete');
      await engine('speak.onComplete');
      expect(log.skip(3), ['duck', '2', 'restore', 'duck', '3', 'restore']);
    });
  }

  test('keeps reading after speak() throws', () async {
    onSpeak = (text) async => text == '1' ? throw PlatformException(code: 'tts') : 1;
    await audio.init();
    await enqueue(['1', '2']);
    expect(log, ['duck', '1', 'restore', 'duck', '2']);
  });

  testWidgets('keeps reading after the engine never answers', (tester) async {
    onSpeak = (text) => text == '1' ? Completer<Object?>().future : Future.value(1);
    await audio.init();
    audio
      ..enqueue('1')
      ..enqueue('2');
    await tester.pump(const Duration(seconds: 4));
    expect(log, ['duck', '1']);
    await tester.pump(const Duration(seconds: 2));
    expect(log, ['duck', '1', 'restore', 'duck', '2']);
  });

  test('keeps reading when the audio session fails', () async {
    session.broken = true;
    await audio.init();
    await enqueue(['1', '2']);
    await engine('speak.onComplete');
    expect(log, ['1', '2']);
  });

  test('keeps reading when a setup step fails', () async {
    languageFails = true;
    await expectLater(audio.init(), throwsA(isA<PlatformException>()));
    await enqueue(['1', '2']);
    await engine('speak.onComplete');
    expect(log.where((e) => e == '1' || e == '2'), ['1', '2']);
  });

  test('never starts a sentence while the previous one is still ending', () async {
    await audio.init();
    await enqueue(['1']);
    final gate = session.restoreGate = Completer<void>();
    await engine('speak.onError', 'error');
    await engine('speak.onCancel');
    await enqueue(['2', '3']);
    expect(log, ['duck', '1']);

    gate.complete();
    await pumpEventQueue();
    expect(log, ['duck', '1', 'restore', 'duck', '2']);
  });
}
