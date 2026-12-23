import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';

const String kBaseUrl =
    "https://absensi.asiateknikmachinery.com/public/api/absensi";
const String kUploadBaseUrl =
    "https://absensi.asiateknikmachinery.com/public/uploads/absensi";

const String kPrefUserId = "user_id";
const String kPrefNama = "nama_lengkap";
const String kPrefNip = "nip";
const String kPrefJabatan = "jabatan";
const String kPrefDivisi = "divisi";

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const AbsensiApp());
}

class AbsensiApp extends StatelessWidget {
  const AbsensiApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Absensi Karyawan',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF2563EB)),
        useMaterial3: true,
      ),
      home: const AuthGatePage(),
    );
  }
}

Map<String, dynamic>? decodeJsonObject(
  http.Response response, {
  required void Function(String message) onError,
}) {
  final body = response.body.trim();
  final contentType = (response.headers['content-type'] ?? '').toLowerCase();

  if (body.isEmpty) {
    onError("Respons kosong dari server (HTTP ${response.statusCode}).");
    return null;
  }

  final looksLikeHtml =
      body.startsWith('<') ||
      body.startsWith('<!DOCTYPE') ||
      body.toLowerCase().contains('<html');

  if (!contentType.contains('application/json') && looksLikeHtml) {
    final snippet = body.substring(0, body.length > 160 ? 160 : body.length);
    onError(
      "Server mengembalikan HTML/bukan JSON (HTTP ${response.statusCode}): $snippet",
    );
    return null;
  }

  try {
    final decoded = jsonDecode(body);
    if (decoded is Map<String, dynamic>) {
      return decoded;
    }
    onError("Format JSON tidak sesuai (HTTP ${response.statusCode}).");
    return null;
  } on FormatException catch (e) {
    final snippet = body.substring(0, body.length > 160 ? 160 : body.length);
    onError(
      "FormatException (HTTP ${response.statusCode}): ${e.message} | $snippet",
    );
    return null;
  }
}

class UserSession {
  final int id;
  final String namaLengkap;
  final String nip;
  final String jabatan;
  final String divisi;

  const UserSession({
    required this.id,
    required this.namaLengkap,
    required this.nip,
    required this.jabatan,
    required this.divisi,
  });

  static Future<UserSession?> load() async {
    final prefs = await SharedPreferences.getInstance();
    final id = prefs.getInt(kPrefUserId);
    if (id == null || id <= 0) return null;
    return UserSession(
      id: id,
      namaLengkap: prefs.getString(kPrefNama) ?? 'Karyawan',
      nip: prefs.getString(kPrefNip) ?? '-',
      jabatan: prefs.getString(kPrefJabatan) ?? '-',
      divisi: prefs.getString(kPrefDivisi) ?? '-',
    );
  }

  static Future<void> saveFromJson(Map<String, dynamic> data) async {
    final prefs = await SharedPreferences.getInstance();
    final rawId = data['id'];
    final id = rawId is int
        ? rawId
        : int.tryParse(rawId?.toString() ?? '') ?? 0;

    await prefs.setInt(kPrefUserId, id);
    await prefs.setString(kPrefNama, (data['nama_lengkap'] ?? '').toString());
    await prefs.setString(kPrefNip, (data['nip'] ?? '').toString());
    await prefs.setString(kPrefJabatan, (data['jabatan'] ?? '').toString());
    await prefs.setString(kPrefDivisi, (data['divisi'] ?? '').toString());
  }

  static Future<void> clear() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(kPrefUserId);
    await prefs.remove(kPrefNama);
    await prefs.remove(kPrefNip);
    await prefs.remove(kPrefJabatan);
    await prefs.remove(kPrefDivisi);
  }
}

class AuthGatePage extends StatefulWidget {
  const AuthGatePage({super.key});

  @override
  State<AuthGatePage> createState() => _AuthGatePageState();
}

class _AuthGatePageState extends State<AuthGatePage> {
  @override
  void initState() {
    super.initState();
    _checkSession();
  }

  Future<void> _checkSession() async {
    final session = await UserSession.load();
    if (!mounted) return;
    if (session != null) {
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(builder: (_) => HomeShellPage(session: session)),
      );
    } else {
      Navigator.of(
        context,
      ).pushReplacement(MaterialPageRoute(builder: (_) => const LoginPage()));
    }
  }

  @override
  Widget build(BuildContext context) {
    return const Scaffold(body: Center(child: CircularProgressIndicator()));
  }
}

class LoginPage extends StatefulWidget {
  const LoginPage({super.key});

  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  final _nipController = TextEditingController();
  final _passwordController = TextEditingController();
  bool _obscure = true;
  bool _loading = false;
  String? _errorMsg;

  @override
  void dispose() {
    _nipController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _submitLogin() async {
    final nip = _nipController.text.trim();
    final password = _passwordController.text;

    if (nip.isEmpty || password.isEmpty) {
      setState(() => _errorMsg = "NIP dan password wajib diisi.");
      return;
    }

    setState(() {
      _loading = true;
      _errorMsg = null;
    });

    try {
      final response = await http
          .post(
            Uri.parse("$kBaseUrl/login"),
            headers: {
              'Accept': 'application/json',
              'Content-Type': 'application/x-www-form-urlencoded',
            },
            body: {'nip': nip, 'password': password},
          )
          .timeout(const Duration(seconds: 20));

      String? parseError;
      final json = decodeJsonObject(
        response,
        onError: (msg) => parseError = msg,
      );

      if (json == null) {
        setState(
          () => _errorMsg = parseError ?? "Gagal membaca respons login.",
        );
        return;
      }

      if (response.statusCode >= 400 || json['status'] != true) {
        setState(() {
          _errorMsg =
              (json['message'] ?? 'Login gagal (HTTP ${response.statusCode}).')
                  .toString();
        });
        return;
      }

      final data = json['data'];
      if (data is! Map<String, dynamic>) {
        setState(() => _errorMsg = "Data profil karyawan tidak valid.");
        return;
      }

      await UserSession.saveFromJson(data);
      final session = await UserSession.load();
      if (!mounted || session == null) return;

      Navigator.of(context).pushReplacement(
        MaterialPageRoute(builder: (_) => HomeShellPage(session: session)),
      );
    } on TimeoutException {
      setState(() => _errorMsg = "Koneksi ke server timeout.");
    } catch (e) {
      setState(() => _errorMsg = "Gagal terhubung ke server: $e");
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Icon(
                    Icons.fingerprint,
                    size: 64,
                    color: Color(0xFF2563EB),
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    "Absensi Karyawan",
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    "Masuk dengan NIP dan password Anda",
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.grey),
                  ),
                  const SizedBox(height: 28),
                  TextField(
                    controller: _nipController,
                    textInputAction: TextInputAction.next,
                    decoration: const InputDecoration(
                      labelText: "NIP",
                      border: OutlineInputBorder(),
                      prefixIcon: Icon(Icons.badge_outlined),
                    ),
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: _passwordController,
                    obscureText: _obscure,
                    onSubmitted: (_) => _loading ? null : _submitLogin(),
                    decoration: InputDecoration(
                      labelText: "Password",
                      border: const OutlineInputBorder(),
                      prefixIcon: const Icon(Icons.lock_outline),
                      suffixIcon: IconButton(
                        icon: Icon(
                          _obscure ? Icons.visibility : Icons.visibility_off,
                        ),
                        onPressed: () => setState(() => _obscure = !_obscure),
                      ),
                    ),
                  ),
                  if (_errorMsg != null) ...[
                    const SizedBox(height: 14),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: Colors.red.shade50,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: Colors.red.shade200),
                      ),
                      child: Text(
                        _errorMsg!,
                        style: TextStyle(
                          color: Colors.red.shade900,
                          fontSize: 13,
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 20),
                  FilledButton(
                    onPressed: _loading ? null : _submitLogin,
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 14),
                    ),
                    child: _loading
                        ? const SizedBox(
                            height: 20,
                            width: 20,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Text("Masuk"),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class HomeShellPage extends StatefulWidget {
  final UserSession session;
  const HomeShellPage({super.key, required this.session});

  @override
  State<HomeShellPage> createState() => _HomeShellPageState();
}

class _HomeShellPageState extends State<HomeShellPage> {
  int _currentIndex = 0;

  Future<void> _logout() async {
    await UserSession.clear();
    if (!mounted) return;
    Navigator.of(
      context,
    ).pushReplacement(MaterialPageRoute(builder: (_) => const LoginPage()));
  }

  @override
  Widget build(BuildContext context) {
    final pages = [
      AbsensiTab(session: widget.session),
      RiwayatTab(session: widget.session),
    ];

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.session.namaLengkap,
              style: const TextStyle(fontSize: 16),
            ),
            Text(
              "${widget.session.nip} • ${widget.session.jabatan}",
              style: const TextStyle(fontSize: 12, color: Colors.black54),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: "Keluar",
            icon: const Icon(Icons.logout),
            onPressed: _logout,
          ),
        ],
      ),
      body: pages[_currentIndex],
      bottomNavigationBar: NavigationBar(
        selectedIndex: _currentIndex,
        onDestinationSelected: (idx) => setState(() => _currentIndex = idx),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.location_on_outlined),
            label: "Absensi",
          ),
          NavigationDestination(icon: Icon(Icons.history), label: "Riwayat"),
        ],
      ),
    );
  }
}

class OfficeConfig {
  final String namaKantor;
  final double latitude;
  final double longitude;
  final double radiusMeter;

  const OfficeConfig({
    required this.namaKantor,
    required this.latitude,
    required this.longitude,
    required this.radiusMeter,
  });

  factory OfficeConfig.fromJson(Map<String, dynamic> json) {
    double toDouble(dynamic v, double fallback) {
      if (v is num) return v.toDouble();
      return double.tryParse(v?.toString() ?? '') ?? fallback;
    }

    return OfficeConfig(
      namaKantor: (json['nama_kantor'] ?? 'Kantor').toString(),
      latitude: toDouble(json['latitude'], 0),
      longitude: toDouble(json['longitude'], 0),
      radiusMeter: toDouble(json['radius_meter'], 50),
    );
  }
}

class AbsensiTab extends StatefulWidget {
  final UserSession session;
  const AbsensiTab({super.key, required this.session});

  @override
  State<AbsensiTab> createState() => _AbsensiTabState();
}

class _AbsensiTabState extends State<AbsensiTab> {
  final ImagePicker _picker = ImagePicker();

  OfficeConfig? _office;
  Position? _position;
  double? _distanceMeter;
  bool _isMockLocation = false;
  File? _selfieFile;

  bool _loadingConfig = true;
  bool _loadingLocation = false;
  bool _submitting = false;
  String? _statusError;
  String? _infoMessage;

  @override
  void initState() {
    super.initState();
    _initData();
  }

  Future<void> _initData() async {
    await _ambilPengaturanKantor();
    await _ambilLokasi();
  }

  Future<void> _ambilPengaturanKantor() async {
    setState(() {
      _loadingConfig = true;
      _statusError = null;
    });

    try {
      final response = await http
          .get(
            Uri.parse("$kBaseUrl/pengaturan-kantor"),
            headers: {'Accept': 'application/json'},
          )
          .timeout(const Duration(seconds: 20));

      String? parseError;
      final json = decodeJsonObject(
        response,
        onError: (msg) => parseError = msg,
      );

      if (json == null) {
        setState(() {
          _statusError =
              "Gagal mengambil pengaturan kantor: ${parseError ?? 'Format tidak valid'}";
        });
        return;
      }

      if (response.statusCode >= 400 ||
          json['status'] != true ||
          json['data'] == null) {
        setState(() {
          _statusError =
              "Gagal mengambil pengaturan kantor: ${json['message'] ?? 'HTTP ${response.statusCode}'}";
        });
        return;
      }

      setState(() {
        _office = OfficeConfig.fromJson(json['data'] as Map<String, dynamic>);
      });
      _recomputeDistance();
    } on TimeoutException {
      setState(
        () => _statusError =
            "Gagal mengambil pengaturan kantor: Request timeout.",
      );
    } catch (e) {
      setState(() => _statusError = "Gagal mengambil pengaturan kantor: $e");
    } finally {
      if (mounted) setState(() => _loadingConfig = false);
    }
  }

  LocationSettings _platformLocationSettings() {
    if (Platform.isIOS) {
      return AppleSettings(
        accuracy: LocationAccuracy.high,
        activityType: ActivityType.otherNavigation,
        pauseLocationUpdatesAutomatically: true,
        allowBackgroundLocationUpdates: false,
      );
    }
    return const LocationSettings(accuracy: LocationAccuracy.high);
  }

  Future<void> _ambilLokasi() async {
    setState(() {
      _loadingLocation = true;
      _statusError = null;
    });

    try {
      final serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) {
        setState(() => _statusError = "Layanan GPS / Lokasi belum aktif.");
        return;
      }

      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied) {
        setState(() => _statusError = "Izin lokasi ditolak.");
        return;
      }
      if (permission == LocationPermission.deniedForever) {
        setState(
          () => _statusError =
              "Izin lokasi diblokir permanen. Buka Settings > Privacy & Security > Location Services.",
        );
        return;
      }

      final pos = await Geolocator.getCurrentPosition(
        locationSettings: _platformLocationSettings(),
      );

      setState(() {
        _position = pos;
        // Di iOS, pos.isMocked tidak selalu dapat diandalkan.
        _isMockLocation = Platform.isAndroid ? pos.isMocked : false;
      });
      _recomputeDistance();
    } catch (e) {
      setState(() => _statusError = "Gagal mendapatkan lokasi GPS: $e");
    } finally {
      if (mounted) setState(() => _loadingLocation = false);
    }
  }

  void _recomputeDistance() {
    if (_office == null || _position == null) return;
    final dist = Geolocator.distanceBetween(
      _position!.latitude,
      _position!.longitude,
      _office!.latitude,
      _office!.longitude,
    );
    setState(() => _distanceMeter = dist);
  }

  bool get _inRadius {
    if (_office == null || _distanceMeter == null) return false;
    return _distanceMeter! <= _office!.radiusMeter;
  }

  Future<void> _ambilSelfie() async {
    try {
      final picked = await _picker.pickImage(
        source: ImageSource.camera,
        preferredCameraDevice: CameraDevice.front,
        imageQuality: 70,
        maxWidth: 1080,
      );
      if (picked != null) {
        setState(() => _selfieFile = File(picked.path));
      }
    } catch (e) {
      setState(() => _statusError = "Gagal membuka kamera: $e");
    }
  }

  Future<void> _kirimAbsensi(String tipe) async {
    setState(() {
      _infoMessage = null;
      _statusError = null;
    });

    if (_isMockLocation) {
      setState(
        () => _statusError =
            "Fake GPS / Mock Location terdeteksi. Matikan aplikasi lokasi palsu.",
      );
      return;
    }
    if (_position == null) {
      setState(() => _statusError = "Lokasi GPS belum tersedia.");
      return;
    }
    if (!_inRadius) {
      setState(
        () =>
            _statusError = "Anda berada di luar radius kantor yang diizinkan.",
      );
      return;
    }
    if (_selfieFile == null) {
      setState(() => _statusError = "Ambil foto selfie terlebih dahulu.");
      return;
    }

    setState(() => _submitting = true);

    try {
      final endpoint = tipe == 'checkin' ? 'checkin' : 'checkout';
      final request = http.MultipartRequest(
        'POST',
        Uri.parse("$kBaseUrl/$endpoint"),
      );

      request.headers['Accept'] = 'application/json';
      request.fields['user_id'] = widget.session.id.toString();
      request.fields['latitude'] = _position!.latitude.toString();
      request.fields['longitude'] = _position!.longitude.toString();
      request.fields['jarak_meter'] = (_distanceMeter ?? 0).toStringAsFixed(1);
      request.fields['platform'] = Platform.operatingSystem;

      request.files.add(
        await http.MultipartFile.fromPath('foto', _selfieFile!.path),
      );

      final streamed = await request.send().timeout(
        const Duration(seconds: 30),
      );
      final response = await http.Response.fromStream(streamed);

      String? parseError;
      final json = decodeJsonObject(
        response,
        onError: (msg) => parseError = msg,
      );

      if (json == null) {
        setState(
          () => _statusError =
              "Gagal memproses respons absensi: ${parseError ?? ''}",
        );
        return;
      }

      if (response.statusCode >= 400 || json['status'] != true) {
        setState(() {
          _statusError =
              (json['message'] ??
                      'Absensi gagal (HTTP ${response.statusCode}).')
                  .toString();
        });
        return;
      }

      setState(() {
        _infoMessage = (json['message'] ?? 'Absensi berhasil disimpan.')
            .toString();
        _selfieFile = null;
      });
    } on TimeoutException {
      setState(() => _statusError = "Pengiriman absensi timeout.");
    } catch (e) {
      setState(() => _statusError = "Gagal terhubung ke server: $e");
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final radiusText = _office == null
        ? '-'
        : '${_office!.radiusMeter.toStringAsFixed(0)} m';
    final distText = _distanceMeter == null
        ? '-'
        : '${_distanceMeter!.toStringAsFixed(1)} m';

    return RefreshIndicator(
      onRefresh: _initData,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        "Status Geofencing",
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      IconButton(
                        tooltip: "Refresh GPS & Kantor",
                        onPressed: (_loadingConfig || _loadingLocation)
                            ? null
                            : _initData,
                        icon: const Icon(Icons.refresh),
                      ),
                    ],
                  ),
                  if (_loadingConfig || _loadingLocation)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 8),
                      child: LinearProgressIndicator(),
                    ),
                  Text("Kantor: ${_office?.namaKantor ?? 'Memuat...'}"),
                  Text("Jarak ke kantor: $distText (Radius: $radiusText)"),
                  if (_position != null)
                    Text(
                      "Koordinat: ${_position!.latitude.toStringAsFixed(6)}, ${_position!.longitude.toStringAsFixed(6)}",
                      style: const TextStyle(
                        fontSize: 12,
                        color: Colors.black54,
                      ),
                    ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    children: [
                      Chip(
                        label: Text(
                          _inRadius ? "Dalam Radius" : "Di Luar Radius",
                        ),
                        backgroundColor: _inRadius
                            ? Colors.green.shade100
                            : Colors.orange.shade100,
                      ),
                      if (_isMockLocation)
                        Chip(
                          label: const Text("Mock GPS Terdeteksi"),
                          backgroundColor: Colors.red.shade100,
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    "Foto Selfie",
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 10),
                  if (_selfieFile != null)
                    ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: Image.file(
                        _selfieFile!,
                        height: 220,
                        fit: BoxFit.cover,
                      ),
                    )
                  else
                    Container(
                      height: 160,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: Colors.grey.shade100,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: Colors.grey.shade300),
                      ),
                      child: const Text("Belum ada foto selfie"),
                    ),
                  const SizedBox(height: 10),
                  OutlinedButton.icon(
                    onPressed: _submitting ? null : _ambilSelfie,
                    icon: const Icon(Icons.camera_alt),
                    label: const Text("Ambil Selfie"),
                  ),
                ],
              ),
            ),
          ),
          if (_statusError != null) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.red.shade50,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: Colors.red.shade200),
              ),
              child: Text(
                _statusError!,
                style: TextStyle(color: Colors.red.shade900),
              ),
            ),
          ],
          if (_infoMessage != null) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.green.shade50,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: Colors.green.shade200),
              ),
              child: Text(
                _infoMessage!,
                style: TextStyle(color: Colors.green.shade900),
              ),
            ),
          ],
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  onPressed: _submitting
                      ? null
                      : () => _kirimAbsensi('checkin'),
                  icon: const Icon(Icons.login),
                  label: const Text("Absen Masuk"),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton.tonalIcon(
                  onPressed: _submitting
                      ? null
                      : () => _kirimAbsensi('checkout'),
                  icon: const Icon(Icons.logout),
                  label: const Text("Absen Pulang"),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class RiwayatTab extends StatefulWidget {
  final UserSession session;
  const RiwayatTab({super.key, required this.session});

  @override
  State<RiwayatTab> createState() => _RiwayatTabState();
}

class _RiwayatTabState extends State<RiwayatTab> {
  bool _loading = true;
  String? _error;
  List<Map<String, dynamic>> _items = [];

  @override
  void initState() {
    super.initState();
    _loadRiwayat();
  }

  Future<void> _loadRiwayat() async {
    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final response = await http
          .get(
            Uri.parse("$kBaseUrl/riwayat/${widget.session.id}"),
            headers: {'Accept': 'application/json'},
          )
          .timeout(const Duration(seconds: 20));

      String? parseError;
      final json = decodeJsonObject(
        response,
        onError: (msg) => parseError = msg,
      );

      if (json == null) {
        setState(() => _error = parseError ?? "Gagal memuat riwayat.");
        return;
      }

      if (response.statusCode >= 400 || json['status'] != true) {
        setState(
          () =>
              _error = (json['message'] ?? 'Gagal memuat riwayat.').toString(),
        );
        return;
      }

      final rawData = json['data'];
      if (rawData is List) {
        _items = rawData.whereType<Map<String, dynamic>>().toList();
      } else {
        _items = [];
      }
      setState(() {});
    } on TimeoutException {
      setState(() => _error = "Permintaan riwayat timeout.");
    } catch (e) {
      setState(() => _error = "Gagal terhubung ke server: $e");
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  String _buildFotoUrl(String foto) {
    final trimmed = foto.trim();
    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      return trimmed;
    }
    final clean = trimmed.startsWith('/') ? trimmed.substring(1) : trimmed;
    return "$kUploadBaseUrl/$clean";
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }

    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(_error!, textAlign: TextAlign.center),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: _loadRiwayat,
                child: const Text("Coba Lagi"),
              ),
            ],
          ),
        ),
      );
    }

    if (_items.isEmpty) {
      return RefreshIndicator(
        onRefresh: _loadRiwayat,
        child: ListView(
          children: const [
            SizedBox(height: 120),
            Center(child: Text("Belum ada riwayat absensi.")),
          ],
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: _loadRiwayat,
      child: ListView.separated(
        padding: const EdgeInsets.all(12),
        itemCount: _items.length,
        separatorBuilder: (_, _) => const SizedBox(height: 8),
        itemBuilder: (context, index) {
          final item = _items[index];
          final tanggal = (item['tanggal'] ?? '-').toString();
          final masuk = (item['jam_masuk'] ?? '-').toString();
          final pulang = (item['jam_pulang'] ?? '-').toString();
          final status = (item['status'] ?? '-').toString();
          final foto = (item['foto_masuk'] ?? '').toString();

          return Card(
            child: ListTile(
              leading: foto.isNotEmpty
                  ? ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: Image.network(
                        _buildFotoUrl(foto),
                        width: 52,
                        height: 52,
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) =>
                            const Icon(Icons.broken_image),
                      ),
                    )
                  : const Icon(Icons.person_outline, size: 36),
              title: Text("$tanggal • $status"),
              subtitle: Text("Masuk: $masuk  |  Pulang: $pulang"),
            ),
          );
        },
      ),
    );
  }
}
