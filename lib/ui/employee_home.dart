import 'dart:async';
import 'dart:ui' show FontFeature;
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../core/calc.dart';
import '../core/emp_data.dart';
import '../core/fleet.dart';
import '../core/geo.dart';
import '../core/store.dart';
import 'emp_attendance.dart';
import 'emp_leads.dart';
import 'emp_quick_estimate.dart';
import 'emp_quotation.dart';
import 'location_sheet.dart';
import 'om_alerts.dart';
import 'photo.dart';
import 'profile_dialog.dart';
import 'settings_dialog.dart';
import 'theme.dart';

/// Home for signed-in employees: a work dashboard with the four everyday tools and the inverter fleet.
class EmployeeHomePage extends StatefulWidget {
  final AppState state;
  const EmployeeHomePage({super.key, required this.state});
  @override
  State<EmployeeHomePage> createState() => _EmployeeHomePageState();
}

class _EmployeeHomePageState extends State<EmployeeHomePage> {
  static const String _bannerThemePrefKey = 'emp_welcome_banner_theme';
  static const List<String> _bannerThemeLabels = [
    'Orange and blue',
    'Flag colours, plain',
    'Flag colours, glow',
  ];

  Timer? _tick;
  DateTime _now = DateTime.now();
  int _bannerTheme = 0;
  String? _liveAddress;
  double? _gpsAccuracyM;
  bool _locBusy = false;

  AppState get s => widget.state;

  @override
  void initState() {
    super.initState();
    _loadBannerTheme();
    _refreshLiveLocation();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() => _now = DateTime.now());
    });
  }

  String _clockWithSeconds(DateTime d) {
    final h = d.hour % 12 == 0 ? 12 : d.hour % 12;
    final hh = h.toString().padLeft(2, '0');
    final mm = d.minute.toString().padLeft(2, '0');
    final ss = d.second.toString().padLeft(2, '0');
    return '$hh:$mm:$ss ${d.hour < 12 ? 'AM' : 'PM'}';
  }

  String _formatPlaceAddress(Place? p) {
    if (p == null) return '';
    final parts = <String>[];
    for (final raw in [p.locality, p.city, p.region]) {
      final v = raw.trim();
      if (v.isNotEmpty && !parts.any((x) => x.toLowerCase() == v.toLowerCase())) {
        parts.add(v);
      }
    }
    var out = parts.join(', ');
    final pin = p.postcode.trim();
    if (pin.isNotEmpty && !out.contains(pin)) {
      out = out.isEmpty ? pin : '$out $pin';
    }
    return out;
  }

  String _resolvedLocationText() {
    final live = (_liveAddress ?? '').trim();
    if (live.isNotEmpty) return live;
    final fromPlace = _formatPlaceAddress(s.place);
    if (fromPlace.isNotEmpty) return fromPlace;
    final label = s.site.label.trim();
    if (label.isNotEmpty) return label;
    return s.site.city;
  }

  Future<void> _refreshLiveLocation() async {
    if (_locBusy) return;
    _locBusy = true;
    try {
      if (!await Geolocator.isLocationServiceEnabled()) return;
      final perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied || perm == LocationPermission.deniedForever) return;
      final pos = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(accuracy: LocationAccuracy.high),
      ).timeout(const Duration(seconds: 12));
      final place = await reverse(pos.latitude, pos.longitude);
      final addr = _formatPlaceAddress(place);
      if (mounted) {
        setState(() {
          _gpsAccuracyM = pos.accuracy;
          if (addr.isNotEmpty) _liveAddress = addr;
        });
      }
    } catch (_) {
      // Keep saved site location if GPS or geocoding is temporarily unavailable.
    } finally {
      _locBusy = false;
    }
  }

  Future<void> _loadBannerTheme() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getInt(_bannerThemePrefKey) ?? 0;
      if (mounted && saved >= 0 && saved <= 2 && saved != _bannerTheme) {
        setState(() => _bannerTheme = saved);
      }
    } catch (_) {}
  }

  Future<void> _setBannerTheme(int index) async {
    final safe = index.clamp(0, 2);
    if (_bannerTheme != safe) {
      setState(() => _bannerTheme = safe);
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_bannerThemePrefKey, safe);
    } catch (_) {}
  }

  LinearGradient _bannerGradient(int theme, bool dark) {
    switch (theme) {
      case 1:
        // Flag colours, plain (A)
        return LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          stops: const [0.0, 0.50, 1.0],
          colors: dark
              ? const [Color(0xFFB45309), Color(0xFF4D6000), Color(0xFF0A5C0A)]
              : const [Color(0xFFEA8400), Color(0xFF7B8800), Color(0xFF0E7A0D)],
        );
      case 2:
        // Flag colours, glow (F)
        return LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          stops: const [0.0, 0.22, 0.42, 0.66, 1.0],
          colors: dark
              ? const [
                  Color(0xFFC25E00),
                  Color(0xFFA17800),
                  Color(0xFF9E9214),
                  Color(0xFF536300),
                  Color(0xFF075707),
                ]
              : const [
                  Color(0xFFEF8200),
                  Color(0xFFD99E00),
                  Color(0xFFCCBE1E),
                  Color(0xFF7E8C00),
                  Color(0xFF0B780A),
                ],
        );
      default:
        // Orange and blue (current)
        return LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: dark
              ? const [Color(0xFF9A3412), Color(0xFF1D4ED8)]
              : const [Color(0xFFEA580C), Color(0xFF2563EB)],
        );
    }
  }

  Widget _bannerThemeToggle(bool dark) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 3),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: .16),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: List.generate(3, (i) {
          final active = _bannerTheme == i;
          return Padding(
            padding: EdgeInsets.only(left: i == 0 ? 0 : 4),
            child: Tooltip(
              message: _bannerThemeLabels[i],
              child: InkWell(
                customBorder: const CircleBorder(),
                onTap: () => _setBannerTheme(i),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  width: 24,
                  height: 24,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: _bannerGradient(i, dark),
                    border: Border.all(
                      color: active ? Colors.white : Colors.white.withValues(alpha: .28),
                      width: active ? 2.0 : 0.8,
                    ),
                  ),
                ),
              ),
            ),
          );
        }),
      ),
    );
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  String get _greeting {
    final h = _now.hour;
    return h < 12 ? 'Good morning' : (h < 17 ? 'Good afternoon' : 'Good evening');
  }

  void _go(Widget page) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));

  Widget _roundBtn(IconData icon, VoidCallback onTap, {Color? color}) => Material(
        color: Colors.white.withValues(alpha: .16),
        shape: const CircleBorder(),
        child: InkWell(customBorder: const CircleBorder(), onTap: onTap, child: SizedBox(width: 40, height: 40, child: Icon(icon, color: color ?? Colors.white, size: 21))),
      );

  @override
  Widget build(BuildContext context) {
    final emp = s.emp;
    final acc = s.account;
    final who = (acc?.name.isNotEmpty ?? false) ? acc!.name : (acc?.designation ?? 'Employee');
    final img = photoImage(emp.photo);
    final open = emp.open;
    final today = dayKey(_now);
    final openLeads = emp.leads.where((l) => l.stage != 'Won' && l.stage != 'Lost').length;
    final quotesThisMonth = emp.quotes.where((q) {
      final d = DateTime.fromMillisecondsSinceEpoch(q.createdMs);
      return d.year == _now.year && d.month == _now.month;
    }).length;
    final dark = C.dark;

    // fleet snapshot
    final plants = s.fleet;
    var online = 0;
    var live = 0.0, todayKwh = 0.0;
    for (final p in plants) {
      final sn = p.snap;
      if (sn == null) continue;
      if (sn.plantStatus.toLowerCase() == 'online') online++;
      live += sn.currentKw;
      todayKwh += sn.todayKwh;
    }
    final alerts = s.prefs.omAlerts ? s.omAlerts : const <OmAlert>[];

    return ListView(
      padding: EdgeInsets.fromLTRB(16, 8, 16, (MediaQuery.sizeOf(context).width >= 840 ? 32.0 : 128.0) + MediaQuery.paddingOf(context).bottom),
      children: [
        // ---------- header ----------
        Container(
          padding: const EdgeInsets.fromLTRB(16, 14, 12, 16),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(28),
            gradient: _bannerGradient(_bannerTheme, dark),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              GestureDetector(
                onTap: () => showProfileDialog(context, s),
                child: CircleAvatar(
                  radius: 28,
                  backgroundColor: Colors.white.withValues(alpha: .25),
                  backgroundImage: img,
                  child: img == null ? const Icon(Icons.person, color: Colors.white, size: 30) : null,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(_greeting, style: TextStyle(color: Colors.white.withValues(alpha: .85), fontSize: 13)),
                  Text(who, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 21, fontWeight: FontWeight.w800)),
                  if (acc != null && acc.name.isNotEmpty) Text(acc.designation, style: TextStyle(color: Colors.white.withValues(alpha: .85), fontSize: 12.5)),
                ]),
              ),
              _roundBtn(dark ? Icons.wb_sunny_outlined : Icons.nightlight_outlined, () => s.setDark(!dark)),
              const SizedBox(width: 6),
              _roundBtn(Icons.settings_outlined, () => showSettingsDialog(context, s)),
            ]),
            const SizedBox(height: 14),
            Row(children: [
              Icon(Icons.calendar_today_outlined, size: 15, color: Colors.white.withValues(alpha: .85)),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  '${dateText(_now)} · ${_clockWithSeconds(_now)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w700,
                    fontSize: 13.5,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              const SizedBox(width: 8),
              _bannerThemeToggle(dark),
            ]),
            const SizedBox(height: 10),
            Material(
              color: Colors.white.withValues(alpha: .14),
              borderRadius: BorderRadius.circular(18),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: () async {
                  final prevLat = s.site.lat;
                  final prevLon = s.site.lon;
                  await showLocationSheet(context, s);
                  if (!mounted) return;
                  final changed = s.site.lat != prevLat || s.site.lon != prevLon;
                  if (changed) {
                    setState(() {
                      _liveAddress = null;
                      _gpsAccuracyM = null;
                    });
                  } else {
                    await _refreshLiveLocation();
                  }
                },
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  child: Row(children: [
                    Icon(Icons.location_on, size: 18, color: Colors.white.withValues(alpha: .92)),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _resolvedLocationText(),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w700,
                          fontSize: 13,
                          height: 1.25,
                        ),
                      ),
                    ),
                    if (_gpsAccuracyM != null) ...[
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: .18),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          '±${_gpsAccuracyM!.toStringAsFixed(1)} m',
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w800,
                            fontSize: 11.5,
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(width: 4),
                    Icon(Icons.chevron_right_rounded, size: 20, color: Colors.white.withValues(alpha: .88)),
                  ]),
                ),
              ),
            ),
          ]),
        ),
        const SizedBox(height: 12),

        // ---------- attendance strip ----------
        Panel(
          radius: 22,
          padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
          onTap: () => _go(AttendancePage(state: s)),
          child: Row(children: [
            Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(color: (open != null ? C.green : C.amber).withValues(alpha: .16), borderRadius: BorderRadius.circular(14)),
              child: Icon(open != null ? Icons.how_to_reg : Icons.fingerprint, color: open != null ? C.green : C.amber),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(open != null ? 'Checked in · ${clockText(open.inMs)}' : 'Not checked in', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
                Text(open != null ? '${open.inOffice ? 'Office' : 'Field'} · worked today ${durText(emp.workedOn(today))}' : 'Tap to check in', style: TextStyle(color: C.mute, fontSize: 12.5)),
              ]),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(color: open != null ? C.red.withValues(alpha: .14) : C.green.withValues(alpha: .16), borderRadius: BorderRadius.circular(12)),
              child: Text(open != null ? 'Check out' : 'Check in', style: TextStyle(color: open != null ? C.red : C.green, fontWeight: FontWeight.w800, fontSize: 12.5)),
            ),
          ]),
        ),
        const SizedBox(height: 12),

        // ---------- the four tools ----------
        Padding(padding: const EdgeInsets.fromLTRB(4, 4, 4, 8), child: Text('Work tools', style: TextStyle(color: C.mute, fontWeight: FontWeight.w800, fontSize: 12.5))),
        LayoutBuilder(
          builder: (context, bc) {
            final cols = bc.maxWidth >= 820 ? 4 : 2;
            final ratio = bc.maxWidth >= 820
                ? 1.14
                : bc.maxWidth >= 560
                    ? 1.55
                    : (bc.maxWidth < 350 ? 1.04 : 1.20);
            return GridView.count(
          crossAxisCount: cols,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: 10,
          crossAxisSpacing: 10,
          childAspectRatio: ratio,
          children: [
            if (s.account?.hasModule('attendance') ?? true)
              _Tool(
                icon: Icons.fingerprint,
                color: C.green,
                title: 'Attendance',
                sub: 'Leaves · Tour bills',
                stat: open != null ? 'In ${clockText(open.inMs)}' : '${emp.leaves.where((l) => l.status == 'Pending').length} leave pending',
                onTap: () => _go(AttendancePage(state: s)),
              ),
            if (s.account?.hasModule('leads') ?? true)
              _Tool(
                icon: Icons.groups_outlined,
                color: C.purple,
                title: 'Leads',
                sub: 'Follow up and convert',
                stat: '$openLeads open',
                onTap: () => _go(LeadsPage(state: s)),
              ),
            if (s.account?.hasModule('quick_estimate') ?? true)
              _Tool(
                icon: Icons.speed_outlined,
                color: C.sky,
                title: 'Quick Estimator',
                sub: 'Bill to system size',
                stat: 'Instant estimate',
                onTap: () => _go(QuickEstimatePage(state: s)),
              ),
            if (s.account?.hasModule('quotation') ?? true)
              _Tool(
                icon: Icons.request_quote_outlined,
                color: C.orange,
                title: 'Give a Quotation',
                sub: 'PDF and Word',
                stat: '$quotesThisMonth this month',
                onTap: () => _go(QuotationPage(state: s)),
              ),
          ],
        );
          },
        ),
        const SizedBox(height: 14),

        // ---------- inverter fleet ----------
        Panel(
          radius: 22,
          padding: const EdgeInsets.all(14),
          onTap: () => s.setTab(3),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(color: plants.isEmpty ? C.chipSun : C.chipGreen, borderRadius: BorderRadius.circular(13)),
                child: Icon(Icons.electric_bolt, color: plants.isEmpty ? C.orange : C.green, size: 22),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Text('Inverter fleet', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
                  Text(plants.isEmpty ? 'No plant connected yet. Open the Inverter tab.' : '$online of ${plants.length} plants online', style: TextStyle(color: C.mute, fontSize: 12.5)),
                ]),
              ),
              OmBadgeButton(state: s),
            ]),
            if (plants.isNotEmpty) ...[
              const SizedBox(height: 12),
              Row(children: [
                Expanded(child: _mini('Live output', '${live.toStringAsFixed(2)} kW', C.orange)),
                const SizedBox(width: 8),
                Expanded(child: _mini('Today', '${fmt1(todayKwh)} kWh', C.green)),
                const SizedBox(width: 8),
                Expanded(child: _mini('Open alerts', '${alerts.length}', alerts.isEmpty ? C.green : C.amber)),
              ]),
            ],
          ]),
        ),

        // ---------- recent quotations ----------
        if (emp.quotes.isNotEmpty) ...[
          Padding(padding: const EdgeInsets.fromLTRB(4, 16, 4, 8), child: Text('Recent quotations', style: TextStyle(color: C.mute, fontWeight: FontWeight.w800, fontSize: 12.5))),
          for (final q in emp.quotes.take(3))
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Panel(
                radius: 16,
                padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
                onTap: () => _go(QuotationPage(state: s)),
                child: Row(children: [
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(q.customer.isEmpty ? q.number : q.customer, style: const TextStyle(fontWeight: FontWeight.w800)),
                      Text('${q.number} · ${fmt1(q.kwp)} kW', style: TextStyle(color: C.mute, fontSize: 12)),
                    ]),
                  ),
                  Text(inr(q.net), style: TextStyle(color: C.orange, fontWeight: FontWeight.w800)),
                ]),
              ),
            ),
        ],
      ],
    );
  }

  Widget _mini(String label, String value, Color c) => Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(color: C.card2, borderRadius: BorderRadius.circular(12), border: Border.all(color: C.line)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label, style: TextStyle(color: C.mute, fontSize: 11, fontWeight: FontWeight.w700)),
          const SizedBox(height: 3),
          FittedBox(fit: BoxFit.scaleDown, child: Text(value, style: TextStyle(color: c, fontWeight: FontWeight.w800, fontSize: 15))),
        ]),
      );
}

class _Tool extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String title, sub, stat;
  final VoidCallback onTap;
  const _Tool({required this.icon, required this.color, required this.title, required this.sub, required this.stat, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: C.card,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24), side: BorderSide(color: C.line)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(color: color.withValues(alpha: .16), borderRadius: BorderRadius.circular(14)),
              child: Icon(icon, color: color, size: 24),
            ),
            const Spacer(),
            FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Text(title, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16))),
            Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: C.mute, fontSize: 12)),
            const SizedBox(height: 4),
            Text(stat, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: color, fontWeight: FontWeight.w800, fontSize: 12)),
          ]),
        ),
      ),
    );
  }
}
