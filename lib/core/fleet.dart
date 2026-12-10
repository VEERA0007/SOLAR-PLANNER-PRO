import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'backend_service.dart';
import 'sun.dart';

/// Passwords and API secrets for inverter portals. They are kept in the phone's encrypted
/// storage (Android Keystore) so the app can refresh live values without asking every time.
/// When encrypted storage is unavailable the values only live in memory until the app closes.
class CredStore {
  static const FlutterSecureStorage _s = FlutterSecureStorage();
  static final Map<String, String> _mem = {};

  static Future<void> save(String key, String value) async {
    _mem[key] = value;
    try {
      await _s.write(key: key, value: value);
    } catch (_) {}
  }

  static Future<String> read(String key) async {
    try {
      final v = await _s.read(key: key);
      if (v != null) return v;
    } catch (_) {}
    return _mem[key] ?? '';
  }

  static Future<void> delete(String key) async {
    _mem.remove(key);
    try {
      await _s.delete(key: key);
    } catch (_) {}
  }
}

/// Location & Customer Account information synced from the server's inverters.xlsx & customers.xlsx.
class ServerPlantAccountInfo {
  final String customerMobile;
  final String customerName;
  final String customerEmail;
  final String locationAddress;
  final String city;
  final String state;
  final double? latitude;
  final double? longitude;
  final String discomName;
  final String consumerNumber;
  final String tariffCategory;
  final String phaseType;
  final String installationDate;
  final String panelBrand;
  final String inverterModel;
  final String portalUsername;
  final bool hasSavedPassword;
  final String notes;
  final bool serverManaged;

  const ServerPlantAccountInfo({
    this.customerMobile = '',
    this.customerName = '',
    this.customerEmail = '',
    this.locationAddress = '',
    this.city = '',
    this.state = '',
    this.latitude,
    this.longitude,
    this.discomName = '',
    this.consumerNumber = '',
    this.tariffCategory = '',
    this.phaseType = '',
    this.installationDate = '',
    this.panelBrand = '',
    this.inverterModel = '',
    this.portalUsername = '',
    this.hasSavedPassword = false,
    this.notes = '',
    this.serverManaged = false,
  });

  Map<String, dynamic> toJson() => {
        'customerMobile': customerMobile,
        'customerName': customerName,
        'customerEmail': customerEmail,
        'locationAddress': locationAddress,
        'city': city,
        'state': state,
        if (latitude != null) 'latitude': latitude,
        if (longitude != null) 'longitude': longitude,
        'discomName': discomName,
        'consumerNumber': consumerNumber,
        'tariffCategory': tariffCategory,
        'phaseType': phaseType,
        'installationDate': installationDate,
        'panelBrand': panelBrand,
        'inverterModel': inverterModel,
        'portalUsername': portalUsername,
        'hasSavedPassword': hasSavedPassword,
        'notes': notes,
        'serverManaged': serverManaged,
      };

  factory ServerPlantAccountInfo.fromJson(Map<String, dynamic> j) => ServerPlantAccountInfo(
        customerMobile: (j['customerMobile'] as String?) ?? '',
        customerName: (j['customerName'] as String?) ?? '',
        customerEmail: (j['customerEmail'] as String?) ?? '',
        locationAddress: (j['locationAddress'] as String?) ?? '',
        city: (j['city'] as String?) ?? '',
        state: (j['state'] as String?) ?? '',
        latitude: (j['latitude'] as num?)?.toDouble(),
        longitude: (j['longitude'] as num?)?.toDouble(),
        discomName: (j['discomName'] as String?) ?? '',
        consumerNumber: (j['consumerNumber'] as String?) ?? '',
        tariffCategory: (j['tariffCategory'] as String?) ?? '',
        phaseType: (j['phaseType'] as String?) ?? '',
        installationDate: (j['installationDate'] as String?) ?? '',
        panelBrand: (j['panelBrand'] as String?) ?? '',
        inverterModel: (j['inverterModel'] as String?) ?? '',
        portalUsername: (j['portalUsername'] as String?) ?? '',
        hasSavedPassword: j['hasSavedPassword'] == true,
        notes: (j['notes'] as String?) ?? '',
        serverManaged: j['serverManaged'] != false,
      );
}

/// One inverter plant an employee follows. A customer has exactly one (kept separately).
class FleetPlant {
  final String id;
  String label;
  InverterConfig cfg;
  InverterSnapshot? snap;
  String error;
  int checkedMs; // last attempt, successful or not
  ServerPlantAccountInfo? accountInfo;

  FleetPlant({required this.id, this.label = '', required this.cfg, this.snap, this.error = '', this.checkedMs = 0, this.accountInfo});

  String get title {
    if (label.isNotEmpty) return label;
    final n = snap?.plantName ?? '';
    return n.isNotEmpty ? n : (kInverterBrands.where((b) => b.$1 == cfg.brand).map((b) => b.$2).firstOrNull ?? cfg.brand);
  }

  Map<String, dynamic> toJson() => {
        'id': id, 'label': label, 'cfg': cfg.toJson(), 'snap': snap?.toJson(), 'error': error, 'checkedMs': checkedMs, if (accountInfo != null) 'accountInfo': accountInfo!.toJson(),
      };

  factory FleetPlant.fromJson(Map<String, dynamic> j) => FleetPlant(
        id: (j['id'] as String?) ?? '',
        label: (j['label'] as String?) ?? '',
        cfg: InverterConfig.fromJson(((j['cfg'] as Map?) ?? const {}).cast<String, dynamic>()),
        snap: j['snap'] is Map ? InverterSnapshot.fromJson((j['snap'] as Map).cast<String, dynamic>()) : null,
        error: (j['error'] as String?) ?? '',
        checkedMs: (j['checkedMs'] as num?)?.toInt() ?? 0,
        accountInfo: j['accountInfo'] is Map ? ServerPlantAccountInfo.fromJson((j['accountInfo'] as Map).cast<String, dynamic>()) : null,
      );
}

enum AlertLevel { critical, warning, info }

class OmAlert {
  final String plantId, plantName, title, detail;
  final AlertLevel level;
  final int atMs;
  const OmAlert({required this.plantId, required this.plantName, required this.level, required this.title, required this.detail, required this.atMs});
}

/// O&M alerts worked out from what each inverter portal last reported.
List<OmAlert> buildOmAlerts(List<FleetPlant> plants, {required double lat, required double lon, DateTime? now}) {
  final t = now ?? DateTime.now();
  final alt = solarPosition(t, lat, lon).alt;
  final day = alt > 10;
  final out = <OmAlert>[];
  for (final p in plants) {
    final s = p.snap;
    final name = p.title;
    final at = s?.syncedAt ?? p.checkedMs;
    void add(AlertLevel l, String title, String detail) =>
        out.add(OmAlert(plantId: p.id, plantName: name, level: l, title: title, detail: detail, atMs: at));

    if (s == null) {
      if (p.error.isNotEmpty) add(AlertLevel.warning, 'Not synced yet', p.error);
      continue;
    }
    if (p.error.isNotEmpty) add(AlertLevel.warning, 'Live sync failed', '${p.error} Showing the last values received.');
    final ageH = (t.millisecondsSinceEpoch - s.syncedAt) / 3600000.0;
    if (ageH >= 2) add(AlertLevel.warning, 'Data is ${ageH.floor()} h old', 'The last successful sync was ${ageH.floor()} hours ago.');

    final status = s.plantStatus.toLowerCase();
    if (status == 'fault') add(AlertLevel.critical, 'Inverter fault', 'The portal reports a fault on this inverter. Check the error code on the inverter display.');
    if (status == 'offline' && day) add(AlertLevel.critical, 'Inverter offline in daylight', 'No output while the sun is up (${alt.round()}° high). Check AC supply, breaker and grid.');
    if (s.loggerStatus.toLowerCase() == 'offline') add(AlertLevel.warning, 'Data logger offline', 'The Wi-Fi / 4G data logger is not reporting. Check the router and logger lights.');

    final temp = s.inverterTempC;
    if (temp != null && temp >= 65) {
      add(AlertLevel.critical, 'Inverter overheating', '${temp.toStringAsFixed(0)} °C. Clear the vents and shade the unit.');
    } else if (temp != null && temp >= 55) {
      add(AlertLevel.warning, 'Inverter running hot', '${temp.toStringAsFixed(0)} °C. Check ventilation.');
    }

    final v = s.gridVoltageV;
    if (v != null && v > 50) {
      final threePhase = v > 300;
      final low = threePhase ? 360.0 : 195.0, high = threePhase ? 460.0 : 258.0;
      if (v < low || v > high) add(AlertLevel.warning, 'Grid voltage out of range', '${v.toStringAsFixed(0)} V (normal ${low.round()}-${high.round()} V).');
    }

    final soc = s.batterySocPct;
    if (soc != null && soc > 0 && soc <= 15) add(AlertLevel.warning, 'Battery low', 'State of charge ${soc.toStringAsFixed(0)}%.');

    if (day && alt > 40 && s.ratedKw > 0 && status != 'offline' && status != 'fault') {
      final expected = s.ratedKw * clearSky(alt).ghi / 1000 * 0.75;
      if (expected > 0.5 && s.currentKw < expected * 0.2 && ageH < 1) {
        add(AlertLevel.warning, 'Low output', '${s.currentKw.toStringAsFixed(2)} kW now against about ${expected.toStringAsFixed(1)} kW expected in clear sky. Check for cloud, dust or shade.');
      }
    }
  }
  out.sort((a, b) => a.level.index.compareTo(b.level.index));
  return out;
}
