import 'dart:async';
import 'package:flutter/material.dart';
import '../core/calc.dart';
import '../core/emp_data.dart';
import '../core/fleet.dart';
import '../core/store.dart';
import 'emp_attendance.dart';
import 'emp_leads.dart';
import 'emp_quick_estimate.dart';
import 'emp_quotation.dart';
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
  Timer? _tick;
  DateTime _now = DateTime.now();

  AppState get s => widget.state;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() => _now = DateTime.now());
    });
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
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: dark ? const [Color(0xFF9A3412), Color(0xFF1D4ED8)] : const [Color(0xFFEA580C), Color(0xFF2563EB)],
            ),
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
              Expanded(child: Text('${dateText(_now)} · ${clockText(_now.millisecondsSinceEpoch)}', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 13.5))),
              Icon(Icons.location_on, size: 15, color: Colors.white.withValues(alpha: .85)),
              const SizedBox(width: 4),
              Flexible(child: Text(s.site.city, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 13))),
            ]),
          ]),
        ),
        const SizedBox(height: 12),

        // ---------- attendance strip ----------
        Panel(
          radius: 22,
          padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
          onTap: () => _go(EmpAttendancePage(state: s)),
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
                onTap: () => _go(EmpAttendancePage(state: s)),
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
