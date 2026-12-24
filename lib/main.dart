import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';
import 'services/radar/radar_models.dart';
import 'services/radar/geofence_engine.dart';
import 'services/radar/audio_radar_service.dart';
import 'services/radar/location_service.dart';

void main() => runApp(const MaterialApp(home: RadarDebugScreen()));

class RadarDebugScreen extends StatefulWidget {
  const RadarDebugScreen({super.key});
  @override
  State<RadarDebugScreen> createState() => _RadarDebugScreenState();
}

class _RadarDebugScreenState extends State<RadarDebugScreen> {
  final _engine = GeofenceEngine();
  final _audio = AudioRadarService();
  final _location = LocationService();

  bool _running = false;
  bool _autoThrottle = true;
  bool _gpsWeak = false;
  String _status = 'Idle';
  final List<String> _logs = [];

  // Sample hazard & turn from demo.json (dhqg)
  final _demoHazards = [
    HazardPoint(
      id: 'h1',
      type: 'pothole',
      severity: 'low',
      lat: 10.880,
      lng: 106.799,
      alertEligible: true,
    ),
  ];

  final _demoTurns = [
    TurnCuePoint(
      maneuverId: 'turn-1',
      landmarkNameVi: 'Mốc minh họa dhqg',
      instructionVi: 'Rẽ trái tại mốc minh họa',
      lat: 10.880,
      lng: 106.800,
      approachBearing: 90,
      bearingToleranceDeg: 30,
    ),
  ];

  @override
  void initState() {
    super.initState();
    _audio.init();
    _location.onModeChanged = (mode) => _log('GPS mode: ${mode.name}');
    _location.onGpsWeakState = (weak) {
      setState(() => _gpsWeak = weak);
      if (weak) _log('GPS signal weak');
    };
    _location.onPosition = (pos) {
      setState(() {
        _status =
            'Lat: ${pos.latitude.toStringAsFixed(5)}, Lng: ${pos.longitude.toStringAsFixed(5)}\n'
            'Heading: ${pos.heading.toStringAsFixed(1)}° | Speed: ${(pos.speed * 3.6).toStringAsFixed(1)} km/h | Acc: ${pos.accuracy.toStringAsFixed(1)}m';
      });

      final alerts = _engine.evaluate(
        userLat: pos.latitude,
        userLng: pos.longitude,
        userHeading: pos.heading,
        hazards: _demoHazards,
        turnCues: _demoTurns,
        onApproachingTurn: (cue) {
          _log('APPROACHING TURN: ${cue.landmarkNameVi}');
          _audio.enqueue(cue.instructionVi);
        },
        onPassedTurn: (id) => _log('PASSED TURN: $id'),
      );

      for (final h in alerts) {
        _log('ALERT HAZARD: ${h.type} (${h.id})');
        _audio.speakHazard(h);
      }
    };
  }

  void _log(String msg) {
    setState(() => _logs.insert(0, '${DateTime.now().toIso8601String().substring(11, 19)} - $msg'));
  }

  Future<void> _requestPermissions() async {
    await Permission.locationWhenInUse.request();
    await Permission.locationAlways.request();
    await Permission.notification.request();
    _log('Permissions requested');
  }

  Future<void> _toggleTracking() async {
    if (_running) {
      await _location.stop();
      setState(() => _running = false);
      _log('Stopped GPS');
    } else {
      await _requestPermissions();
      await _location.start();
      setState(() => _running = true);
      _log('Started GPS Foreground Service');
    }
  }

  @override
  void dispose() {
    _location.stop();
    _audio.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('StreetEye P3 Debug')),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(_status, style: const TextStyle(fontFamily: 'monospace')),
            if (_gpsWeak)
              const Text('WARNING: GPS WEAK', style: TextStyle(color: Colors.red, fontWeight: FontWeight.bold)),
            const SizedBox(height: 12),
            ElevatedButton(
              onPressed: _toggleTracking,
              child: Text(_running ? 'Stop GPS Service' : 'Start GPS Service'),
            ),
            ElevatedButton(
              onPressed: () {
                _audio.speakHazard(_demoHazards.first);
                _log('Manual TTS test triggered');
              },
              child: const Text('Test Vietnamese TTS (Play Music First!)'),
            ),
            SwitchListTile(
              title: const Text('Auto GPS throttle when stopped (P4)'),
              value: _autoThrottle,
              onChanged: (val) {
                setState(() => _autoThrottle = val);
                _location.autoThrottle = val;
                _log('Auto throttle: $val');
              },
            ),
            const Divider(),
            Expanded(
              child: ListView.builder(
                itemCount: _logs.length,
                itemBuilder: (_, i) => Text(_logs[i], style: const TextStyle(fontSize: 12)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
