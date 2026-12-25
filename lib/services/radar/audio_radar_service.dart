import 'dart:async';
import 'dart:collection';
import 'package:audio_session/audio_session.dart';
import 'package:flutter_tts/flutter_tts.dart';
import '../monitoring/app_monitor.dart';
import 'radar_models.dart';

class AudioRadarService {
  AudioRadarService({Future<AudioSession> Function()? openSession})
      : _openSession = openSession ?? (() => AudioSession.instance);

  /// The engine accepts a sentence almost at once. On Android a refused sentence
  /// gets no answer and no event at all, so waiting longer would never end.
  static const _speakTimeout = Duration(seconds: 5);

  final Future<AudioSession> Function() _openSession;
  final FlutterTts _tts = FlutterTts();
  final Queue<String> _queue = Queue<String>();
  bool _isSpeaking = false;

  /// Completes when the current sentence is finished, failed, or cancelled.
  Completer<void>? _sentence;
  AudioSession? _session;

  Future<void> init() async {
    // First, so that alerts keep playing even if a later step fails.
    _tts.setCompletionHandler(_endSentence);
    _tts.setCancelHandler(_endSentence);
    _tts.setErrorHandler((_) => _endSentence());

    _session = await _openSession();
    await _session!.configure(const AudioSessionConfiguration(
      avAudioSessionCategory: AVAudioSessionCategory.playback,
      avAudioSessionCategoryOptions: AVAudioSessionCategoryOptions.duckOthers,
      androidAudioAttributes: AndroidAudioAttributes(
        contentType: AndroidAudioContentType.speech,
        usage: AndroidAudioUsage.assistanceNavigationGuidance,
      ),
      androidAudioFocusGainType: AndroidAudioFocusGainType.gainTransientMayDuck,
    ));

    await _tts.setLanguage('vi-VN');
    await _tts.setSpeechRate(0.52);
    await _tts.setVolume(1.0);
  }

  void speakHazard(HazardPoint h) {
    final label = switch (h.type) {
      'pothole' => 'ổ gà',
      'roadwork' => 'công trình đang thi công',
      'flood' => 'đoạn đường ngập nước',
      _ => 'điểm nguy hiểm',
    };
    AppMonitor.ttsAlertTriggered(h.type);
    enqueue('Chú ý, phía trước có $label.');
  }

  void enqueue(String text) {
    _queue.add(text);
    if (!_isSpeaking) unawaited(_processQueue());
  }

  /// Reads the queue one sentence at a time. A failed sentence is skipped: by the
  /// time it could be read again the hazard may be behind the rider.
  Future<void> _processQueue() async {
    _isSpeaking = true;
    while (_queue.isNotEmpty) {
      final text = _queue.removeFirst();
      final sentence = _sentence = Completer<void>();
      await _setActive(true); // Ducks background music
      try {
        await _tts.speak(text).timeout(_speakTimeout);
        await sentence.future;
      } on Object {
        // Go on with the next sentence.
      }
      await _setActive(false); // Restores Spotify/YouTube volume
    }
    _isSpeaking = false;
  }

  void _endSentence() {
    final sentence = _sentence;
    if (sentence != null && !sentence.isCompleted) sentence.complete();
  }

  Future<void> _setActive(bool active) async {
    try {
      await _session?.setActive(active);
    } on Object {
      // An alert over loud music is better than no alert.
    }
  }

  Future<void> dispose() async {
    _queue.clear();
    await _tts.stop();
  }
}
