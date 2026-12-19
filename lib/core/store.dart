import 'accounts.dart';
import 'admin_directory.dart';
import 'emp_data.dart';
import 'fleet.dart';
import 'role_hierarchy.dart';
import 'service_data.dart';
import 'appliance_data.dart';
import 'backend_service.dart';
import 'cloud_otp_service.dart';
import 'media_cache.dart';
import 'org_sync.dart';
import 'firebase_auth_service.dart';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'calc.dart';
import 'sun.dart';
import 'i18n.dart';
import 'geo.dart';
import 'solar_data.dart';
import 'tariff.dart';
export 'store_consts.dart';
export 'accounts.dart' show UserRole, Account;

class Site {
  String city, label;
  double lat, lon, kwp, tariff;
  bool auto;
  Site({
    this.city = 'Hyderabad',
    this.label = 'Telangana, India',
    this.lat = 17.385,
    this.lon = 78.4867,
    this.kwp = 3.74,
    this.tariff = 7.2,
    this.auto = true,
  });

  Map<String, dynamic> toJson() =>
      {'city': city, 'label': label, 'lat': lat, 'lon': lon, 'kwp': kwp, 'tariff': tariff, 'auto': auto};

  factory Site.fromJson(Map<String, dynamic> j) {
    final d = Site();
    double n(String k, double def) => (j[k] is num) ? (j[k] as num).toDouble() : def;
    return Site(
      city: (j['city'] as String?) ?? d.city,
      label: (j['label'] as String?) ?? d.label,
      lat: n('lat', d.lat),
      lon: n('lon', d.lon),
      kwp: n('kwp', d.kwp),
      tariff: n('tariff', d.tariff),
      auto: (j['auto'] as bool?) ?? true,
    );
  }
}

/// Owner and plant details (Profile dialog). System capacity lives in [Site.kwp].
class Profile {
  String name, serviceNo, mobile, pin, email, address;
  String roofType, panel, inverter, commission, helpline;
  double roofSqft;
  int warranty;
  Profile({
    this.name = '',
    this.serviceNo = '',
    this.mobile = '',
    this.pin = '',
    this.email = '',
    this.address = '',
    this.roofType = 'rcc',
    this.panel = '',
    this.inverter = '',
    this.commission = '',
    this.helpline = '',
    this.roofSqft = 700,
    this.warranty = 25,
  });

  Map<String, dynamic> toJson() => {
        'name': name, 'serviceNo': serviceNo, 'mobile': mobile, 'pin': pin, 'email': email,
        'address': address, 'roofType': roofType, 'panel': panel, 'inverter': inverter,
        'commission': commission, 'helpline': helpline, 'roofSqft': roofSqft, 'warranty': warranty,
      };

  factory Profile.fromJson(Map<String, dynamic> j) {
    final d = Profile();
    String t(String k, String def) => (j[k] as String?) ?? def;
    return Profile(
      name: t('name', ''), serviceNo: t('serviceNo', ''), mobile: t('mobile', ''), pin: t('pin', ''),
      email: t('email', ''), address: t('address', ''), roofType: t('roofType', d.roofType),
      panel: t('panel', ''), inverter: t('inverter', ''), commission: t('commission', ''), helpline: t('helpline', ''),
      roofSqft: (j['roofSqft'] as num?)?.toDouble() ?? d.roofSqft,
      warranty: (j['warranty'] as num?)?.toInt() ?? d.warranty,
    );
  }

  /// Commission date parsed from dd/mm/yyyy, or null.
  DateTime? get commissionDate {
    final m = RegExp(r'^(\d{1,2})[/\-.](\d{1,2})[/\-.](\d{4})$').firstMatch(commission.trim());
    if (m == null) return null;
    try {
      return DateTime(int.parse(m[3]!), int.parse(m[2]!), int.parse(m[1]!));
    } catch (_) {
      return null;
    }
  }

  DateTime? get warrantyEnds {
    final c = commissionDate;
    return c == null ? null : DateTime(c.year + warranty, c.month, c.day);
  }
}

/// User preferences (Settings dialog).
class Prefs {
  String lang, stateId, discomId, category;
  bool? dark; // null = follow the device
  bool battery, autoSync, cloudAlerts, omAlerts;
  int dustDays;
  double textScale; // user text/screen size on top of the automatic fit (1.0 = auto)
  String backendUrl; // optional Render / Cloud Run proxy URL for live DISCOM & Inverter portal sync
  String cloudOtpUrl; // shared Cloudflare OTP Worker URL (workers.dev or custom domain)

  Prefs({
    this.lang = 'en',
    this.stateId = 'telangana',
    this.discomId = '',
    this.category = 'domestic',
    this.dark,
    this.battery = false,
    this.autoSync = true,
    this.cloudAlerts = true,
    this.omAlerts = true,
    this.dustDays = 30,
    this.textScale = 1.0,
    this.backendUrl = '',
    this.cloudOtpUrl = '',
  });

  Map<String, dynamic> toJson() => {
        'lang': lang, 'stateId': stateId, 'discomId': discomId, 'category': category, 'dark': dark,
        'battery': battery, 'autoSync': autoSync, 'cloudAlerts': cloudAlerts, 'omAlerts': omAlerts, 'dustDays': dustDays,
        'textScale': textScale, 'backendUrl': backendUrl, 'cloudOtpUrl': cloudOtpUrl,
      };

  factory Prefs.fromJson(Map<String, dynamic> j) {
    final d = Prefs();
    return Prefs(
      lang: (j['lang'] as String?) ?? d.lang,
      stateId: (j['stateId'] as String?) ?? d.stateId,
      discomId: (j['discomId'] as String?) ?? '',
      category: (j['category'] as String?) ?? d.category,
      dark: j['dark'] as bool?,
      battery: (j['battery'] as bool?) ?? false,
      autoSync: (j['autoSync'] as bool?) ?? true,
      cloudAlerts: (j['cloudAlerts'] as bool?) ?? true,
      omAlerts: (j['omAlerts'] as bool?) ?? true,
      dustDays: (j['dustDays'] as num?)?.toInt() ?? 30,
      textScale: ((j['textScale'] as num?)?.toDouble() ?? 1.0).clamp(.8, 1.4),
      backendUrl: (j['backendUrl'] as String?) ?? '',
      cloudOtpUrl: (j['cloudOtpUrl'] as String?) ?? '',
    );
  }
}

class Brand {
  String company, phone, note;
  Brand({
    this.company = 'Gensolar',
    this.phone = '',
    this.note = 'Estimate only. Final design, cost and subsidy subject to site survey and DISCOM approval.',
  });

  Map<String, dynamic> toJson() => {'company': company, 'phone': phone, 'note': note};

  factory Brand.fromJson(Map<String, dynamic> j) {
    final d = Brand();
    return Brand(
      company: (j['company'] as String?) ?? d.company,
      phone: (j['phone'] as String?) ?? d.phone,
      note: (j['note'] as String?) ?? d.note,
    );
  }
}

class Appliance {
  String id, name;
  double watts, hours;
  int qty, start;
  bool backup; // keep running on battery during a power cut
  Appliance({
    required this.id,
    required this.name,
    required this.watts,
    required this.qty,
    required this.hours,
    required this.start,
    this.backup = false,
  });

  Map<String, dynamic> toJson() =>
      {'id': id, 'name': name, 'watts': watts, 'qty': qty, 'hours': hours, 'start': start, 'backup': backup};

  factory Appliance.fromJson(Map<String, dynamic> j) => Appliance(
        id: (j['id'] as String?) ?? DateTime.now().microsecondsSinceEpoch.toString(),
        name: (j['name'] as String?) ?? 'Appliance',
        watts: (j['watts'] as num?)?.toDouble() ?? 0,
        qty: (j['qty'] as num?)?.toInt() ?? 1,
        hours: (j['hours'] as num?)?.toDouble() ?? 0,
        start: (j['start'] as num?)?.toInt() ?? 0,
        backup: (j['backup'] as bool?) ?? false,
      );
}

class Customer {
  String usc, name, phone, address;
  Customer({this.usc = '', this.name = '', this.phone = '', this.address = ''});
  Map<String, dynamic> toJson() => {'usc': usc, 'name': name, 'phone': phone, 'address': address};
  factory Customer.fromJson(Map<String, dynamic> j) => Customer(
        usc: (j['usc'] as String?) ?? '',
        name: (j['name'] as String?) ?? '',
        phone: (j['phone'] as String?) ?? '',
        address: (j['address'] as String?) ?? '',
      );
}

class SavedRecord {
  String id;
  int savedAt;
  Customer customer;
  EstimateInput input;
  SavedRecord({required this.id, required this.savedAt, required this.customer, required this.input});
  EstimateResult get result => calculate(input);
  Map<String, dynamic> toJson() =>
      {'id': id, 'savedAt': savedAt, 'customer': customer.toJson(), 'input': input.toJson()};
  factory SavedRecord.fromJson(Map<String, dynamic> j) => SavedRecord(
        id: (j['id'] as String?) ?? '',
        savedAt: (j['savedAt'] as num?)?.toInt() ?? 0,
        customer: Customer.fromJson((j['customer'] as Map?)?.cast<String, dynamic>() ?? {}),
        input: EstimateInput.fromJson((j['input'] as Map?)?.cast<String, dynamic>() ?? {}),
      );
}

/// App-wide state with simple persistence in SharedPreferences.
class AppState extends ChangeNotifier {
  SharedPreferences? _p;
  Site site = Site();
  Brand brand = Brand();
  List<Appliance> appliances = [];
  List<SavedRecord> records = [];
  Profile profile = Profile();
  Prefs prefs = Prefs();
  TariffBook? book;
  Place? place;
  MonthlyPsh? monthly;
  DateTime? lastCleaned;
  List<ServiceEntry> services = [];
  WeatherNow? weather;
  Irradiance? irr;
  DateTime? lastSync;
  bool syncing = false;
  int tab = 0;
  ApplCfg appl = ApplCfg();
  Rates rates = const Rates();
  List<ApplRecord> applHistory = [];
  InverterConfig inverterCfg = InverterConfig();
  InverterSnapshot? inverterSnap;
  List<UscHistoryItem> uscHistory = [];
  String lastRoofMapB64 = '';
  String customerPhoto = '';
  String adminPhoto = '';

  // ----- sign-in, employee workspace and inverter fleet -----
  UserRole? role; // null = signed out
  String loginMobile = '';
  String centralSessionToken = '';
  int centralSessionExpiresAtMs = 0;
  int offlineGraceUntilMs = 0;
  bool isOfflineRestricted = false;
  String revocationNotice = '';
  bool _centralRevalidating = false;
  final AdminDirectoryStore directory = AdminDirectoryStore();

  String get resolvedCloudOtpUrl =>
      CloudOtpService.resolveEffectiveCloudOtpUrl(prefs.cloudOtpUrl);
  bool get isCloudOtpConfigured => resolvedCloudOtpUrl.isNotEmpty;

  void clearRevocationNotice() {
    if (revocationNotice.isEmpty) return;
    revocationNotice = '';
    notifyListeners();
  }
  final EmpData emp = EmpData();
  List<FleetPlant> fleet = [];
  String activePlantId = '';
  bool refreshing = false;
  bool loaded = false;
  DateTime? lastInverterRefresh;
  bool autoBackgroundSyncEnabled = false;
  String serverBackgroundSyncAtIst = '';
  bool orgSyncing = false;
  bool firebaseConnected = false;
  String orgSyncStatus = 'Auto-sync ready';
  String effectiveSyncServerUrl = '';
  DateTime? lastOrgSync;
  DateTime? _lastAutoOrgSyncAttempt;
  int cachedImagesCount = 0;
  int pendingImagesCount = 0;
  FirebaseAuthUser? firebaseUser;
  bool firebaseCloudSynced = false;
  int firebasePushedCount = 0;
  int firebasePulledCount = 0;
  bool firebaseAuthBusy = false;
  String firebaseAuthMessage = '';

  bool get isFirebaseSignedIn => firebaseUser != null && firebaseUser!.uid.isNotEmpty;
  bool get isFirebaseCloudVerified => firebaseUser != null && firebaseUser!.canWriteFirestore;
  String get firebaseUserLabel => firebaseUser == null
      ? 'Not connected'
      : (firebaseUser!.email.isNotEmpty ? firebaseUser!.email : firebaseUser!.uid);

  /// Set by Appliance Analysis; the Estimator picks it up when it opens.
  EstimateInput? estimatePush;

  // estimator working state (kept when switching tabs)
  Customer customer = Customer();
  EstimateInput input = EstimateInput();
  EstimateResult? result;

  Future<void> load() async {
    try {
      _p = await SharedPreferences.getInstance();
      final p = _p!;
      Map<String, dynamic>? obj(String k) {
        final s = p.getString(k);
        if (s == null) return null;
        final v = jsonDecode(s);
        return v is Map ? v.cast<String, dynamic>() : null;
      }

      List<dynamic>? list(String k) {
        final s = p.getString(k);
        if (s == null) return null;
        final v = jsonDecode(s);
        return v is List ? v : null;
      }

      final s = obj('site');
      if (s != null) site = Site.fromJson(s);
      final b = obj('brand');
      if (b != null) brand = Brand.fromJson(b);
      final a = list('appliances');
      if (a != null) {
        appliances = a.whereType<Map>().map((e) => Appliance.fromJson(e.cast<String, dynamic>())).toList();
      }
      final r = list('records');
      if (r != null) {
        records = r.whereType<Map>().map((e) => SavedRecord.fromJson(e.cast<String, dynamic>())).toList();
      }
      final sv = list('services');
      if (sv != null) services = sv.whereType<Map>().map((e) => ServiceEntry.fromJson(e.cast<String, dynamic>())).toList();
      final ap = obj('appl');
      if (ap != null) appl = ApplCfg.fromJson(ap);
      final rt = obj('appl_rates');
      if (rt != null) rates = Rates.fromJson(rt);
      final ah = list('appl_hist');
      if (ah != null) applHistory = ah.whereType<Map>().map((e) => ApplRecord.fromJson(e.cast<String, dynamic>())).toList();
      final ic = obj('inverter_cfg');
      if (ic != null) inverterCfg = InverterConfig.fromJson(ic);
      final isnp = obj('inverter_snap');
      if (isnp != null) inverterSnap = InverterSnapshot.fromJson(isnp);
      final uh = list('usc_history');
      if (uh != null) uscHistory = uh.whereType<Map>().map((e) => UscHistoryItem.fromJson(e.cast<String, dynamic>())).toList();
      final pr = obj('profile');
      if (pr != null) profile = Profile.fromJson(pr);
      directory.loadFromPrefs(p);
      centralSessionToken = p.getString(CloudOtpService.prefCentralTokenKey) ?? '';
      centralSessionExpiresAtMs = p.getInt(CloudOtpService.prefCentralExpiresMsKey) ?? 0;
      offlineGraceUntilMs = p.getInt(CloudOtpService.prefOfflineGraceMsKey) ?? 0;
      final sess = obj('session');
      if (sess != null) {
        final a = accountFor((sess['mobile'] as String?) ?? '');
        if (a != null && a.active) {
          final nowMs = DateTime.now().millisecondsSinceEpoch;
          if (centralSessionToken.isNotEmpty &&
              ((centralSessionExpiresAtMs > 0 && nowMs > centralSessionExpiresAtMs) ||
                  (offlineGraceUntilMs > 0 && nowMs > offlineGraceUntilMs))) {
            centralSessionToken = '';
            offlineGraceUntilMs = 0;
            centralSessionExpiresAtMs = 0;
            p.remove('session');
            p.remove(CloudOtpService.prefCentralTokenKey);
            p.remove(CloudOtpService.prefCentralExpiresMsKey);
            p.remove(CloudOtpService.prefOfflineGraceMsKey);
            revocationNotice = 'Offline grace period expired. Please verify mobile OTP again with laptop server connected.';
          } else {
            role = a.role;
            loginMobile = a.mobile;
          }
        }
      }
      final fl = list('fleet');
      if (fl != null) fleet = fl.whereType<Map>().map((e) => FleetPlant.fromJson(e.cast<String, dynamic>())).toList();
      activePlantId = p.getString('activePlant') ?? '';
      customerPhoto = p.getString('cust_photo') ?? '';
      adminPhoto = p.getString('admin_photo') ?? '';
      emp.load(p);
      final pf = obj('prefs');
      if (pf != null) prefs = Prefs.fromJson(pf);
      final lc = p.getInt('lastCleaned');
      if (lc != null) lastCleaned = DateTime.fromMillisecondsSinceEpoch(lc);
      final ls = p.getInt('lastSync');
      if (ls != null) lastSync = DateTime.fromMillisecondsSinceEpoch(ls);
    } catch (_) {
      if (appliances.isEmpty) appliances = _defaultAppliances();
    }
    if (appliances.isEmpty && (_p?.getString('appliances') == null)) appliances = _defaultAppliances();
    site.auto = prefs.autoSync;
    emp.addListener(_onEmpChanged);
    try {
      firebaseUser = await FirebaseAuthService.restoreSession();
    } catch (_) {}
    await _loadTariffs();
    _syncDerived();
    loaded = true;
    notifyListeners();
  }

  Future<void> _loadTariffs() async {
    book = await TariffBook.load(
      cached: _p?.getString('tariffs'),
      onFresh: (raw) => _p?.setString('tariffs', raw),
    );
    if (prefs.discomId.isEmpty || !st.discoms.any((d) => d.id == prefs.discomId)) {
      prefs.discomId = st.discoms.first.id;
    }
  }

  List<Appliance> _defaultAppliances() {
    var i = 0;
    Appliance a(String n, double w, int q, double h, int s) =>
        Appliance(id: 'd${i++}', name: n, watts: w, qty: q, hours: h, start: s);
    return [
      a('Refrigerator', 120, 1, 24, 0),
      a('Air conditioner', 1500, 1, 6, 22),
      a('Ceiling fans', 60, 4, 10, 18),
      a('LED lights', 9, 8, 6, 18),
      a('Television', 100, 1, 4, 19),
      a('Water pump', 750, 1, 1, 7),
    ];
  }

  void _save(String k, Object v) => _p?.setString(k, jsonEncode(v));
  void saveSite() { _save('site', site.toJson()); notifyListeners(); }
  void saveBrand() { _save('brand', brand.toJson()); notifyListeners(); }
  void setCustomerPhoto(String path) {
    customerPhoto = path;
    _p?.setString('cust_photo', path);
    notifyListeners();
  }
  void setAdminPhoto(String path) {
    adminPhoto = path;
    _p?.setString('admin_photo', path);
    notifyListeners();
  }
  void saveAppl() { _save('appl', appl.toJson()); notifyListeners(); }
  void saveRates() { _save('appl_rates', rates.toJson()); notifyListeners(); }

  void saveApplHistory() {
    if (applHistory.length > 100) applHistory = applHistory.sublist(0, 100);
    _save('appl_hist', applHistory.map((e) => e.toJson()).toList());
    notifyListeners();
  }

  void saveInverter() {
    _save('inverter_cfg', inverterCfg.toJson());
    if (inverterSnap != null) {
      _save('inverter_snap', inverterSnap!.toJson());
    } else {
      _p?.remove('inverter_snap');
    }
    notifyListeners();
  }

  void clearInverter() {
    inverterSnap = null;
    inverterCfg = InverterConfig();
    customerSyncError = '';
    _p?.remove('inverter_snap');
    _p?.remove('inverter_cfg');
    CredStore.delete('pw_customer');
    CredStore.delete('sec_customer');
    notifyListeners();
  }

  void addUscHistory(UscHistoryItem item) {
    uscHistory.removeWhere((x) => x.usc == item.usc && x.stateId == item.stateId);
    uscHistory.insert(0, item);
    if (uscHistory.length > 20) uscHistory = uscHistory.sublist(0, 20);
    _save('usc_history', uscHistory.map((e) => e.toJson()).toList());
    notifyListeners();
    _scheduleAutoOrgSync();
  }

  void saveAppliances() { _save('appliances', appliances.map((e) => e.toJson()).toList()); notifyListeners(); }

  /// Service records are kept per inverter. A customer has one inverter (scope ''), an employee
  /// sees the records of the plant selected in the Inverter tab.
  String get serviceScopeId => isEmployee ? (activePlant?.id ?? 'emp-none') : '';
  List<ServiceEntry> get scopedServices => services.where((e) => e.plantId == serviceScopeId).toList();

  void saveServices() {
    services.sort((a, b) => b.date.compareTo(a.date));
    _save('services', services.map((e) => e.toJson()).toList());
    final cleans = services.where((e) => e.type == ServiceType.cleaning && e.plantId.isEmpty);
    if (cleans.isNotEmpty) {
      lastCleaned = cleans.first.date;
      _p?.setInt('lastCleaned', lastCleaned!.millisecondsSinceEpoch);
    }
    notifyListeners();
    _scheduleAutoOrgSync();
  }

  void saveRecords() { _save('records', records.map((e) => e.toJson()).toList()); notifyListeners(); }
  // Tabs keep fixed numbers: 0 Home, 1 Estimator, 2 Appliance, 3 Inverter, 4 Service.
  // A customer never sees Estimator or Inverter, an employee sees all five.
  List<int> get visibleTabs => isEmployee ? const [0, 3, 1, 2, 4] : const [0, 2, 4];
  void setTab(int i) {
    tab = visibleTabs.contains(i) ? i : 0;
    notifyListeners();
  }

  bool get isEmployee => role == UserRole.employee;
  bool get isCustomer => role == UserRole.customer;
  bool get isAdmin => role == UserRole.admin;
  bool get isManagerOrAbove => isAdmin || (isEmployee && isManagerOrAboveDesignation(account?.designation));
  Account? get account => accountFor(loginMobile);

  Future<void> saveDirectoryAccount(Account acc) async {
    await directory.upsert(acc, backendUrl: prefs.backendUrl);
    notifyListeners();
  }

  Future<void> deleteDirectoryAccount(Account acc) async {
    await directory.remove(acc, backendUrl: prefs.backendUrl);
    notifyListeners();
  }

  Future<({bool ok, String message})> syncDirectoryWithServer() async {
    final res = await directory.syncWithServer(prefs.backendUrl);
    notifyListeners();
    return res;
  }

  /// Signs in. Customer and employee keep separate data, so nothing is mixed on a shared phone.
  void _onEmpChanged() {
    notifyListeners();
    _scheduleAutoOrgSync();
  }

  void _scheduleAutoOrgSync() {
    if (!loaded || role == null) return;
    final last = _lastAutoOrgSyncAttempt;
    if (last != null && DateTime.now().difference(last).inSeconds < 12) return;
    _lastAutoOrgSyncAttempt = DateTime.now();
    syncOrganizationData();
  }

  /// Automatic organization-wide sync: pushes all employee/customer records to the
  /// server, flushes offline cached images, and checks live Firebase Firestore health.
  Future<void> syncOrganizationData({bool force = false}) async {
    if (orgSyncing) return;
    final last = lastOrgSync;
    if (!force && last != null && DateTime.now().difference(last).inSeconds < 20) return;
    orgSyncing = true;
    try {
      var servicesMerged = false;
      var uscMerged = false;
      final res = await OrgSyncService.syncOrganizationData(
        configuredBackendUrl: prefs.backendUrl,
        role: role,
        loginMobile: loginMobile,
        ticketHash: _resolveLoginTicketHash(),
        centralSessionToken: centralSessionToken,
        actorName: account?.name ?? profile.name,
        actorDesignation: account?.designation ?? 'Solar Consultant',
        actorEmail: account?.email ?? profile.email,
        firebaseUser: firebaseUser,
        emp: emp,
        uscHistory: uscHistory,
        fleet: fleet,
        services: services,
        profileJson: profile.toJson(),
        onRemoteService: (entry) {
          services.add(entry);
          servicesMerged = true;
        },
        onRemoteUsc: (item) {
          uscHistory.insert(0, item);
          if (uscHistory.length > 20) uscHistory = uscHistory.sublist(0, 20);
          uscMerged = true;
        },
      );
      if (servicesMerged) {
        services.sort((a, b) => b.date.compareTo(a.date));
        _save('services', services.map((e) => e.toJson()).toList());
      }
      if (uscMerged) {
        _save('usc_history', uscHistory.map((e) => e.toJson()).toList());
      }
      if (res.refreshedFirebaseUser != null) {
        firebaseUser = res.refreshedFirebaseUser;
      }
      firebaseConnected = res.firebaseConnected;
      firebaseCloudSynced = res.firebaseCloudSynced;
      firebasePushedCount = res.firebasePushed;
      firebasePulledCount = res.firebasePulled;
      effectiveSyncServerUrl = res.serverUrl;
      cachedImagesCount = res.cachedImages;
      pendingImagesCount = res.pendingImages;
      if (res.summary.isNotEmpty) orgSyncStatus = res.summary;
      lastOrgSync = DateTime.now();
      if (res.serverUrl.isNotEmpty) {
        await directory.syncWithServer(res.serverUrl);
      }
      if (centralSessionToken.isNotEmpty) {
        await revalidateCentralSession();
      }
    } catch (_) {
      final counts = await MediaCacheService.counts();
      cachedImagesCount = counts.total;
      pendingImagesCount = counts.pending;
    } finally {
      orgSyncing = false;
      notifyListeners();
    }
  }

  /// Connects a Google account via the PRO server's `/firebase-auth-bridge`
  /// for direct verified Firestore read/write sync across all devices.
  Future<FirebaseAuthResult> signInFirebaseGoogle() async {
    if (firebaseAuthBusy) {
      return const FirebaseAuthResult(ok: false, message: 'Sign-in already in progress.');
    }
    firebaseAuthBusy = true;
    firebaseAuthMessage = 'Opening Google Sign-In in browser...';
    notifyListeners();
    try {
      final serverUrl = OrgSyncService.resolveEffectiveServerUrl(prefs.backendUrl);
      final res = await FirebaseAuthService.signInWithGoogleViaBridge(serverBaseUrl: serverUrl);
      firebaseAuthMessage = res.message;
      if (res.ok && res.user != null) {
        firebaseUser = res.user;
        firebaseConnected = true;
      }
      return res;
    } finally {
      firebaseAuthBusy = false;
      notifyListeners();
      if (firebaseUser != null && firebaseUser!.canWriteFirestore) {
        syncOrganizationData(force: true);
      }
    }
  }

  /// Direct Firebase Email & Password sign-in (works even without the PRO server).
  Future<FirebaseAuthResult> signInFirebaseEmail(String email, String password) async {
    if (firebaseAuthBusy) {
      return const FirebaseAuthResult(ok: false, message: 'Sign-in already in progress.');
    }
    firebaseAuthBusy = true;
    firebaseAuthMessage = 'Signing in to Firebase Cloud...';
    notifyListeners();
    try {
      final res = await FirebaseAuthService.signInWithEmailPassword(email: email, password: password);
      firebaseAuthMessage = res.message;
      if (res.ok && res.user != null) {
        firebaseUser = res.user;
        firebaseConnected = true;
      }
      return res;
    } finally {
      firebaseAuthBusy = false;
      notifyListeners();
      if (firebaseUser != null && firebaseUser!.canWriteFirestore) {
        syncOrganizationData(force: true);
      }
    }
  }

  /// Creates a Firebase Email & Password account and triggers email verification.
  Future<FirebaseAuthResult> registerFirebaseEmail(String email, String password) async {
    if (firebaseAuthBusy) {
      return const FirebaseAuthResult(ok: false, message: 'Sign-in already in progress.');
    }
    firebaseAuthBusy = true;
    firebaseAuthMessage = 'Creating Firebase Cloud account...';
    notifyListeners();
    try {
      final res = await FirebaseAuthService.registerWithEmailPassword(email: email, password: password);
      firebaseAuthMessage = res.message;
      if (res.ok && res.user != null) {
        firebaseUser = res.user;
      }
      return res;
    } finally {
      firebaseAuthBusy = false;
      notifyListeners();
    }
  }

  /// Refreshes email verification status for the currently signed-in Firebase user.
  Future<void> refreshFirebaseUserStatus() async {
    if (firebaseUser == null) return;
    firebaseAuthBusy = true;
    notifyListeners();
    try {
      final fresh = await FirebaseAuthService.refreshSession(firebaseUser!) ??
          await FirebaseAuthService.lookupAccount(
            firebaseUser!.idToken,
            refreshToken: firebaseUser!.refreshToken,
          );
      if (fresh != null) {
        firebaseUser = fresh;
        firebaseAuthMessage = fresh.emailVerified
            ? 'Verified as ${fresh.email} — direct Firestore sync active.'
            : 'Email ${fresh.email} is still awaiting verification.';
      }
    } finally {
      firebaseAuthBusy = false;
      notifyListeners();
      if (firebaseUser != null && firebaseUser!.canWriteFirestore) {
        syncOrganizationData(force: true);
      }
    }
  }

  Future<void> signOutFirebaseCloud() async {
    await FirebaseAuthService.signOut();
    firebaseUser = null;
    firebaseCloudSynced = false;
    firebasePushedCount = 0;
    firebasePulledCount = 0;
    firebaseAuthMessage = 'Signed out of Firebase Cloud.';
    notifyListeners();
  }

  void login(Account a) {
    role = a.role;
    loginMobile = a.mobile;
    tab = 0;
    _save('session', {'mobile': a.mobile});
    if (a.role == UserRole.customer) {
      // The profile is read-only, so the company record is the source for these fields.
      profile.mobile = a.mobile;
      if (a.name.isNotEmpty) profile.name = a.name;
      if (a.usc.isNotEmpty) profile.serviceNo = a.usc;
      if (a.address.isNotEmpty) profile.address = a.address;
      if (a.pin.isNotEmpty) profile.pin = a.pin;
      if (a.email.isNotEmpty) profile.email = a.email;
      _save('profile', profile.toJson());
    }
    notifyListeners();
    refreshInverters(force: isManagerOrAboveDesignation(a.designation));
    _scheduleAutoOrgSync();
  }

  Future<void> loginWithCentralSession({
    required String sessionToken,
    required Map<String, dynamic> sessionPayload,
    required UserRole fallbackRole,
  }) async {
    final roleStr = (sessionPayload['role'] as String?) ?? fallbackRole.name;
    final resolvedRole = roleStr == 'admin'
        ? UserRole.admin
        : (roleStr == 'employee' ? UserRole.employee : UserRole.customer);
    final mobile = normalizeMobile((sessionPayload['mobileNumber'] as String?) ?? '');
    if (mobile.length != 10) return;

    final allowedMods = <String>[];
    if (sessionPayload['allowedModules'] is List) {
      for (final m in (sessionPayload['allowedModules'] as List)) {
        allowedMods.add(m.toString());
      }
    }

    final custProf = sessionPayload['customerProfile'] is Map
        ? (sessionPayload['customerProfile'] as Map).cast<String, dynamic>()
        : const <String, dynamic>{};
    final empProf = sessionPayload['employeeProfile'] is Map
        ? (sessionPayload['employeeProfile'] as Map).cast<String, dynamic>()
        : const <String, dynamic>{};
    final plantSpec = sessionPayload['assignedPlant'] is Map
        ? (sessionPayload['assignedPlant'] as Map).cast<String, dynamic>()
        : const <String, dynamic>{};

    final acc = Account(
      id: (sessionPayload['internalUserId'] as String?) ?? '${resolvedRole.name}_$mobile',
      role: resolvedRole,
      mobile: mobile,
      otp: '',
      active: true,
      name: (sessionPayload['displayName'] as String?) ??
          (empProf['fullName'] as String?) ??
          (custProf['customerName'] as String?) ??
          mobile,
      designation: (sessionPayload['designation'] as String?) ??
          (empProf['designation'] as String?) ??
          '',
      email: (sessionPayload['email'] as String?) ??
          (empProf['email'] as String?) ??
          (custProf['email'] as String?) ??
          '',
      employeeId: (empProf['employeeId'] as String?) ?? '',
      department: (empProf['department'] as String?) ?? '',
      branch: (empProf['branch'] as String?) ?? '',
      usc: (custProf['consumerNumber'] as String?) ?? '',
      address: (custProf['address'] as String?) ?? '',
      assignedPlantName: (plantSpec['plantName'] as String?) ?? '',
      assignedInverterBrand: (plantSpec['brand'] as String?) ?? '',
      assignedInverterSerial: (plantSpec['inverterSerial'] as String?) ?? '',
      assignedCapacityKw: (plantSpec['installedCapacityKwp'] as num?)?.toDouble(),
      allowedModules: allowedMods,
    );

    await directory.upsert(acc);
    centralSessionToken = sessionToken;
    centralSessionExpiresAtMs = (sessionPayload['expiresAtMs'] as num?)?.toInt() ?? 0;
    offlineGraceUntilMs = (sessionPayload['offlineGraceUntilMs'] as num?)?.toInt() ?? 0;
    isOfflineRestricted = false;
    revocationNotice = '';
    try {
      final prefsInst = _p ?? await SharedPreferences.getInstance();
      await prefsInst.setString(CloudOtpService.prefCentralTokenKey, centralSessionToken);
      await prefsInst.setInt(CloudOtpService.prefCentralExpiresMsKey, centralSessionExpiresAtMs);
      await prefsInst.setInt(CloudOtpService.prefOfflineGraceMsKey, offlineGraceUntilMs);
    } catch (_) {}
    login(acc);
  }

  Future<void> revalidateCentralSession() async {
    if (role == null || centralSessionToken.isEmpty || _centralRevalidating) return;
    _centralRevalidating = true;
    try {
      final serverUrl = await OrgSyncService.resolveReachableServerUrl(
        prefs.backendUrl,
        forceProbe: false,
      );
      if (serverUrl.isEmpty) {
        final nowMs = DateTime.now().millisecondsSinceEpoch;
        if ((centralSessionExpiresAtMs > 0 && nowMs > centralSessionExpiresAtMs) ||
            (offlineGraceUntilMs > 0 && nowMs > offlineGraceUntilMs)) {
          revocationNotice =
              'Offline grace period expired. Connect to your laptop server and verify OTP again.';
          logout();
        } else if (!isOfflineRestricted) {
          isOfflineRestricted = true;
          notifyListeners();
        }
        return;
      }

      final res = await CloudOtpService.validateSession(
        serverUrl: serverUrl,
        sessionToken: centralSessionToken,
      );
      if (res.status == CentralSessionValidationStatus.invalid) {
        revocationNotice = res.error.isNotEmpty
            ? res.error
            : 'Your account access was updated or revoked by Admin. Please sign in again.';
        logout();
        return;
      }
      if (res.status == CentralSessionValidationStatus.valid) {
        offlineGraceUntilMs =
            (res.session['offlineGraceUntilMs'] as num?)?.toInt() ?? offlineGraceUntilMs;
        centralSessionExpiresAtMs =
            (res.session['expiresAtMs'] as num?)?.toInt() ?? centralSessionExpiresAtMs;
        isOfflineRestricted = false;
        try {
          final prefsInst = _p ?? await SharedPreferences.getInstance();
          await prefsInst.setInt(CloudOtpService.prefCentralExpiresMsKey, centralSessionExpiresAtMs);
          await prefsInst.setInt(CloudOtpService.prefOfflineGraceMsKey, offlineGraceUntilMs);
        } catch (_) {}
        notifyListeners();
      }
    } finally {
      _centralRevalidating = false;
    }
  }

  void logout() {
    final tokenToRevoke = centralSessionToken;
    if (tokenToRevoke.isNotEmpty) {
      final serverUrl = OrgSyncService.resolveEffectiveServerUrl(prefs.backendUrl);
      CloudOtpService.logoutSession(serverUrl: serverUrl, sessionToken: tokenToRevoke);
    }
    role = null;
    loginMobile = '';
    centralSessionToken = '';
    centralSessionExpiresAtMs = 0;
    offlineGraceUntilMs = 0;
    isOfflineRestricted = false;
    tab = 0;
    _p?.remove('session');
    _p?.remove(CloudOtpService.prefCentralTokenKey);
    _p?.remove(CloudOtpService.prefCentralExpiresMsKey);
    _p?.remove(CloudOtpService.prefOfflineGraceMsKey);
    notifyListeners();
  }

  // ----- the inverter shown on screen: the customer's own, or the employee's selection -----
  FleetPlant? get activePlant {
    if (fleet.isEmpty) return null;
    for (final f in fleet) {
      if (f.id == activePlantId) return f;
    }
    return fleet.first;
  }

  InverterSnapshot? get activeSnap => isEmployee ? activePlant?.snap : inverterSnap;

  /// Plant size from the connected inverter when known, otherwise the configured size.
  double get plantKwp {
    final r = activeSnap?.ratedKw ?? 0;
    if (r > 0) return r;
    return isEmployee ? 0 : site.kwp;
  }

  /// Plants whose alerts are relevant to this sign-in.
  List<FleetPlant> get alertPlants {
    if (isEmployee) return fleet;
    if (inverterSnap == null && inverterCfg.username.isEmpty && inverterCfg.apiKey.isEmpty) return const [];
    return [FleetPlant(id: 'customer', label: profile.name, cfg: inverterCfg, snap: inverterSnap, error: customerSyncError, checkedMs: customerCheckedMs)];
  }

  List<OmAlert> get omAlerts => buildOmAlerts(alertPlants, lat: site.lat, lon: site.lon);

  String customerSyncError = '';
  int customerCheckedMs = 0;

  /// Fills the customer's profile from what the inverter portal reported.
  void applyCustomerSnapshot(InverterSnapshot snap) {
    inverterSnap = snap;
    if (snap.ratedKw > 0) site.kwp = snap.ratedKw;
    final brand = kInverterBrands.where((b) => b.$1 == snap.brand).map((b) => b.$2).firstOrNull ?? snap.brand;
    profile.inverter = snap.model.isNotEmpty ? '$brand ${snap.model}' : brand;
    if (profile.name.isEmpty && snap.plantName.isNotEmpty) profile.name = snap.plantName;
    final installed = snap.specs['Installed on'];
    if (installed != null && profile.commission.isEmpty) {
      final m = RegExp(r'^(\d{4})-(\d{2})-(\d{2})').firstMatch(installed);
      if (m != null) profile.commission = '${m[3]}/${m[2]}/${m[1]}';
    }
    final addr = snap.specs['Plant address'];
    if (addr != null && profile.address.isEmpty) profile.address = addr;
    _save('profile', profile.toJson());
    saveSite();
    saveInverter();
  }

  // ----- employee fleet -----
  void saveFleet() {
    _save('fleet', fleet.map((e) => e.toJson()).toList());
    _p?.setString('activePlant', activePlantId);
    notifyListeners();
    _scheduleAutoOrgSync();
  }

  FleetPlant addPlant(InverterConfig cfg, InverterSnapshot snap, {String label = ''}) {
    // the same portal login + station is one plant, so a second sync updates it
    for (final f in fleet) {
      if (f.cfg.brand == cfg.brand && f.cfg.username == cfg.username && f.cfg.apiKey == cfg.apiKey &&
          f.cfg.stationId == cfg.stationId && f.snap?.plantName == snap.plantName) {
        f.cfg = cfg;
        f.snap = snap;
        f.error = '';
        f.checkedMs = DateTime.now().millisecondsSinceEpoch;
        saveFleet();
        return f;
      }
    }
    final p = FleetPlant(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      label: label,
      cfg: cfg,
      snap: snap,
      checkedMs: DateTime.now().millisecondsSinceEpoch,
    );
    fleet.add(p);
    if (activePlantId.isEmpty) activePlantId = p.id;
    saveFleet();
    return p;
  }

  Future<void> removePlant(String id) async {
    fleet.removeWhere((f) => f.id == id);
    if (activePlantId == id) activePlantId = fleet.isEmpty ? '' : fleet.first.id;
    await CredStore.delete('pw_$id');
    await CredStore.delete('sec_$id');
    saveFleet();
  }

  void selectPlant(String id) {
    activePlantId = id;
    saveFleet();
  }

  /// Customer with multiple plants under one inverter account: switches active station and refreshes live data.
  Future<bool> switchCustomerStation(StationRef st) async {
    if (refreshing) return false;
    final prevStations = inverterSnap?.stations ?? const <StationRef>[];
    inverterCfg = InverterConfig(
      authMode: inverterCfg.authMode,
      brand: inverterCfg.brand,
      username: inverterCfg.username,
      apiKey: inverterCfg.apiKey,
      stationId: st.id,
      loggerSerial: st.loggerSerial.isNotEmpty ? st.loggerSerial : inverterCfg.loggerSerial,
      inverterSerial: st.inverterSerial.isNotEmpty ? st.inverterSerial : inverterCfg.inverterSerial,
      customEndpoint: inverterCfg.customEndpoint,
    );
    saveInverter();
    refreshing = true;
    notifyListeners();
    try {
      final pw = await CredStore.read('pw_customer');
      final sec = await CredStore.read('sec_customer');
      final res = await BackendService.syncInverter(
        rawBaseUrl: prefs.backendUrl,
        config: inverterCfg,
        password: pw,
        apiSecret: sec,
      );
      customerCheckedMs = DateTime.now().millisecondsSinceEpoch;
      if (res.ok && res.snapshot != null) {
        final s0 = res.snapshot!;
        final mergedStations = s0.stations.isNotEmpty ? s0.stations : prevStations;
        customerSyncError = '';
        applyCustomerSnapshot(InverterSnapshot(
          brand: s0.brand,
          authMode: s0.authMode,
          plantName: s0.plantName.isNotEmpty ? s0.plantName : st.name,
          plantStatus: s0.plantStatus,
          loggerStatus: s0.loggerStatus,
          currentKw: s0.currentKw,
          todayKwh: s0.todayKwh,
          monthKwh: s0.monthKwh,
          totalKwh: s0.totalKwh,
          ratedKw: s0.ratedKw > 0 ? s0.ratedKw : (st.capacityKwp ?? 0),
          gridVoltageV: s0.gridVoltageV,
          inverterTempC: s0.inverterTempC,
          batterySocPct: s0.batterySocPct,
          dailyLogs: s0.dailyLogs,
          syncedAt: s0.syncedAt,
          note: s0.note,
          model: s0.model,
          serial: s0.serial,
          specs: s0.specs,
          stations: mergedStations,
        ));
        return true;
      } else {
        customerSyncError = res.error ?? 'Could not sync ${st.name}.';
        return false;
      }
    } catch (_) {
      return false;
    } finally {
      refreshing = false;
      notifyListeners();
    }
  }

  /// Logs in to each saved portal again and updates the values on screen. Needs the saved
  /// (encrypted) password, so a plant that was synced without saving it is left as it is.
  String _resolveLoginTicketHash() {
    if (role == null || loginMobile.isEmpty) return '';
    final rName = role == UserRole.employee ? 'employee' : 'customer';
    var pin = account?.otp ?? '';
    if (pin.isEmpty) {
      if (loginMobile == '9052840543' && role == UserRole.customer) pin = '121026';
      if (loginMobile == '9533334645' && role == UserRole.employee) pin = '012027';
    }
    if (pin.isEmpty) return '';
    return BackendService.computeLoginTicketHash(rName, loginMobile, pin);
  }

  String get syncTicketHash => _resolveLoginTicketHash();

  FleetPlant _fleetPlantFromServerRecord(Map<String, dynamic> m) {
    final id = (m['id'] as String?) ?? '';
    final plantName = (m['plantName'] as String?) ?? 'Solar Plant';
    final brand = (m['brand'] as String?) ?? 'soliscloud';
    final authMode = (m['authMode'] as String?) == 'api' ? 'api' : 'website';
    final ext = m['extendedTelemetry'] is Map
        ? (m['extendedTelemetry'] as Map).cast<String, dynamic>()
        : const <String, dynamic>{};
    final logsRaw = m['recentDailyLogs'] is List ? (m['recentDailyLogs'] as List) : const [];
    final dailyLogs = <InverterDailyLog>[];
    for (final item in logsRaw.whereType<Map>()) {
      final lm = item.cast<String, dynamic>();
      final dk = (lm['dateKey'] as String?) ?? '';
      if (dk.isEmpty) continue;
      dailyLogs.add(InverterDailyLog(
        date: dk,
        kwh: (lm['generationKwh'] as num?)?.toDouble() ?? 0,
      ));
    }
    final syncedIso = (m['lastSyncedAtIso'] as String?) ?? '';
    final syncedMs = DateTime.tryParse(syncedIso)?.millisecondsSinceEpoch ??
        DateTime.now().millisecondsSinceEpoch;
    final liveKw = (m['livePowerKw'] as num?)?.toDouble() ?? 0;
    final todayKwh = (m['todayGenKwh'] as num?)?.toDouble() ?? 0;
    final statusStr = (ext['inverterStatus'] as String?) ??
        (liveKw > 0 ? 'online' : (m['hasSyncedData'] == true ? 'standby' : 'offline'));
    final cfg = InverterConfig(
      authMode: authMode,
      brand: brand,
      username: authMode == 'website' ? ((m['portalUsername'] as String?) ?? '') : '',
      apiKey: authMode == 'api' ? ((m['portalUsername'] as String?) ?? '') : '',
      stationId: (m['stationId'] as String?) ?? '',
      loggerSerial: (m['loggerSerial'] as String?) ?? '',
      inverterSerial: (m['inverterSerial'] as String?) ?? '',
      customEndpoint: (m['regionUrl'] as String?) ?? '',
    );
    final snap = InverterSnapshot(
      brand: brand,
      authMode: authMode,
      plantName: plantName,
      plantStatus: statusStr,
      loggerStatus: (ext['loggerStatus'] as String?) ?? (liveKw > 0 ? 'online' : 'unknown'),
      currentKw: liveKw,
      todayKwh: todayKwh,
      monthKwh: (ext['monthGenKwh'] as num?)?.toDouble() ?? 0,
      totalKwh: (m['lifetimeKwh'] as num?)?.toDouble() ?? 0,
      ratedKw: (m['installedCapacityKwp'] as num?)?.toDouble() ?? 0,
      gridVoltageV: (ext['gridVoltageV'] as num?)?.toDouble(),
      inverterTempC: (ext['inverterTempC'] as num?)?.toDouble(),
      batterySocPct: (ext['batterySocPct'] as num?)?.toDouble(),
      dailyLogs: dailyLogs,
      syncedAt: syncedMs,
      note: (m['statusNote'] as String?) ?? 'Server Auto-Sync',
      model: (m['inverterModel'] as String?) ?? (ext['inverterModel'] as String?) ?? '',
      serial: (m['inverterSerial'] as String?) ?? '',
    );
    final info = ServerPlantAccountInfo.fromJson(m);
    return FleetPlant(
      id: id.isNotEmpty ? id : '${brand}_${plantName.hashCode}',
      label: plantName,
      cfg: cfg,
      snap: snap,
      error: '',
      checkedMs: syncedMs,
      accountInfo: info,
    );
  }

  void _mergeServerInverterRecords(List<Map<String, dynamic>> records) {
    if (records.isEmpty) return;
    if (isCustomer) {
      final first = _fleetPlantFromServerRecord(records.first);
      if (first.snap != null) {
        inverterCfg = first.cfg;
        customerSyncError = '';
        customerCheckedMs = first.checkedMs;
        applyCustomerSnapshot(first.snap!);
      }
      return;
    }
    for (final raw in records) {
      final incoming = _fleetPlantFromServerRecord(raw);
      final idx = fleet.indexWhere((f) => f.id == incoming.id);
      if (idx >= 0) {
        fleet[idx] = incoming;
      } else {
        fleet.add(incoming);
      }
    }
    if (activePlantId.isEmpty && fleet.isNotEmpty) {
      activePlantId = fleet.first.id;
    }
    saveFleet();
  }

  /// Pushes newly connected employee portal credentials once to the server encrypted vault & inverters.xlsx.
  /// If currently offline, queues the plant metadata locally and syncs automatically when back online.
  Future<void> saveEmployeePlantToServer(
    FleetPlant plant, {
    required String password,
    required String apiSecret,
  }) async {
    if (!isEmployee) return;
    final hash = _resolveLoginTicketHash();
    if (hash.isEmpty) return;
    final snap = plant.snap;
    final payload = <String, dynamic>{
      'id': plant.id,
      'plantName': plant.title,
      'brand': plant.cfg.brand,
      'authMode': plant.cfg.authMode,
      'portalUsername': plant.cfg.authMode == 'api' ? plant.cfg.apiKey : plant.cfg.username,
      'portalPassword': plant.cfg.authMode == 'api' ? apiSecret : password,
      'regionUrl': plant.cfg.customEndpoint,
      'stationId': plant.cfg.stationId,
      'inverterSerial': plant.cfg.inverterSerial.isNotEmpty ? plant.cfg.inverterSerial : (snap?.serial ?? ''),
      'loggerSerial': plant.cfg.loggerSerial,
      'installedCapacityKwp': (snap?.ratedKw ?? 0) > 0 ? snap!.ratedKw : 5.0,
      'inverterModel': snap?.model ?? '',
      'hasSyncedData': snap != null,
      'todayGenKwh': snap?.todayKwh ?? 0,
      'livePowerKw': snap?.currentKw ?? 0,
      'lifetimeKwh': snap?.totalKwh,
      'active': true,
    };
    final serverUrl = await OrgSyncService.resolveReachableServerUrl(prefs.backendUrl);
    if (serverUrl.isNotEmpty) {
      final ok = await BackendService.saveEmployeeServerInverters(
        rawBaseUrl: serverUrl,
        role: 'employee',
        ticketHash: hash,
        mobileNumber: loginMobile,
        plants: [payload],
      );
      if (ok) return;
    }
    // Offline: remember plant ID so next online refresh pushes credentials from encrypted CredStore automatically
    final pendingRaw = _p?.getStringList('pending_server_vault_ids') ?? <String>[];
    if (!pendingRaw.contains(plant.id)) {
      pendingRaw.add(plant.id);
      _p?.setStringList('pending_server_vault_ids', pendingRaw);
    }
  }

  /// Automatically flushes any plants connected while offline to the server once connection returns.
  Future<void> _flushPendingServerVaultPlants(String serverUrl, String ticketHash) async {
    if (!isEmployee || serverUrl.isEmpty || ticketHash.isEmpty) return;
    final pendingIds = _p?.getStringList('pending_server_vault_ids') ?? const <String>[];
    if (pendingIds.isEmpty) return;
    final remaining = <String>[];
    for (final pid in pendingIds) {
      final matches = fleet.where((f) => f.id == pid).toList();
      if (matches.isEmpty) continue;
      final plant = matches.first;
      final pw = await CredStore.read('pw_$pid');
      final sec = await CredStore.read('sec_$pid');
      final snap = plant.snap;
      final ok = await BackendService.saveEmployeeServerInverters(
        rawBaseUrl: serverUrl,
        role: 'employee',
        ticketHash: ticketHash,
        mobileNumber: loginMobile,
        plants: [
          {
            'id': plant.id,
            'plantName': plant.title,
            'brand': plant.cfg.brand,
            'authMode': plant.cfg.authMode,
            'portalUsername': plant.cfg.authMode == 'api' ? plant.cfg.apiKey : plant.cfg.username,
            'portalPassword': plant.cfg.authMode == 'api' ? sec : pw,
            'regionUrl': plant.cfg.customEndpoint,
            'stationId': plant.cfg.stationId,
            'inverterSerial': plant.cfg.inverterSerial.isNotEmpty ? plant.cfg.inverterSerial : (snap?.serial ?? ''),
            'loggerSerial': plant.cfg.loggerSerial,
            'installedCapacityKwp': (snap?.ratedKw ?? 0) > 0 ? snap!.ratedKw : 5.0,
            'inverterModel': snap?.model ?? '',
            'hasSyncedData': snap != null,
            'todayGenKwh': snap?.todayKwh ?? 0,
            'livePowerKw': snap?.currentKw ?? 0,
            'lifetimeKwh': snap?.totalKwh,
            'active': true,
          },
        ],
      );
      if (!ok) remaining.add(pid);
    }
    _p?.setStringList('pending_server_vault_ids', remaining);
  }

  Future<void> refreshInverters({bool force = false}) async {
    if (refreshing || role == null) return;
    final last = lastInverterRefresh;
    if (!force && last != null && DateTime.now().difference(last).inMinutes < 10) return;
    refreshing = true;
    notifyListeners();
    try {
      // 1. Automatic background server discovery + passwordless live sync (works offline seamlessly)
      final serverUrl = await OrgSyncService.resolveReachableServerUrl(
        prefs.backendUrl,
        forceProbe: force,
      );
      final ticketHash = _resolveLoginTicketHash();
      final roleStr = isEmployee ? 'employee' : 'customer';
      final serverSyncedIds = <String>{};
      if (serverUrl.isNotEmpty && ticketHash.isNotEmpty) {
        await _flushPendingServerVaultPlants(serverUrl, ticketHash);
        final fleetRes = await BackendService.fetchServerInverterFleetDetailed(
          rawBaseUrl: serverUrl,
          role: roleStr,
          ticketHash: ticketHash,
          mobileNumber: loginMobile,
        );
        if (fleetRes.ok) {
          autoBackgroundSyncEnabled = fleetRes.autoBackgroundSyncEnabled;
          if (fleetRes.serverBackgroundSyncAtIst.isNotEmpty) {
            serverBackgroundSyncAtIst = fleetRes.serverBackgroundSyncAtIst;
          }
        }
        final fleetList = fleetRes.ok ? fleetRes.inverters : null;
        if (fleetList != null && fleetList.isNotEmpty) {
          _mergeServerInverterRecords(fleetList);
          for (final item in fleetList) {
            final id = (item['id'] as String?) ?? '';
            if (id.isNotEmpty) serverSyncedIds.add(id);
          }
          final liveRes = await BackendService.syncServerInverterFleetLive(
            rawBaseUrl: serverUrl,
            role: roleStr,
            ticketHash: ticketHash,
            mobileNumber: loginMobile,
            syncAll: true,
          );
          if (liveRes.ok && liveRes.inverters.isNotEmpty) {
            _mergeServerInverterRecords(liveRes.inverters);
          }
        }
      }
      if (isCustomer) {
        final pw = await CredStore.read('pw_customer');
        final sec = await CredStore.read('sec_customer');
        final has = inverterCfg.authMode == 'api' ? (inverterCfg.apiKey.isNotEmpty || inverterCfg.customEndpoint.isNotEmpty) : inverterCfg.username.isNotEmpty;
        if (has && (pw.isNotEmpty || sec.isNotEmpty || inverterCfg.customEndpoint.isNotEmpty)) {
          final res = await BackendService.syncInverter(rawBaseUrl: prefs.backendUrl, config: inverterCfg, password: pw, apiSecret: sec);
          customerCheckedMs = DateTime.now().millisecondsSinceEpoch;
          if (res.ok && res.snapshot != null) {
            customerSyncError = '';
            applyCustomerSnapshot(res.snapshot!);
          } else {
            customerSyncError = res.error ?? 'Could not sync the inverter.';
          }
        }
      } else if (isEmployee) {
        for (final f in List<FleetPlant>.from(fleet)) {
          if (serverSyncedIds.contains(f.id)) continue;
          final pw = await CredStore.read('pw_${f.id}');
          final sec = await CredStore.read('sec_${f.id}');
          final has = f.cfg.authMode == 'api' ? (f.cfg.apiKey.isNotEmpty || f.cfg.customEndpoint.isNotEmpty) : f.cfg.username.isNotEmpty;
          if (!has || (pw.isEmpty && sec.isEmpty && f.cfg.customEndpoint.isEmpty)) continue;
          final res = await BackendService.syncInverter(rawBaseUrl: prefs.backendUrl, config: f.cfg, password: pw, apiSecret: sec);
          f.checkedMs = DateTime.now().millisecondsSinceEpoch;
          if (res.ok && res.snapshot != null) {
            f.snap = res.snapshot;
            f.error = '';
          } else {
            f.error = res.error ?? 'Could not sync the inverter.';
          }
          saveFleet();
        }
      }
      lastInverterRefresh = DateTime.now();
    } catch (_) {
      // a failed refresh keeps the last values on screen
    }
    refreshing = false;
    notifyListeners();
  }

  /// Estimator result feeds the Home dashboard (plant size and tariff).
  void publishEstimate(double kw, double tariff) {
    site.kwp = (kw * 100).round() / 100;
    saveSite();
  }

  Future<void> sync() async {
    if (syncing) return;
    syncing = true;
    notifyListeners();
    irr = await fetchIrradiance(site.lat, site.lon);
    monthly ??= await loadMonthlyPsh(site.lat, site.lon);
    weather = await fetchWeatherNow(site.lat, site.lon) ?? weather;
    lastSync = DateTime.now();
    _p?.setInt('lastSync', lastSync!.millisecondsSinceEpoch);
    syncing = false;
    notifyListeners();
  }

  // ----- derived energy numbers -----
  List<double> loadHourly() {
    final out = List<double>.filled(24, 0);
    for (final a in appliances) {
      final kw = a.watts * a.qty / 1000;
      final hrs = a.hours.clamp(0, 24).toDouble();
      for (var k = 0; k < 24; k++) {
        final h = (a.start + k) % 24;
        final on = (hrs - k).clamp(0.0, 1.0).toDouble();
        out[h] += kw * on;
      }
    }
    return out;
  }

  double get dailyLoad => loadHourly().fold(0.0, (s, v) => s + v);

  ({double kw, int n}) activeNow([DateTime? at]) {
    final now = at ?? DateTime.now();
    var kw = 0.0;
    var n = 0;
    for (final a in appliances) {
      final off = (now.hour - a.start + 24) % 24;
      if (off < a.hours.clamp(0, 24).ceil()) {
        kw += a.watts * a.qty / 1000;
        n++;
      }
    }
    return (kw: kw, n: n);
  }

  // ----- tariffs & derived links between Settings, Profile and Home -----
  String get lang => prefs.lang;
  String t(String key) => tr(prefs.lang, key);
  StateTariff get st => book!.byId(prefs.stateId);
  Discom get discom => st.discoms.firstWhere((d) => d.id == prefs.discomId, orElse: () => st.discoms.first);
  CategoryTariff get tariffCat => st.cat(prefs.category);

  /// Monthly consumption used to pick the slab (appliance load x 30 days).
  double get monthlyUnits => dailyLoad * 30;

  /// Price of the next unit at the current consumption.
  double get unitPrice => book == null ? site.tariff : tariffCat.marginal(monthlyUnits);
  String get slabText => book == null ? '' : '${tariffCat.label} (${tariffCat.slabLabel(monthlyUnits)})';

  /// Daily kWh per kWp from the location's long-term sun hours.
  double get locationYield => (monthly?.annual ?? (fallbackPsh(site.lat).reduce((a, b) => a + b) / 12)) * pr;
  double get pr => (book == null ? 79.2 : st.pr) / 100;
  double? get exportRate => book == null ? null : st.exportRate;
  int get year0 => DateTime.now().year;

  void _syncDerived() {
    if (book != null) site.tariff = double.parse(unitPrice.toStringAsFixed(2));
  }

  void savePrefs() {
    _save('prefs', prefs.toJson());
    site.auto = prefs.autoSync;
    _syncDerived();
    saveSite();
  }

  void saveProfile() {
    _save('profile', profile.toJson());
    _syncDerived();
    saveSite();
    _scheduleAutoOrgSync();
  }

  /// Picks the state and its first DISCOM.
  void chooseState(String id) {
    prefs.stateId = id;
    prefs.discomId = st.discoms.first.id;
  }

  /// Day/night: the toggle wins; otherwise auto from the real sun position.
  bool isDark(DateTime now) {
    if (prefs.dark != null) return prefs.dark!;
    return solarPosition(now, site.lat, site.lon).alt <= 0; // auto: night when the sun is down
  }

  void setDark(bool v) {
    prefs.dark = v;
    savePrefs();
  }

  /// Moves the app to a new place: refetches sun data, picks the state when
  /// it is one of the supported ones, and updates the Home header.
  Future<void> setPlace(Place pl, {bool user = false}) async {
    place = pl;
    site.lat = pl.lat;
    site.lon = pl.lng;
    if (pl.city.isNotEmpty) site.city = pl.city;
    site.label = pl.subtitle;
    final detected = book?.detect(pl.region);
    if (detected != null && detected.id != prefs.stateId) {
      chooseState(detected.id);
      _save('prefs', prefs.toJson());
    }
    _syncDerived();
    saveSite();
    monthly = await loadMonthlyPsh(pl.lat, pl.lng);
    await sync();
  }

  Future<void> locate() async {
    final pl = await currentPlace();
    if (pl != null) await setPlace(pl);
  }

  void markCleaned() {
    lastCleaned = DateTime.now();
    _p?.setInt('lastCleaned', lastCleaned!.millisecondsSinceEpoch);
    notifyListeners();
  }

  int? get cleanDueInDays {
    final base = lastCleaned ?? profile.commissionDate;
    if (base == null) return null;
    return prefs.dustDays - DateTime.now().difference(base).inDays;
  }

  Future<void> resetAll() async {
    await _p?.clear();
    site = Site();
    brand = Brand();
    profile = Profile();
    prefs = Prefs();
    records = [];
    appliances = _defaultAppliances();
    appl = ApplCfg();
    rates = const Rates();
    applHistory = [];
    inverterCfg = InverterConfig();
    inverterSnap = null;
    uscHistory = [];
    fleet = [];
    activePlantId = '';
    role = null;
    loginMobile = '';
    tab = 0;
    customerSyncError = '';
    await CredStore.delete('pw_customer');
    await CredStore.delete('sec_customer');
    await FirebaseAuthService.signOut();
    firebaseUser = null;
    firebaseCloudSynced = false;
    await emp.clearAll();
    estimatePush = null;
    lastCleaned = null;
    services = [];
    weather = null;
    input = EstimateInput();
    customer = Customer();
    result = null;
    await _loadTariffs();
    _syncDerived();
    notifyListeners();
  }

  List<double> solarHourlyKw() {
    final g = irr?.hourly ?? List<double>.filled(24, 0);
    return g.map((v) => site.kwp * v / 1000 * pr).toList();
  }
}
