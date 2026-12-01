import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:geolocator/geolocator.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  // Bar status dan navigasi hitam agar menyatu dengan layar AMOLED.
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: Brightness.light,
    systemNavigationBarColor: Colors.black,
    systemNavigationBarIconBrightness: Brightness.light,
  ));
  runApp(const SuaraKecepatanApp());
}

/// Tema AMOLED: latar hitam murni (piksel mati = hemat baterai dan kontras
/// maksimal), permukaan dibuat abu sangat gelap, teks sedikit lembut.
ThemeData _amoledTheme() {
  final base = ColorScheme.fromSeed(
    seedColor: const Color(0xFF00C8AA),
    brightness: Brightness.dark,
  );
  final scheme = base.copyWith(
    surface: Colors.black,
    onSurface: const Color(0xFFEAEAEA),
    surfaceContainerLowest: Colors.black,
    surfaceContainerLow: const Color(0xFF0E0E0E),
    surfaceContainer: const Color(0xFF121212),
    surfaceContainerHigh: const Color(0xFF161616),
    surfaceContainerHighest: const Color(0xFF1C1C1C),
  );
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: Colors.black,
    canvasColor: const Color(0xFF121212), // latar menu dropdown
    dividerColor: Colors.white12,
    appBarTheme: const AppBarTheme(
      backgroundColor: Colors.black,
      surfaceTintColor: Colors.transparent,
      scrolledUnderElevation: 0,
    ),
  );
}

class SuaraKecepatanApp extends StatelessWidget {
  const SuaraKecepatanApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'CebongSpeed',
      debugShowCheckedModeBanner: false,
      theme: _amoledTheme(),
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
  List<_VoiceOption> _voices = [];
  int _totalVoices = 0;
  String _voiceDebug = '';
  bool _priorityOn = true; // turunkan volume media lain saat suara berbicara
  double _ttsVolume = 1.0; // volume suara TTS: 0.5 - 1.0
  bool _paused = false; // true = perjalanan dijeda (GPS dimatikan sementara)
  bool _batteryOk = true; // false = masih dibatasi optimasi baterai
  TripStats? _trip; // perjalanan yang sedang berjalan
  TripStats? _lastTrip; // perjalanan terakhir yang tersimpan
  DateTime _lastSave = DateTime.fromMillisecondsSinceEpoch(0);
  String _voiceName = ''; // '' = otomatis (suara bawaan bahasa Indonesia)
  String _status = 'Siap. Tekan MULAI.';
  DateTime _lastSpoken = DateTime.fromMillisecondsSinceEpoch(0);

  @override
  void initState() {
    super.initState();
    _initTts();
    _loadLast();
    _checkBattery();
  }

  Future<void> _initTts() async {
    try {
      await _loadAudioPrefs();
      final available = await _tts.isLanguageAvailable('id-ID');
      if (available == true || available == 1) {
        await _tts.setLanguage('id-ID');
        await _tts.setSpeechRate(_ttsRate(_rate));
        await _tts.setVolume(_ttsVolume);
        if (_priorityOn) await _applyNavigationAudio();
        await _tts.awaitSpeakCompletion(true);
        _ttsReady = true;
        await _loadVoices();
        if (_voices.isEmpty) {
          await Future.delayed(const Duration(seconds: 1));
          await _loadVoices();
        }
        await _restoreVoice();
      } else {
        _status = 'Suara bahasa Indonesia belum terpasang di HP ini. '
            'Pasang data suara Indonesia di pengaturan Text-to-speech.';
      }
    } catch (e) {
      _status = 'TTS gagal disiapkan: $e';
    }
    if (mounted) setState(() {});
  }

  // Ambil semua suara bahasa Indonesia yang terpasang di HP.
  Future<void> _loadVoices() async {
    try {
      final raw = await _tts.getVoices;
      final all = <Map<String, String>>[];
      if (raw is List) {
        for (final v in raw) {
          if (v is! Map) continue;
          all.add({'name': '${v['name']}', 'locale': '${v['locale']}'});
        }
      }
      _totalVoices = all.length;

      bool isIndonesian(Map<String, String> v) {
        final loc = v['locale']!.toLowerCase().replaceAll('_', '-');
        final name = v['name']!.toLowerCase();
        return loc == 'id' ||
            loc == 'in' ||
            loc == 'ind' ||
            loc.startsWith('id-') ||
            loc.startsWith('in-') ||
            loc.startsWith('ind-') ||
            name.startsWith('id-') ||
            name.startsWith('in-') ||
            name.contains('indonesia');
      }

      final found = all.where(isIndonesian).toList()
        ..sort((a, b) => a['name']!.compareTo(b['name']!));
      _voices = [
        for (var i = 0; i < found.length; i++)
          _VoiceOption.from(i + 1, found[i]['name']!, found[i]['locale']!),
      ];

      // Info diagnostik: contoh beberapa suara yang dikembalikan HP.
      if (raw == null) {
        _voiceDebug = 'HP mengembalikan null untuk daftar suara.';
      } else if (all.isEmpty) {
        _voiceDebug = 'HP mengembalikan daftar kosong.';
      } else {
        final sample = all
            .take(6)
            .map((v) => v['name']! + ' (' + v['locale']! + ')')
            .join('; ');
        _voiceDebug = 'Contoh: ' + sample;
      }
    } catch (e) {
      _voices = [];
      _totalVoices = 0;
      _voiceDebug = 'Error membaca daftar suara: $e';
    }
  }

  Future<void> _reloadVoices() async {
    await _loadVoices();
    if (_voiceName.isEmpty) await _restoreVoice();
    if (mounted) setState(() {});
  }

  static const String _priorityPrefKey = 'priority_on_v1';
  static const String _volumePrefKey = 'tts_volume_v1';

  Future<void> _loadAudioPrefs() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _priorityOn = prefs.getBool(_priorityPrefKey) ?? true;
      final v = prefs.getDouble(_volumePrefKey) ?? 1.0;
      _ttsVolume = v.clamp(0.5, 1.0).toDouble();
    } catch (_) {}
  }

  Future<void> _saveAudioPrefs() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_priorityPrefKey, _priorityOn);
      await prefs.setDouble(_volumePrefKey, _ttsVolume);
    } catch (_) {}
  }

  // Suara diperlakukan seperti petunjuk navigasi (dipakai Google Maps), supaya
  // sistem memperlakukannya sebagai suara prioritas di atas media lain.
  Future<void> _applyNavigationAudio() async {
    try {
      await _tts.setAudioAttributesForNavigation();
    } catch (_) {}
  }

  Future<void> _setPriority(bool on) async {
    setState(() => _priorityOn = on);
    if (on && _ttsReady) await _applyNavigationAudio();
    await _saveAudioPrefs();
  }

  Future<void> _applyVolume() async {
    if (_ttsReady) {
      try {
        await _tts.setVolume(_ttsVolume);
      } catch (_) {}
    }
    await _saveAudioPrefs();
  }

  static const String _voicePrefKey = 'voice_name_v1';

  Future<void> _saveVoice(String name) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_voicePrefKey, name);
    } catch (_) {}
  }

  /// Pulihkan suara yang dipilih terakhir kali (jika masih terpasang di HP).
  Future<void> _restoreVoice() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getString(_voicePrefKey) ?? '';
      if (saved.isEmpty) return;
      final i = _voices.indexWhere((v) => v.name == saved);
      if (i < 0) return; // suara sudah tidak ada: tetap pakai bawaan
      await _tts.setVoice({'name': _voices[i].name, 'locale': _voices[i].locale});
      await _tts.setSpeechRate(_ttsRate(_rate));
      _voiceName = saved;
    } catch (_) {}
  }

  Future<void> _selectVoice(String name) async {
    setState(() => _voiceName = name);
    if (!_ttsReady) return;
    try {
      if (name.isEmpty) {
        await _tts.setLanguage('id-ID');
      } else {
        final opt = _voices.firstWhere((v) => v.name == name);
        await _tts.setVoice({'name': opt.name, 'locale': opt.locale});
      }
      await _saveVoice(name);
      await _tts.setSpeechRate(_ttsRate(_rate));
      await _tts.stop();
      _speaking = false;
      await _speak('Contoh suara. 60 kilometer per jam');
    } catch (e) {
      if (mounted) setState(() => _status = 'Gagal mengganti suara: $e');
    }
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
      await _tts.speak(text, focus: _priorityOn);
    } finally {
      _speaking = false;
    }
  }

  String _speedText() => '${_kmh.round()} kilometer per jam';

  Future<void> _checkBattery() async {
    try {
      final st = await Permission.ignoreBatteryOptimizations.status;
      if (mounted) setState(() => _batteryOk = st.isGranted);
    } catch (_) {}
  }

  Future<void> _askBattery() async {
    try {
      await Permission.ignoreBatteryOptimizations.request();
    } catch (_) {}
    await _checkBattery();
  }

  Future<void> _loadLast() async {
    final trips = await TripStore.load();
    if (!mounted) return;
    setState(() => _lastTrip = trips.isEmpty ? null : trips.first);
  }

  Future<void> _openHistory() async {
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const HistoryPage()),
    );
    await _loadLast();
  }

  /// Cek GPS dan izin. Mengembalikan true jika siap dipakai.
  Future<bool> _prepareLocation() async {
    if (!await Geolocator.isLocationServiceEnabled()) {
      setState(() => _status = 'GPS mati. Aktifkan lokasi lalu coba lagi.');
      return false;
    }

    var perm = await Geolocator.checkPermission();
    if (perm == LocationPermission.denied) {
      perm = await Geolocator.requestPermission();
    }
    if (perm == LocationPermission.denied ||
        perm == LocationPermission.deniedForever) {
      setState(() => _status =
          'Izin lokasi ditolak. Aktifkan manual di Pengaturan > Aplikasi.');
      return false;
    }

    // Android 13+: notifikasi diperlukan agar layanan latar belakang terlihat.
    await Permission.notification.request();
    return true;
  }

  Future<void> _listen() async {
    final settings = AndroidSettings(
      accuracy: LocationAccuracy.bestForNavigation,
      distanceFilter: 0,
      intervalDuration: const Duration(seconds: 1),
      foregroundNotificationConfig: const ForegroundNotificationConfig(
        notificationTitle: 'CebongSpeed aktif',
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
  }

  Future<void> _start() async {
    if (!await _prepareLocation()) return;
    await _listen();

    final startedAt = DateTime.now();
    _lastSave = startedAt;
    setState(() {
      _trip = TripStats(
          id: startedAt.millisecondsSinceEpoch, startedAt: startedAt);
      _running = true;
      _paused = false;
      _status = 'Mencari sinyal GPS...';
    });
  }

  /// Jeda: GPS dimatikan sementara (hemat baterai), suara berhenti, dan
  /// waktu istirahat tidak dihitung. Perjalanan yang sama bisa dilanjutkan.
  Future<void> _pause() async {
    if (!_running || _paused) return;
    await _sub?.cancel();
    _sub = null;
    await _tts.stop();
    _speaking = false;

    final t = _trip;
    if (t != null) {
      t.pause(DateTime.now());
      // Simpan segera: tanpa layanan latar belakang, aplikasi bisa saja
      // dimatikan sistem saat dijeda.
      if (t.sampleCount > 0) await TripStore.upsert(t);
    }
    if (!mounted) return;
    setState(() {
      _paused = true;
      _kmh = 0;
      _status = 'Dijeda. Perhitungan berhenti sementara.';
    });
  }

  Future<void> _resume() async {
    if (!_running || !_paused) return;
    if (!await _prepareLocation()) return;
    final now = DateTime.now();
    _trip?.resume(now);
    _lastSave = now;
    await _listen();
    if (!mounted) return;
    setState(() {
      _paused = false;
      _status = 'Mencari sinyal GPS...';
    });
  }

  Future<void> _stop() async {
    await _sub?.cancel();
    _sub = null;
    await _tts.stop();
    final t = _trip;
    var saved = false;
    if (t != null && t.sampleCount > 0) {
      t.finish();
      await TripStore.upsert(t);
      _lastTrip = t;
      saved = true;
    }
    if (!mounted) return;
    setState(() {
      _running = false;
      _paused = false;
      _trip = null;
      _kmh = 0;
      _status = saved ? 'Berhenti. Perjalanan tersimpan.' : 'Berhenti.';
    });
  }

  void _onPosition(Position p) {
    if (_paused) return;
    var kmh = p.speed * 3.6; // m/s -> km/jam
    if (kmh < 1) kmh = 0; // redam fluktuasi saat diam
    final now = DateTime.now();
    final trip = _trip;
    if (trip != null) {
      trip.addSample(kmh: kmh, altitude: p.altitude, now: now);
      // Simpan berkala agar data tidak hilang jika aplikasi tertutup mendadak.
      if (now.difference(_lastSave).inSeconds >= 30) {
        _lastSave = now;
        TripStore.upsert(trip);
      }
    }
    setState(() {
      _kmh = kmh;
      _status = 'GPS aktif (akurasi ±${p.accuracy.toStringAsFixed(0)} m)';
    });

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
    final labelColor = Theme.of(context).colorScheme.onSurface;
    return Scaffold(
      appBar: AppBar(title: const Text('CebongSpeed')),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            children: [
              // RepaintBoundary: animasi jarum tidak ikut menggambar ulang
              // seluruh halaman, dan skala statis tidak digambar ulang.
              RepaintBoundary(
                child: SizedBox(
                  width: 300,
                  height: 300,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      RepaintBoundary(
                        child: CustomPaint(
                          size: const Size(300, 300),
                          painter: GaugeScalePainter(labelColor: labelColor),
                        ),
                      ),
                      TweenAnimationBuilder<double>(
                        tween: Tween<double>(end: _kmh),
                        duration: const Duration(milliseconds: 600),
                        curve: Curves.easeOut,
                        builder: (context, animated, _) => CustomPaint(
                          size: const Size(300, 300),
                          painter: GaugeProgressPainter(speed: animated),
                        ),
                      ),
                      Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            _kmh.round().toString(),
                            style: const TextStyle(
                                fontSize: 64, fontWeight: FontWeight.bold),
                          ),
                          const Text('km/jam', style: TextStyle(fontSize: 18)),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Text(_status, textAlign: TextAlign.center),
              if (!_batteryOk) ...[
                const SizedBox(height: 12),
                Card(
                  child: ListTile(
                    leading: const Icon(Icons.battery_alert),
                    title: const Text('Izinkan berjalan di latar belakang'),
                    subtitle: const Text(
                        'Agar suara tidak terputus saat layar mati. '
                        'Samsung sering membatasi aplikasi di latar belakang.'),
                    onTap: _askBattery,
                  ),
                ),
              ],
              const SizedBox(height: 16),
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
                title: const Text('Suara'),
                subtitle: _voices.isEmpty
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Suara Indonesia tidak terdeteksi '
                            '(total suara di HP: $_totalVoices). '
                            'Memakai suara bawaan.',
                          ),
                          if (_voiceDebug.isNotEmpty)
                            Text(
                              _voiceDebug,
                              style: const TextStyle(
                                  fontSize: 11, color: Colors.white54),
                            ),
                          TextButton(
                            onPressed: _reloadVoices,
                            child: const Text('Muat ulang daftar suara'),
                          ),
                        ],
                      )
                    : DropdownButton<String>(
                        isExpanded: true,
                        itemHeight: 64,
                        value: _voiceName,
                        selectedItemBuilder: (context) => [
                          const Align(
                            alignment: Alignment.centerLeft,
                            child: Text('Otomatis (bawaan)'),
                          ),
                          for (final v in _voices)
                            Align(
                              alignment: Alignment.centerLeft,
                              child: Text(v.label,
                                  overflow: TextOverflow.ellipsis),
                            ),
                        ],
                        items: [
                          const DropdownMenuItem<String>(
                            value: '',
                            child: Text('Otomatis (bawaan)'),
                          ),
                          for (final v in _voices)
                            DropdownMenuItem<String>(
                              value: v.name,
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(v.label),
                                  Text(
                                    v.name,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                        fontSize: 11, color: Colors.white54),
                                  ),
                                ],
                              ),
                            ),
                        ],
                        onChanged: (v) => _selectVoice(v ?? ''),
                      ),
              ),
              SwitchListTile(
                title: const Text('Prioritaskan suara'),
                subtitle: const Text(
                    'Turunkan volume media lain (misalnya YouTube) saat '
                    'kecepatan diucapkan.'),
                value: _priorityOn,
                onChanged: _setPriority,
              ),
              ListTile(
                title: Text('Volume suara: ${(_ttsVolume * 100).round()}%'),
                subtitle: Slider(
                  value: _ttsVolume,
                  min: 0.5,
                  max: 1.0,
                  divisions: 10,
                  label: '${(_ttsVolume * 100).round()}%',
                  onChanged: (v) => setState(() =>
                      _ttsVolume = double.parse(v.toStringAsFixed(2))),
                  onChangeEnd: (_) => _applyVolume(),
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
              const SizedBox(height: 8),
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
              if (_running) ...[
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.tonalIcon(
                    onPressed: _paused ? _resume : _pause,
                    icon: Icon(_paused ? Icons.play_arrow : Icons.pause),
                    label: Text(_paused ? 'LANJUTKAN' : 'JEDA'),
                  ),
                ),
              ],
              const SizedBox(height: 28),
              Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  _running
                      ? (_paused
                          ? 'Statistik perjalanan (dijeda)'
                          : 'Statistik perjalanan (berjalan)')
                      : 'Perjalanan terakhir',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              if (!_running && _lastTrip != null)
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    '${_fmtDateTime(_lastTrip!.startedAt)} · '
                    'durasi ${_fmtDuration(_lastTrip!.duration)}',
                    style: const TextStyle(fontSize: 12, color: Colors.white54),
                  ),
                ),
              const SizedBox(height: 8),
              _StatsTable(trip: _trip ?? _lastTrip, live: _running),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: _openHistory,
                icon: const Icon(Icons.history),
                label: const Text('Riwayat perjalanan'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Geometri dan warna gauge 0-150 km/jam (dipakai bersama oleh dua painter).
/// Busur 270 derajat (celah di bawah). Gradasi: hijau di 0, kuning di 70,
/// merah di 120 (tetap merah sampai 150).
class _Gauge {
  static const double maxSpeed = 150;
  static const double yellowAt = 70;
  static const double redAt = 120;

  static const double startAngle = 3 * math.pi / 4; // 135 derajat (kiri bawah)
  static const double sweepAngle = 3 * math.pi / 2; // 270 derajat
  static const double strokeWidth = 16;

  static const Color green = Color(0xFF00C853);
  static const Color yellow = Color(0xFFFFD600);
  static const Color red = Color(0xFFFF1744);

  static Rect arcRect(Size size) {
    final center = size.center(Offset.zero);
    final radius = size.shortestSide / 2 - strokeWidth / 2 - 2;
    return Rect.fromCircle(center: center, radius: radius);
  }

  static Shader shader(Rect rect, {required int alpha}) {
    return SweepGradient(
      startAngle: 0,
      endAngle: sweepAngle,
      colors: [
        green.withAlpha(alpha),
        yellow.withAlpha(alpha),
        red.withAlpha(alpha),
        red.withAlpha(alpha),
      ],
      stops: const [0.0, yellowAt / maxSpeed, redAt / maxSpeed, 1.0],
      transform: const GradientRotation(startAngle),
    ).createShader(rect);
  }
}

/// Lapisan STATIS: skala penuh transparan 40%, garis skala, dan angka.
/// Hanya digambar ulang jika warna teks berubah (tidak ikut animasi jarum).
class GaugeScalePainter extends CustomPainter {
  GaugeScalePainter({required this.labelColor});

  final Color labelColor;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = _Gauge.arcRect(size);
    final faintPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = _Gauge.strokeWidth
      ..shader = _Gauge.shader(rect, alpha: 102); // 40% dari 255
    canvas.drawArc(rect, _Gauge.startAngle, _Gauge.sweepAngle, false, faintPaint);

    final center = size.center(Offset.zero);
    final tickOuter = rect.width / 2 - _Gauge.strokeWidth / 2 - 4;
    final tickPaint = Paint()..strokeCap = StrokeCap.round;

    for (var v = 0; v <= _Gauge.maxSpeed.toInt(); v += 10) {
      final angle = _Gauge.startAngle + _Gauge.sweepAngle * (v / _Gauge.maxSpeed);
      final dir = Offset(math.cos(angle), math.sin(angle));
      final major = v % 30 == 0;
      final tickLength = major ? 12.0 : 6.0;

      tickPaint
        ..strokeWidth = major ? 2.5 : 1.5
        ..color = labelColor.withAlpha(major ? 230 : 140);
      canvas.drawLine(
        center + dir * tickOuter,
        center + dir * (tickOuter - tickLength),
        tickPaint,
      );

      if (major) {
        final tp = TextPainter(
          text: TextSpan(
            text: '$v',
            style: TextStyle(
              color: labelColor.withAlpha(210),
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        final labelPos = center + dir * (tickOuter - 12 - 14);
        tp.paint(canvas, labelPos - Offset(tp.width / 2, tp.height / 2));
      }
    }
  }

  @override
  bool shouldRepaint(covariant GaugeScalePainter old) =>
      old.labelColor != labelColor;
}

/// Lapisan DINAMIS: hanya busur yang sudah tercapai (warna penuh).
/// Shader gradasi disimpan (cache) agar tidak dibuat ulang tiap frame.
class GaugeProgressPainter extends CustomPainter {
  GaugeProgressPainter({required this.speed});

  final double speed; // km/jam

  static Rect? _cachedRect;
  static Shader? _cachedShader;

  @override
  void paint(Canvas canvas, Size size) {
    final fraction = (speed / _Gauge.maxSpeed).clamp(0.0, 1.0);
    final sweep = _Gauge.sweepAngle * fraction;
    if (sweep <= 0.002) return;

    final rect = _Gauge.arcRect(size);
    if (_cachedShader == null || _cachedRect != rect) {
      _cachedRect = rect;
      _cachedShader = _Gauge.shader(rect, alpha: 255);
    }
    final solidPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = _Gauge.strokeWidth
      ..shader = _cachedShader;
    canvas.drawArc(rect, _Gauge.startAngle, sweep, false, solidPaint);
  }

  @override
  bool shouldRepaint(covariant GaugeProgressPainter old) => old.speed != speed;
}

/// Satu pilihan suara TTS yang terpasang di HP.
class _VoiceOption {
  _VoiceOption(this.name, this.locale, this.label);

  final String name;
  final String locale;
  final String label;

  factory _VoiceOption.from(int index, String name, String locale) {
    final n = name.toLowerCase();
    var gender = '';
    // Android tidak menyediakan data gender. Label hanya muncul jika nama
    // suara memang memuatnya secara eksplisit.
    if (n.contains('female') || n.contains('wanita') || n.contains('perempuan')) {
      gender = ' · wanita';
    } else if (n.contains('male') || n.contains('pria') || n.contains('laki')) {
      gender = ' · pria';
    }
    final mode = n.contains('network')
        ? ' · online'
        : (n.contains('local') ? ' · offline' : '');
    return _VoiceOption(name, locale, 'Suara $index$gender$mode');
  }
}

// ---------------------------------------------------------------------------
// Statistik perjalanan
// ---------------------------------------------------------------------------

String _two(int n) => n.toString().padLeft(2, '0');

String _fmtDateTime(DateTime d) =>
    '${_two(d.day)}/${_two(d.month)}/${d.year} ${_two(d.hour)}:${_two(d.minute)}';

String _fmtDuration(Duration d) =>
    '${_two(d.inHours)}:${_two(d.inMinutes % 60)}:${_two(d.inSeconds % 60)}';

/// Data satu perjalanan: kecepatan dan ketinggian.
class TripStats {
  TripStats({required this.id, required this.startedAt}) : endedAt = startedAt;

  final int id; // milidetik waktu mulai, dipakai sebagai kunci unik
  final DateTime startedAt;
  DateTime endedAt;
  double maxKmh = 0;
  double avgKmh = 0;
  double? altStart;
  double? altEnd;
  double? altMax;
  double? altMin;
  int sampleCount = 0;
  int pausedMs = 0; // total waktu istirahat yang tidak dihitung

  // Bahan hitung (tidak disimpan).
  DateTime? _pausedAt;
  int _pendingPauseMs = 0;
  double _speedTimeSum = 0; // km/jam x detik
  double _seconds = 0;
  DateTime? _lastTick;
  double? _altEma; // ketinggian yang sudah dihaluskan
  double? _altFirst;
  int _altCount = 0;

  Duration get duration {
    final ms = endedAt.difference(startedAt).inMilliseconds - pausedMs;
    return Duration(milliseconds: ms < 0 ? 0 : ms);
  }

  void pause(DateTime now) {
    _pausedAt ??= now;
    _lastTick = null;
  }

  void resume(DateTime now) {
    final p = _pausedAt;
    if (p != null) {
      _pendingPauseMs += now.difference(p).inMilliseconds;
      _pausedAt = null;
    }
    _lastTick = null; // celah waktu istirahat tidak masuk rata-rata
  }

  void addSample({
    required double kmh,
    required double altitude,
    required DateTime now,
  }) {
    sampleCount++;
    endedAt = now;
    if (_pendingPauseMs > 0) {
      pausedMs += _pendingPauseMs; // dicatat saat data baru masuk
      _pendingPauseMs = 0;
    }
    if (kmh > maxKmh) maxKmh = kmh;

    // Rata-rata berbobot waktu, termasuk saat berhenti.
    final last = _lastTick;
    if (last != null) {
      var dt = now.difference(last).inMilliseconds / 1000.0;
      if (dt > 5) dt = 5; // abaikan celah data GPS yang panjang
      _speedTimeSum += kmh * dt;
      _seconds += dt;
      avgKmh = _seconds > 0 ? _speedTimeSum / _seconds : 0;
    }
    _lastTick = now;

    // Altitude 0.0 persis dianggap "tidak tersedia".
    if (altitude != 0.0 && altitude.isFinite) {
      _altCount++;
      final ema = _altEma == null ? altitude : _altEma! + 0.2 * (altitude - _altEma!);
      _altEma = ema;
      _altFirst ??= ema;
      altEnd = ema;
      if (_altCount == 5) altStart = ema; // tunggu beberapa bacaan agar stabil
      if (_altCount >= 5) {
        if (altMax == null || ema > altMax!) altMax = ema;
        if (altMin == null || ema < altMin!) altMin = ema;
      }
    }
  }

  /// Dipanggil saat perjalanan dihentikan, untuk melengkapi nilai yang masih kosong.
  void finish() {
    altStart ??= _altFirst;
    altMax ??= altEnd;
    altMin ??= altEnd;
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'startedAt': startedAt.millisecondsSinceEpoch,
        'endedAt': endedAt.millisecondsSinceEpoch,
        'maxKmh': maxKmh,
        'avgKmh': avgKmh,
        'pausedMs': pausedMs,
        'altStart': altStart,
        'altEnd': altEnd,
        'altMax': altMax,
        'altMin': altMin,
      };

  factory TripStats.fromJson(Map<String, dynamic> j) {
    double? d(String k) => (j[k] as num?)?.toDouble();
    final t = TripStats(
      id: (j['id'] as num).toInt(),
      startedAt: DateTime.fromMillisecondsSinceEpoch((j['startedAt'] as num).toInt()),
    );
    t.endedAt = DateTime.fromMillisecondsSinceEpoch((j['endedAt'] as num).toInt());
    t.maxKmh = d('maxKmh') ?? 0;
    t.avgKmh = d('avgKmh') ?? 0;
    t.pausedMs = (j['pausedMs'] as num?)?.toInt() ?? 0;
    t.altStart = d('altStart');
    t.altEnd = d('altEnd');
    t.altMax = d('altMax');
    t.altMin = d('altMin');
    t.sampleCount = 1;
    return t;
  }
}

/// Penyimpanan riwayat perjalanan di HP (SharedPreferences, format JSON).
class TripStore {
  static const String _key = 'trips_v1';
  static const int _maxTrips = 200;

  // Antrean agar tulis-baca tidak saling menimpa.
  static Future<void> _queue = Future<void>.value();

  static Future<void> _enqueue(Future<void> Function() job) {
    final next = _queue.then((_) => job()).catchError((_) {});
    _queue = next;
    return next;
  }

  static Future<List<TripStats>> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key);
      if (raw == null) return [];
      final list = jsonDecode(raw) as List;
      return [
        for (final e in list) TripStats.fromJson(Map<String, dynamic>.from(e as Map)),
      ];
    } catch (_) {
      return [];
    }
  }

  static Future<void> _write(List<TripStats> trips) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key, jsonEncode([for (final t in trips) t.toJson()]));
  }

  static Future<void> upsert(TripStats trip) => _enqueue(() async {
        final list = await load();
        final i = list.indexWhere((t) => t.id == trip.id);
        if (i >= 0) {
          list[i] = trip;
        } else {
          list.insert(0, trip); // terbaru di depan
        }
        if (list.length > _maxTrips) list.removeRange(_maxTrips, list.length);
        await _write(list);
      });

  static Future<void> remove(int id) => _enqueue(() async {
        final list = await load();
        list.removeWhere((t) => t.id == id);
        await _write(list);
      });

  static Future<void> clear() => _enqueue(() async {
        await _write([]);
      });
}

/// Tabel 6 baris: kecepatan maksimal/rata-rata dan ketinggian.
class _StatsTable extends StatelessWidget {
  const _StatsTable({required this.trip, this.live = false});

  final TripStats? trip;
  final bool live; // true = perjalanan masih berjalan

  String _kmh(double? v) => v == null ? '-' : '${v.toStringAsFixed(1)} km/jam';
  String _m(double? v) => v == null ? '-' : '${v.round()} m';

  TableRow _row(String label, String value) {
    return TableRow(children: [
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Text(label),
      ),
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Text(
          value,
          textAlign: TextAlign.right,
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
      ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final t = trip;
    return Table(
      columnWidths: const {0: FlexColumnWidth(3), 1: FlexColumnWidth(2)},
      border: const TableBorder(
        horizontalInside: BorderSide(color: Colors.white12),
        top: BorderSide(color: Colors.white12),
        bottom: BorderSide(color: Colors.white12),
      ),
      children: [
        _row('Kecepatan maksimal', _kmh(t?.maxKmh)),
        _row('Kecepatan rata-rata', _kmh(t?.avgKmh)),
        _row('Ketinggian saat dimulai', _m(t?.altStart)),
        _row('Ketinggian saat dihentikan', live ? '-' : _m(t?.altEnd)),
        _row('Ketinggian maksimal', _m(t?.altMax)),
        _row('Ketinggian terendah', _m(t?.altMin)),
      ],
    );
  }
}

/// Halaman riwayat: daftar perjalanan tersimpan, ketuk untuk melihat tabelnya.
class HistoryPage extends StatefulWidget {
  const HistoryPage({super.key});

  @override
  State<HistoryPage> createState() => _HistoryPageState();
}

class _HistoryPageState extends State<HistoryPage> {
  List<TripStats>? _trips;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final t = await TripStore.load();
    if (!mounted) return;
    setState(() => _trips = t);
  }

  Future<bool> _confirm(String message) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        content: Text(message),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('Batal')),
          TextButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('Hapus')),
        ],
      ),
    );
    return ok ?? false;
  }

  void _showDetail(TripStats t) {
    showModalBottomSheet<void>(
      context: context,
      builder: (_) => Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(_fmtDateTime(t.startedAt),
                style: Theme.of(context).textTheme.titleMedium),
            Text('Durasi ${_fmtDuration(t.duration)}',
                style: const TextStyle(fontSize: 12, color: Colors.white54)),
            const SizedBox(height: 8),
            _StatsTable(trip: t),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final trips = _trips;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Riwayat perjalanan'),
        actions: [
          IconButton(
            tooltip: 'Hapus semua',
            icon: const Icon(Icons.delete_sweep),
            onPressed: (trips == null || trips.isEmpty)
                ? null
                : () async {
                    if (await _confirm('Hapus semua riwayat perjalanan?')) {
                      await TripStore.clear();
                      await _load();
                    }
                  },
          ),
        ],
      ),
      body: trips == null
          ? const Center(child: CircularProgressIndicator())
          : trips.isEmpty
              ? const Center(child: Text('Belum ada perjalanan tersimpan.'))
              : ListView.separated(
                  itemCount: trips.length,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (context, i) {
                    final t = trips[i];
                    return ListTile(
                      title: Text(_fmtDateTime(t.startedAt)),
                      subtitle: Text(
                        'Durasi ${_fmtDuration(t.duration)} · '
                        'maks ${t.maxKmh.toStringAsFixed(0)} · '
                        'rata-rata ${t.avgKmh.toStringAsFixed(1)} km/jam',
                      ),
                      trailing: IconButton(
                        tooltip: 'Hapus',
                        icon: const Icon(Icons.delete_outline),
                        onPressed: () async {
                          if (await _confirm('Hapus perjalanan ini?')) {
                            await TripStore.remove(t.id);
                            await _load();
                          }
                        },
                      ),
                      onTap: () => _showDetail(t),
                    );
                  },
                ),
    );
  }
}
