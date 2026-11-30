import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:geolocator/geolocator.dart';
import 'package:permission_handler/permission_handler.dart';

void main() => runApp(const SuaraKecepatanApp());

class SuaraKecepatanApp extends StatelessWidget {
  const SuaraKecepatanApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Suara Kecepatan',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark(useMaterial3: true),
      home: const SpeedPage(),
    );
  }
}

class SpeedPage extends StatefulWidget {
  const SpeedPage({super.key});

  @override
  State<SpeedPage> createState() => _SpeedPageState();
}

class _SpeedPageState extends State<SpeedPage> {
  static const double _maxKmh = 200;
  static const List<int> _intervals = [5, 10, 15, 30, 60];

  final FlutterTts _tts = FlutterTts();
  StreamSubscription<Position>? _sub;

  double _kmh = 0;
  bool _running = false;
  bool _voiceOn = true;
  bool _ttsReady = false;
  bool _speaking = false;
  int _intervalSec = 10;
  double _rate = 1.0; // kecepatan suara: 0.5x - 1.5x
  String _status = 'Siap. Tekan MULAI.';
  DateTime _lastSpoken = DateTime.fromMillisecondsSinceEpoch(0);

  @override
  void initState() {
    super.initState();
    _initTts();
  }

  Future<void> _initTts() async {
    try {
      final available = await _tts.isLanguageAvailable('id-ID');
      if (available == true || available == 1) {
        await _tts.setLanguage('id-ID');
        await _tts.setSpeechRate(_ttsRate(_rate));
        await _tts.setVolume(1.0);
        await _tts.awaitSpeakCompletion(true);
        _ttsReady = true;
      } else {
        _status = 'Suara bahasa Indonesia belum terpasang di HP ini. '
            'Pasang data suara Indonesia di pengaturan Text-to-speech.';
      }
    } catch (e) {
      _status = 'TTS gagal disiapkan: $e';
    }
    if (mounted) setState(() {});
  }

  // Di flutter_tts (Android) nilai 0.5 setara kecepatan normal (1.0x).
  double _ttsRate(double multiplier) => 0.5 * multiplier;

  Future<void> _applyRate() async {
    if (!_ttsReady) return;
    try {
      await _tts.setSpeechRate(_ttsRate(_rate));
    } catch (_) {}
  }

  Future<void> _speak(String text) async {
    if (!_ttsReady || _speaking) return;
    _speaking = true;
    try {
      await _tts.speak(text);
    } finally {
      _speaking = false;
    }
  }

  String _speedText() => '${_kmh.round()} kilometer per jam';

  Future<void> _start() async {
    if (!await Geolocator.isLocationServiceEnabled()) {
      setState(() => _status = 'GPS mati. Aktifkan lokasi lalu coba lagi.');
      return;
    }

    var perm = await Geolocator.checkPermission();
    if (perm == LocationPermission.denied) {
      perm = await Geolocator.requestPermission();
    }
    if (perm == LocationPermission.denied ||
        perm == LocationPermission.deniedForever) {
      setState(() => _status =
          'Izin lokasi ditolak. Aktifkan manual di Pengaturan > Aplikasi.');
      return;
    }

    // Android 13+: notifikasi diperlukan agar layanan latar belakang terlihat.
    await Permission.notification.request();

    final settings = AndroidSettings(
      accuracy: LocationAccuracy.bestForNavigation,
      distanceFilter: 0,
      intervalDuration: const Duration(seconds: 1),
      foregroundNotificationConfig: const ForegroundNotificationConfig(
        notificationTitle: 'Suara Kecepatan aktif',
        notificationText: 'Membaca kecepatan dari GPS',
        enableWakeLock: true,
      ),
    );

    await _sub?.cancel();
    _lastSpoken = DateTime.fromMillisecondsSinceEpoch(0);
    _sub = Geolocator.getPositionStream(locationSettings: settings).listen(
      _onPosition,
      onError: (e) => setState(() => _status = 'Error GPS: $e'),
    );

    setState(() {
      _running = true;
      _status = 'Mencari sinyal GPS...';
    });
  }

  Future<void> _stop() async {
    await _sub?.cancel();
    _sub = null;
    await _tts.stop();
    setState(() {
      _running = false;
      _kmh = 0;
      _status = 'Berhenti.';
    });
  }

  void _onPosition(Position p) {
    var kmh = p.speed * 3.6; // m/s -> km/jam
    if (kmh < 1) kmh = 0; // redam fluktuasi saat diam
    setState(() {
      _kmh = kmh;
      _status = 'GPS aktif (akurasi ±${p.accuracy.toStringAsFixed(0)} m)';
    });

    final now = DateTime.now();
    if (_voiceOn && now.difference(_lastSpoken).inSeconds >= _intervalSec) {
      _lastSpoken = now;
      _speak(_speedText());
    }
  }

  @override
  void dispose() {
    _sub?.cancel();
    _tts.stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Suara Kecepatan')),
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) => SingleChildScrollView(
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: constraints.maxHeight),
              child: IntrinsicHeight(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    children: [
              const SizedBox(height: 8),
              SizedBox(
                width: 260,
                height: 260,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    SizedBox.expand(
                      child: CircularProgressIndicator(
                        value: (_kmh / _maxKmh).clamp(0.0, 1.0),
                        strokeWidth: 14,
                        backgroundColor: scheme.surfaceContainerHighest,
                      ),
                    ),
                    Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          _kmh.round().toString(),
                          style: const TextStyle(
                              fontSize: 84, fontWeight: FontWeight.bold),
                        ),
                        const Text('km/jam', style: TextStyle(fontSize: 20)),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              Text(_status, textAlign: TextAlign.center),
              const Spacer(),
              SwitchListTile(
                title: const Text('Suara aktif'),
                value: _voiceOn,
                onChanged: (v) => setState(() => _voiceOn = v),
              ),
              ListTile(
                title: const Text('Ucapkan setiap'),
                trailing: DropdownButton<int>(
                  value: _intervalSec,
                  items: [
                    for (final s in _intervals)
                      DropdownMenuItem(value: s, child: Text('$s detik')),
                  ],
                  onChanged: (v) => setState(() => _intervalSec = v ?? 10),
                ),
              ),
              ListTile(
                title: Text('Kecepatan suara: ${_rate.toStringAsFixed(1)}x'),
                subtitle: Slider(
                  value: _rate,
                  min: 0.5,
                  max: 1.5,
                  divisions: 10,
                  label: '${_rate.toStringAsFixed(1)}x',
                  onChanged: (v) => setState(
                      () => _rate = double.parse(v.toStringAsFixed(1))),
                  onChangeEnd: (_) => _applyRate(),
                ),
              ),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: _ttsReady
                          ? () => _speak('Tes suara. 60 kilometer per jam')
                          : null,
                      child: const Text('Tes suara'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton(
                      onPressed: _running ? _stop : _start,
                      child: Text(_running ? 'BERHENTI' : 'MULAI'),
                    ),
                  ),
                ],
              ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
