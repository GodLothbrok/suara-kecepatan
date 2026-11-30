import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:geolocator/geolocator.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() => runApp(const SuaraKecepatanApp());

class SuaraKecepatanApp extends StatelessWidget {
  const SuaraKecepatanApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'CebongSpeed',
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
        await _loadVoices();
        if (_voices.isEmpty) {
          await Future.delayed(const Duration(seconds: 1));
          await _loadVoices();
        }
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
    if (mounted) setState(() {});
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
      await _tts.speak(text);
    } finally {
      _speaking = false;
    }
  }

  String _speedText() => '${_kmh.round()} kilometer per jam';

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

    final startedAt = DateTime.now();
    _lastSave = startedAt;
    setState(() {
      _trip = TripStats(
          id: startedAt.millisecondsSinceEpoch, startedAt: startedAt);
      _running = true;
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
      _trip = null;
      _kmh = 0;
      _status = saved ? 'Berhenti. Perjalanan tersimpan.' : 'Berhenti.';
    });
  }

  void _onPosition(Position p) {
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
              SizedBox(
                width: 300,
                height: 300,
                child: TweenAnimationBuilder<double>(
                  tween: Tween<double>(end: _kmh),
                  duration: const Duration(milliseconds: 600),
                  curve: Curves.easeOut,
                  builder: (context, animated, child) => CustomPaint(
                    painter: SpeedGaugePainter(
                      speed: animated,
                      labelColor: labelColor,
                    ),
                    child: child,
                  ),
                  child: Center(
                    child: Column(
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
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Text(_status, textAlign: TextAlign.center),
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
              const SizedBox(height: 28),
              Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  _running
                      ? 'Statistik perjalanan (berjalan)'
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

/// Speedometer melingkar 0-150 km/jam, busur 270 derajat (celah di bawah).
/// Gradasi: hijau di 0, kuning di 70, merah di 120 (tetap merah sampai 150).
/// Bagian yang sudah tercapai berwarna penuh, sisanya transparan 40%.
class SpeedGaugePainter extends CustomPainter {
  SpeedGaugePainter({required this.speed, required this.labelColor});

  final double speed; // km/jam
  final Color labelColor;

  static const double maxSpeed = 150;
  static const double yellowAt = 70;
  static const double redAt = 120;

  static const double _startAngle = 3 * math.pi / 4; // 135 derajat (kiri bawah)
  static const double _sweepAngle = 3 * math.pi / 2; // 270 derajat
  static const double _strokeWidth = 16;

  static const Color _green = Color(0xFF00C853);
  static const Color _yellow = Color(0xFFFFD600);
  static const Color _red = Color(0xFFFF1744);

  Shader _gradientShader(Rect rect, {required int alpha}) {
    return SweepGradient(
      startAngle: 0,
      endAngle: _sweepAngle,
      colors: [
        _green.withAlpha(alpha),
        _yellow.withAlpha(alpha),
        _red.withAlpha(alpha),
        _red.withAlpha(alpha),
      ],
      stops: const [0.0, yellowAt / maxSpeed, redAt / maxSpeed, 1.0],
      transform: const GradientRotation(_startAngle),
    ).createShader(rect);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final arcRadius = size.shortestSide / 2 - _strokeWidth / 2 - 2;
    final rect = Rect.fromCircle(center: center, radius: arcRadius);

    // Skala penuh: gradasi dengan transparansi 40% (alpha 102 dari 255).
    final faintPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = _strokeWidth
      ..shader = _gradientShader(rect, alpha: 102);
    canvas.drawArc(rect, _startAngle, _sweepAngle, false, faintPaint);

    // Bagian yang sudah tercapai: gradasi penuh (tidak transparan).
    final fraction = (speed / maxSpeed).clamp(0.0, 1.0);
    final sweep = _sweepAngle * fraction;
    if (sweep > 0.002) {
      final solidPaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = _strokeWidth
        ..shader = _gradientShader(rect, alpha: 255);
      canvas.drawArc(rect, _startAngle, sweep, false, solidPaint);
    }

    _drawTicksAndLabels(canvas, center, arcRadius);
  }

  void _drawTicksAndLabels(Canvas canvas, Offset center, double arcRadius) {
    final tickOuter = arcRadius - _strokeWidth / 2 - 4;
    final tickPaint = Paint()..strokeCap = StrokeCap.round;

    for (var v = 0; v <= maxSpeed.toInt(); v += 10) {
      final angle = _startAngle + _sweepAngle * (v / maxSpeed);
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
  bool shouldRepaint(covariant SpeedGaugePainter old) =>
      old.speed != speed || old.labelColor != labelColor;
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

  // Bahan hitung (tidak disimpan).
  double _speedTimeSum = 0; // km/jam x detik
  double _seconds = 0;
  DateTime? _lastTick;
  double? _altEma; // ketinggian yang sudah dihaluskan
  double? _altFirst;
  int _altCount = 0;

  Duration get duration => endedAt.difference(startedAt);

  void addSample({
    required double kmh,
    required double altitude,
    required DateTime now,
  }) {
    sampleCount++;
    endedAt = now;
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
