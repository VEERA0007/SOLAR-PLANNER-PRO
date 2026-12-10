import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import '../core/accounts.dart';
import '../core/calc.dart';
import '../core/emp_data.dart';
import '../core/store.dart';
import 'emp_quotation.dart';
import 'theme.dart';
import 'widgets.dart';

const _sources = ['Walk-in', 'Referral', 'Website', 'Social media', 'Phone call', 'Existing customer', 'Other'];

Color stageColor(String s) {
  switch (s) {
    case 'Won':
      return C.green;
    case 'Lost':
      return C.red;
    case 'New':
      return C.sky;
    case 'Negotiation':
      return C.purple;
    default:
      return C.amber;
  }
}

/// Customer leads: add, follow up, call / WhatsApp, move through stages, and turn into a quotation.
class LeadsPage extends StatefulWidget {
  final AppState state;
  const LeadsPage({super.key, required this.state});
  @override
  State<LeadsPage> createState() => _LeadsPageState();
}

class _LeadsPageState extends State<LeadsPage> {
  String stage = 'All';
  final search = TextEditingController();

  AppState get s => widget.state;

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  Future<void> _open(Uri u) async {
    try {
      await launchUrl(u, mode: LaunchMode.externalApplication);
    } catch (_) {
      if (mounted) toast(context, 'Could not open the app');
    }
  }

  Future<void> _edit([Lead? lead]) async {
    final saved = await Navigator.of(context).push<Lead>(
      MaterialPageRoute(builder: (_) => _LeadForm(lead: lead)),
    );
    if (saved != null) {
      s.emp.upsertLead(saved);
      if (mounted) toast(context, lead == null ? 'Lead added' : 'Lead updated');
    }
  }

  Future<void> _delete(Lead l) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete this lead?'),
        content: Text(l.name),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: Text('Delete', style: TextStyle(color: C.red))),
        ],
      ),
    );
    if (ok == true) s.emp.removeLead(l.id);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Leads', style: TextStyle(fontWeight: FontWeight.w800))),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _edit(),
        backgroundColor: C.orange,
        foregroundColor: Colors.white,
        icon: const Icon(Icons.person_add_alt_1),
        label: const Text('New lead', style: TextStyle(fontWeight: FontWeight.w800)),
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: ListenableBuilder(
              listenable: s.emp,
              builder: (context, _) {
                final all = s.emp.leads;
                final q = search.text.trim().toLowerCase();
                final shown = [
                  for (final l in all)
                    if ((stage == 'All' || l.stage == stage) && (q.isEmpty || l.name.toLowerCase().contains(q) || l.mobile.contains(q) || l.address.toLowerCase().contains(q))) l
                ];
                final won = all.where((l) => l.stage == 'Won').length;
                final open = all.where((l) => l.stage != 'Won' && l.stage != 'Lost').length;
                return ListView(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 90),
                  children: [
                    StatGrid([
                      StatTile('Total leads', '${all.length}'),
                      StatTile('Open', '$open', hi: open > 0),
                      StatTile('Won', '$won'),
                      StatTile('Conversion', all.isEmpty ? '-' : '${(won * 100 / all.length).round()}%'),
                    ]),
                    TextField(
                      controller: search,
                      onChanged: (_) => setState(() {}),
                      decoration: plainField().copyWith(hintText: 'Search name, mobile or place', prefixIcon: const Icon(Icons.search)),
                    ),
                    const SizedBox(height: 10),
                    SizedBox(
                      height: 40,
                      child: ListView(scrollDirection: Axis.horizontal, children: [
                        for (final st in ['All', ...kLeadStages])
                          Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: ChoiceChip(
                              label: Text(st == 'All' ? 'All (${all.length})' : '$st (${all.where((l) => l.stage == st).length})'),
                              selected: stage == st,
                              onSelected: (_) => setState(() => stage = st),
                            ),
                          ),
                      ]),
                    ),
                    const SizedBox(height: 10),
                    if (shown.isEmpty)
                      Panel(child: Text(all.isEmpty ? 'No leads yet. Tap New lead to add the first one.' : 'No leads match.', style: TextStyle(color: C.mute))),
                    for (final l in shown)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: Panel(
                          radius: 20,
                          padding: const EdgeInsets.fromLTRB(14, 12, 8, 8),
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Row(children: [
                              Expanded(child: Text(l.name, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15.5))),
                              Tag(l.stage, stageColor(l.stage)),
                              PopupMenuButton<String>(
                                onSelected: (v) {
                                  if (v == 'edit') _edit(l);
                                  if (v == 'delete') _delete(l);
                                },
                                itemBuilder: (_) => const [
                                  PopupMenuItem(value: 'edit', child: Text('Edit')),
                                  PopupMenuItem(value: 'delete', child: Text('Delete')),
                                ],
                              ),
                            ]),
                            Text('${l.mobile}${l.address.isEmpty ? '' : ' · ${l.address}'}', style: TextStyle(color: C.mute, fontSize: 12.5)),
                            Text('${l.source}${l.kwp > 0 ? ' · ${fmt1(l.kwp)} kW interest' : ''} · updated ${dateText(DateTime.fromMillisecondsSinceEpoch(l.updatedMs))}', style: TextStyle(color: C.mute, fontSize: 11.5)),
                            if (l.notes.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 4), child: Text(l.notes, style: const TextStyle(fontSize: 12.5))),
                            const SizedBox(height: 4),
                            Row(children: [
                              _Act(Icons.call_outlined, 'Call', () => _open(Uri(scheme: 'tel', path: l.mobile))),
                              _Act(Icons.chat_outlined, 'WhatsApp', () => _open(Uri.parse('https://wa.me/91${normalizeMobile(l.mobile)}'))),
                              _Act(Icons.request_quote_outlined, 'Quotation', () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => QuotationPage(state: s, lead: l)))),
                            ]),
                          ]),
                        ),
                      ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _Act extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  const _Act(this.icon, this.label, this.onTap);
  @override
  Widget build(BuildContext context) => Expanded(
        child: TextButton.icon(onPressed: onTap, icon: Icon(icon, size: 18), label: FittedBox(fit: BoxFit.scaleDown, child: Text(label))),
      );
}

class _LeadForm extends StatefulWidget {
  final Lead? lead;
  const _LeadForm({this.lead});
  @override
  State<_LeadForm> createState() => _LeadFormState();
}

class _LeadFormState extends State<_LeadForm> {
  late final name = TextEditingController(text: widget.lead?.name ?? '');
  late final mobile = TextEditingController(text: widget.lead?.mobile ?? '');
  late final address = TextEditingController(text: widget.lead?.address ?? '');
  late final notes = TextEditingController(text: widget.lead?.notes ?? '');
  late final kwp = TextEditingController(text: (widget.lead?.kwp ?? 0) > 0 ? trimKw(widget.lead!.kwp) : '');
  late String source = _sources.contains(widget.lead?.source) ? widget.lead!.source : _sources.first;
  late String stage = kLeadStages.contains(widget.lead?.stage) ? widget.lead!.stage : kLeadStages.first;
  String error = '';

  static String trimKw(double v) => v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toString();

  @override
  void dispose() {
    for (final c in [name, mobile, address, notes, kwp]) {
      c.dispose();
    }
    super.dispose();
  }

  void _save() {
    if (name.text.trim().isEmpty) {
      setState(() => error = 'Enter the customer name.');
      return;
    }
    final m = normalizeMobile(mobile.text);
    if (m.length != 10) {
      setState(() => error = 'Enter a 10-digit mobile number.');
      return;
    }
    final kwpErr = validateNumText(kwp.text, min: 0.1, max: 5000, allowZero: false);
    if (kwpErr != null) {
      setState(() => error = 'System size (kW): $kwpErr');
      return;
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    Navigator.pop(
      context,
      Lead(
        id: widget.lead?.id ?? now.toString(),
        name: name.text.trim(),
        mobile: m,
        address: address.text.trim(),
        source: source,
        stage: stage,
        notes: notes.text.trim(),
        kwp: kwp.text.trim().isEmpty ? 0 : double.parse(kwp.text.trim()),
        createdMs: widget.lead?.createdMs ?? now,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: C.bg,
      appBar: AppBar(
        backgroundColor: C.card,
        surfaceTintColor: Colors.transparent,
        title: Text(widget.lead == null ? 'New Lead' : 'Edit Lead', style: const TextStyle(fontWeight: FontWeight.w800)),
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(18, 14, 18, 28),
              children: [
          const FieldLabel('Customer name', icon: Icons.person_outline),
          TextField(controller: name, textCapitalization: TextCapitalization.words, decoration: plainField()),
          const FieldLabel('Mobile number', icon: Icons.phone_outlined),
          TextField(
            controller: mobile,
            keyboardType: TextInputType.phone,
            inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9+ ]')), LengthLimitingTextInputFormatter(14)],
            decoration: plainField(),
          ),
          const FieldLabel('Place / address', icon: Icons.location_on_outlined),
          TextField(controller: address, textCapitalization: TextCapitalization.words, decoration: plainField()),
          Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const FieldLabel('Source'),
                DropdownButtonFormField<String>(
                  initialValue: source,
                  isExpanded: true,
                  decoration: plainField(),
                  items: [for (final x in _sources) DropdownMenuItem(value: x, child: Text(x, overflow: TextOverflow.ellipsis))],
                  onChanged: (v) => setState(() => source = v ?? source),
                ),
              ]),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const FieldLabel('Stage'),
                DropdownButtonFormField<String>(
                  initialValue: stage,
                  isExpanded: true,
                  decoration: plainField(),
                  items: [for (final x in kLeadStages) DropdownMenuItem(value: x, child: Text(x, overflow: TextOverflow.ellipsis))],
                  onChanged: (v) => setState(() => stage = v ?? stage),
                ),
              ]),
            ),
          ]),
          const FieldLabel('System size of interest (kW, optional)'),
          TextField(controller: kwp, keyboardType: const TextInputType.numberWithOptions(decimal: true), onChanged: (_) => setState(() {}), decoration: plainField(error: validateNumText(kwp.text, min: 0.1, max: 5000, allowZero: false)).copyWith(hintText: 'e.g. 5')),
          const FieldLabel('Notes / follow-up'),
          TextField(controller: notes, maxLines: 3, decoration: plainField()),
          if (error.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 10), child: Text(error, style: TextStyle(color: C.red, fontWeight: FontWeight.w600))),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: _save,
            icon: const Icon(Icons.save_outlined),
            label: const Text('Save lead', style: TextStyle(fontWeight: FontWeight.w800)),
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(50), backgroundColor: C.orange, foregroundColor: Colors.white, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18))),
          ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
