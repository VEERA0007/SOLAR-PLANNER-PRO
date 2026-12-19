import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import '../core/accounts.dart';
import '../core/backend_service.dart';
import '../core/calc.dart';
import '../core/emp_data.dart';
import '../core/lead_documents_data.dart';
import '../core/org_sync.dart';
import '../core/store.dart';
import 'emp_quotation.dart';
import 'lead_documents_page.dart';
import 'theme.dart';
import 'widgets.dart';

const _sources = ['Walk-in', 'Referral', 'Website', 'Social media', 'Phone call', 'Existing customer', 'Other'];

Color stageColor(String s) {
  switch (normalizeLeadStage(s)) {
    case 'Won':
      return C.green;
    case 'Lost':
      return C.red;
    case 'New':
      return C.sky;
    case 'Negotiation':
      return C.purple;
    case 'Documents':
      return C.blue;
    default:
      return C.amber;
  }
}

/// Customer leads: add, follow up, call / WhatsApp, move through stages (including Documents),
/// upload state-specific server-stored documents per lead, and turn into a quotation.
class LeadsPage extends StatefulWidget {
  final AppState state;
  const LeadsPage({super.key, required this.state});
  @override
  State<LeadsPage> createState() => _LeadsPageState();
}

class _LeadsPageState extends State<LeadsPage> {
  String stage = 'All';
  String _scope = 'mine'; // 'mine' | 'all' (Manager+ can toggle)
  bool _syncingServer = false;
  bool _serverIsManager = false;
  final search = TextEditingController();

  AppState get s => widget.state;
  bool get _isManagerPlus => s.isManagerOrAbove || _serverIsManager;

  @override
  void initState() {
    super.initState();
    if (s.isManagerOrAbove) _scope = 'all';
    _hydrateFromServer();
  }

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  Future<void> _hydrateFromServer({String? overrideScope}) async {
    final hash = s.syncTicketHash;
    if (hash.isEmpty) return;
    setState(() => _syncingServer = true);
    final url = await OrgSyncService.resolveReachableServerUrl(s.prefs.backendUrl);
    if (url.isEmpty) {
      if (mounted) setState(() => _syncingServer = false);
      return;
    }
    final useScope = overrideScope ?? (_isManagerPlus ? _scope : 'mine');
    final res = await BackendService.fetchLeadDocumentsList(
      rawBaseUrl: url,
      ticketHash: hash,
      mobileNumber: s.loginMobile,
      scope: useScope,
    );
    if (!mounted) return;
    if (res.ok) {
      _serverIsManager = res.isManagerOrAbove;
      for (final raw in res.leads) {
        final id = (raw['id'] as String?) ?? '';
        if (id.isEmpty) continue;
        final existingIdx = s.emp.leads.indexWhere((e) => e.id == id);
        if (existingIdx >= 0) {
          final l = s.emp.leads[existingIdx];
          l.stage = normalizeLeadStage((raw['stage'] as String?) ?? l.stage);
          l.stateId = normalizeDocumentStateId((raw['state'] as String?) ?? l.stateId);
          l.ownerMobile = (raw['ownerMobile'] as String?) ?? l.ownerMobile;
          l.ownerName = (raw['ownerName'] as String?) ?? l.ownerName;
          l.documentProgressPct = (raw['documentProgressPct'] as num?)?.toInt() ?? l.documentProgressPct;
          l.uploadedDocsCount = (raw['uploadedDocsCount'] as num?)?.toInt() ?? l.uploadedDocsCount;
          l.requiredDocsTotal = (raw['requiredDocsTotal'] as num?)?.toInt() ?? l.requiredDocsTotal;
        } else {
          final nowMs = DateTime.now().millisecondsSinceEpoch;
          s.emp.leads.insert(
            0,
            Lead(
              id: id,
              name: (raw['customerName'] as String?) ?? 'Customer',
              mobile: (raw['mobileNumber'] as String?) ?? '',
              address: (raw['city'] as String?) ?? '',
              stateId: normalizeDocumentStateId(raw['state'] as String?),
              stage: normalizeLeadStage(raw['stage'] as String?),
              kwp: (raw['estimatedKwp'] as num?)?.toDouble() ?? 0,
              ownerMobile: (raw['ownerMobile'] as String?) ?? '',
              ownerName: (raw['ownerName'] as String?) ?? '',
              documentProgressPct: (raw['documentProgressPct'] as num?)?.toInt() ?? 0,
              uploadedDocsCount: (raw['uploadedDocsCount'] as num?)?.toInt() ?? 0,
              requiredDocsTotal: (raw['requiredDocsTotal'] as num?)?.toInt() ?? 0,
              createdMs: nowMs,
            ),
          );
        }
      }
      s.emp.saveLeads();
    }
    if (mounted) setState(() => _syncingServer = false);
  }

  Future<void> _syncLeadRecord(Lead l) async {
    final hash = s.syncTicketHash;
    if (hash.isEmpty) return;
    final url = await OrgSyncService.resolveReachableServerUrl(s.prefs.backendUrl);
    if (url.isEmpty) return;
    final stateId = l.stateId.isNotEmpty
        ? normalizeDocumentStateId(l.stateId)
        : inferStateFromCity(l.address);
    await BackendService.syncLeadToServer(
      rawBaseUrl: url,
      ticketHash: hash,
      mobileNumber: s.loginMobile,
      lead: {
        'id': l.id,
        'customerName': l.name,
        'mobileNumber': l.mobile,
        'city': l.address,
        'state': stateId,
        'stage': normalizeLeadStage(l.stage),
        'estimatedKwp': l.kwp,
        'ownerMobile': l.ownerMobile.isNotEmpty ? l.ownerMobile : s.loginMobile,
        'ownerName': l.ownerName.isNotEmpty ? l.ownerName : (s.account?.name ?? s.loginMobile),
      },
    );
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
      if (saved.ownerMobile.isEmpty) saved.ownerMobile = s.loginMobile;
      if (saved.ownerName.isEmpty) saved.ownerName = s.account?.name ?? s.loginMobile;
      if (saved.stateId.isEmpty) saved.stateId = inferStateFromCity(saved.address);
      s.emp.upsertLead(saved);
      _syncLeadRecord(saved);
      if (mounted) toast(context, lead == null ? 'Lead added' : 'Lead updated');
    }
  }

  Future<void> _openDocuments(Lead l) async {
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => LeadDocumentsPage(state: s, lead: l)),
    );
    if (mounted) _hydrateFromServer();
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
    final myMob = normalizeMobile(s.loginMobile);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Leads & Documents', style: TextStyle(fontWeight: FontWeight.w800)),
        actions: [
          IconButton(
            tooltip: 'Sync with server',
            onPressed: _syncingServer ? null : () => _hydrateFromServer(),
            icon: _syncingServer
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.sync),
          ),
        ],
      ),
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
                final rawAll = s.emp.leads;
                final scoped = (!_isManagerPlus || _scope == 'mine')
                    ? rawAll.where((l) => l.ownerMobile.isEmpty || normalizeMobile(l.ownerMobile) == myMob).toList()
                    : rawAll;
                final q = search.text.trim().toLowerCase();
                final shown = [
                  for (final l in scoped)
                    if ((stage == 'All' || normalizeLeadStage(l.stage) == stage) &&
                        (q.isEmpty ||
                            l.name.toLowerCase().contains(q) ||
                            l.mobile.contains(q) ||
                            l.address.toLowerCase().contains(q) ||
                            l.ownerName.toLowerCase().contains(q)))
                      l
                ];
                final won = scoped.where((l) => l.stage == 'Won').length;
                final open = scoped.where((l) => l.stage != 'Won' && l.stage != 'Lost').length;
                return ListView(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 90),
                  children: [
                    if (_isManagerPlus)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: SegmentedButton<String>(
                          segments: const [
                            ButtonSegment(value: 'all', icon: Icon(Icons.groups_outlined, size: 18), label: Text('All Team Leads')),
                            ButtonSegment(value: 'mine', icon: Icon(Icons.person_outline, size: 18), label: Text('My Leads')),
                          ],
                          selected: {_scope},
                          onSelectionChanged: (sel) {
                            final next = sel.first;
                            setState(() => _scope = next);
                            _hydrateFromServer(overrideScope: next);
                          },
                        ),
                      ),
                    StatGrid([
                      StatTile('Total leads', '${scoped.length}'),
                      StatTile('Open', '$open', hi: open > 0),
                      StatTile('Won', '$won'),
                      StatTile('Conversion', scoped.isEmpty ? '-' : '${(won * 100 / scoped.length).round()}%'),
                    ]),
                    TextField(
                      controller: search,
                      onChanged: (_) => setState(() {}),
                      decoration: plainField().copyWith(
                        hintText: 'Search name, mobile, place or employee',
                        prefixIcon: const Icon(Icons.search),
                      ),
                    ),
                    const SizedBox(height: 10),
                    SizedBox(
                      height: 40,
                      child: ListView(scrollDirection: Axis.horizontal, children: [
                        for (final st in ['All', ...kLeadStages])
                          Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: ChoiceChip(
                              label: Text(st == 'All'
                                  ? 'All (${scoped.length})'
                                  : '$st (${scoped.where((l) => normalizeLeadStage(l.stage) == st).length})'),
                              selected: stage == st,
                              onSelected: (_) => setState(() => stage = st),
                            ),
                          ),
                      ]),
                    ),
                    const SizedBox(height: 10),
                    if (shown.isEmpty)
                      Panel(child: Text(scoped.isEmpty ? 'No leads yet. Tap New lead to add the first one.' : 'No leads match.', style: TextStyle(color: C.mute))),
                    for (final l in shown)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: Panel(
                          radius: 20,
                          padding: const EdgeInsets.fromLTRB(14, 12, 8, 8),
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Row(children: [
                              Expanded(child: Text(l.name, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15.5))),
                              Tag(normalizeLeadStage(l.stage), stageColor(l.stage)),
                              PopupMenuButton<String>(
                                onSelected: (v) {
                                  if (v == 'docs') _openDocuments(l);
                                  if (v == 'edit') _edit(l);
                                  if (v == 'delete') _delete(l);
                                },
                                itemBuilder: (_) => const [
                                  PopupMenuItem(value: 'docs', child: Text('Documents')),
                                  PopupMenuItem(value: 'edit', child: Text('Edit')),
                                  PopupMenuItem(value: 'delete', child: Text('Delete')),
                                ],
                              ),
                            ]),
                            Text(
                              '${l.mobile}${l.address.isEmpty ? '' : ' · ${l.address}'}'
                              '${l.stateId.isNotEmpty ? ' · ${getDocumentStateInfo(l.stateId).label}' : ''}',
                              style: TextStyle(color: C.mute, fontSize: 12.5),
                            ),
                            Text(
                              '${l.source}${l.kwp > 0 ? ' · ${fmt1(l.kwp)} kW interest' : ''}'
                              '${_isManagerPlus && l.ownerName.isNotEmpty ? ' · Owner: ${l.ownerName}' : ''}'
                              ' · updated ${dateText(DateTime.fromMillisecondsSinceEpoch(l.updatedMs))}',
                              style: TextStyle(color: C.mute, fontSize: 11.5),
                            ),
                            if (l.notes.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 4), child: Text(l.notes, style: const TextStyle(fontSize: 12.5))),
                            const SizedBox(height: 6),
                            Row(children: [
                              _Act(Icons.call_outlined, 'Call', () => _open(Uri(scheme: 'tel', path: l.mobile))),
                              _Act(Icons.chat_outlined, 'WhatsApp', () => _open(Uri.parse('https://wa.me/91${normalizeMobile(l.mobile)}'))),
                              _Act(
                                Icons.folder_open_outlined,
                                l.documentProgressPct > 0 ? 'Docs ${l.documentProgressPct}%' : 'Documents',
                                () => _openDocuments(l),
                              ),
                              _Act(Icons.request_quote_outlined, 'Quote', () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => QuotationPage(state: s, lead: l)))),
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
        child: TextButton.icon(
          style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 4)),
          onPressed: onTap,
          icon: Icon(icon, size: 17),
          label: FittedBox(fit: BoxFit.scaleDown, child: Text(label, style: const TextStyle(fontSize: 12))),
        ),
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
  late String stage = normalizeLeadStage(widget.lead?.stage);
  late String stateId = (widget.lead?.stateId.isNotEmpty ?? false)
      ? normalizeDocumentStateId(widget.lead!.stateId)
      : inferStateFromCity(widget.lead?.address);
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
        stateId: stateId,
        notes: notes.text.trim(),
        kwp: kwp.text.trim().isEmpty ? 0 : double.parse(kwp.text.trim()),
        ownerMobile: widget.lead?.ownerMobile ?? '',
        ownerName: widget.lead?.ownerName ?? '',
        documentProgressPct: widget.lead?.documentProgressPct ?? 0,
        uploadedDocsCount: widget.lead?.uploadedDocsCount ?? 0,
        requiredDocsTotal: widget.lead?.requiredDocsTotal ?? 0,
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
                TextField(
                  controller: address,
                  textCapitalization: TextCapitalization.words,
                  onChanged: (v) {
                    final inferred = inferStateFromCity(v);
                    if (inferred != 'other' && inferred != stateId) {
                      setState(() => stateId = inferred);
                    }
                  },
                  decoration: plainField(),
                ),
                const FieldLabel('Customer state (sets document checklist)', icon: Icons.map_outlined),
                DropdownButtonFormField<String>(
                  initialValue: stateId,
                  isExpanded: true,
                  decoration: plainField(),
                  items: [
                    for (final st in kSupportedDocumentStates)
                      DropdownMenuItem(value: st.id, child: Text('${st.label} (${st.discomSummary})', overflow: TextOverflow.ellipsis)),
                  ],
                  onChanged: (v) => setState(() => stateId = v ?? stateId),
                ),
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
                TextField(
                  controller: kwp,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  onChanged: (_) => setState(() {}),
                  decoration: plainField(error: validateNumText(kwp.text, min: 0.1, max: 5000, allowZero: false)).copyWith(hintText: 'e.g. 5'),
                ),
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
