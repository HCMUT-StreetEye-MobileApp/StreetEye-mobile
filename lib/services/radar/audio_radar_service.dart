import 'dart:collection';
import 'package:audio_session/audio_session.dart';
import 'package:flutter_tts/flutter_tts.dart';
import '../monitoring/app_monitor.dart';
import 'radar_models.dart';

class AudioRadarService {
  final FlutterTts _tts = FlutterTts();
  final Queue<String> _queue = Queue<String>();
  bool _isSpeaking = false;
  AudioSession? _session;

  Future<void> init() async {
    _session = await AudioSession.instance;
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

    _tts.setCompletionHandler(() async {
      _isSpeaking = false;
      await _session?.setActive(false); // Restores Spotify/YouTube volume
      _processQueue();
    });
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
    if (!_isSpeaking) _processQueue();
  }

  Future<void> _processQueue() async {
    if (_queue.isEmpty) return;
    _isSpeaking = true;
    final text = _queue.removeFirst();

    await _session?.setActive(true); // Ducks background music
    await _tts.speak(text);
  }

  Future<void> dispose() async {
    _queue.clear();
    await _tts.stop();
  }
}
