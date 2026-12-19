import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:url_launcher/url_launcher.dart';
import '../core/backend_service.dart';
import '../core/emp_data.dart';
import '../core/lead_documents_data.dart';
import '../core/org_sync.dart';
import '../core/store.dart';
import 'theme.dart';
import 'widgets.dart';

class LeadDocumentsPage extends StatefulWidget {
  final AppState state;
  final Lead lead;
  const LeadDocumentsPage({super.key, required this.state, required this.lead});

  @override
  State<LeadDocumentsPage> createState() => _LeadDocumentsPageState();
}

class _LeadDocumentsPageState extends State<LeadDocumentsPage> {
  final ImagePicker _picker = ImagePicker();
  String _stageFilter = 'all';
  late String _selectedStateId;
  String _serverUrl = '';
  bool _loading = true;
  bool _busy = false;
  String _error = '';
  List<Map<String, dynamic>> _docs = const [];

  AppState get s => widget.state;
  Lead get lead => widget.lead;

  @override
  void initState() {
    super.initState();
    _selectedStateId = lead.stateId.isNotEmpty
        ? normalizeDocumentStateId(lead.stateId)
        : inferStateFromCity(lead.address);
    _load();
  }

  Future<void> _load({String? overrideState}) async {
    setState(() {
      _loading = true;
      _error = '';
    });
    final url = await OrgSyncService.resolveReachableServerUrl(s.prefs.backendUrl);
    _serverUrl = url;
    final hash = s.syncTicketHash;
    if (url.isEmpty || hash.isEmpty) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = 'Connect your server URL in Settings to upload & store lead documents.';
        });
      }
      return;
    }
    final stateToUse = overrideState ?? _selectedStateId;
    await BackendService.syncLeadToServer(
      rawBaseUrl: url,
      ticketHash: hash,
      mobileNumber: s.loginMobile,
      lead: {
        'id': lead.id,
        'customerName': lead.name,
        'mobileNumber': lead.mobile,
        'city': lead.address,
        'state': stateToUse,
        'stage': normalizeLeadStage(lead.stage),
        'estimatedKwp': lead.kwp,
        'ownerMobile': lead.ownerMobile.isNotEmpty ? lead.ownerMobile : s.loginMobile,
        'ownerName': lead.ownerName.isNotEmpty ? lead.ownerName : (s.account?.name ?? s.loginMobile),
      },
    );
    final res = await BackendService.getLeadDocuments(
      rawBaseUrl: url,
      ticketHash: hash,
      mobileNumber: s.loginMobile,
      leadId: lead.id,
      stateId: stateToUse,
    );
    if (!mounted) return;
    if (res.ok) {
      _applyServerLeadSummary(res.lead);
      setState(() {
        _docs = res.documents;
        _loading = false;
      });
    } else {
      setState(() {
        _loading = false;
        _error = res.error;
      });
    }
  }

  void _applyServerLeadSummary(Map<String, dynamic>? serverLead) {
    if (serverLead == null) return;
    lead.stateId = normalizeDocumentStateId((serverLead['state'] as String?) ?? _selectedStateId);
    lead.documentProgressPct = (serverLead['documentProgressPct'] as num?)?.toInt() ?? lead.documentProgressPct;
    lead.uploadedDocsCount = (serverLead['uploadedDocsCount'] as num?)?.toInt() ?? lead.uploadedDocsCount;
    lead.requiredDocsTotal = (serverLead['requiredDocsTotal'] as num?)?.toInt() ?? lead.requiredDocsTotal;
    lead.ownerMobile = (serverLead['ownerMobile'] as String?) ?? lead.ownerMobile;
    lead.ownerName = (serverLead['ownerName'] as String?) ?? lead.ownerName;
    s.emp.upsertLead(lead);
  }

  String _mimeForName(String name) {
    final lower = name.toLowerCase();
    if (lower.endsWith('.png')) return 'image/png';
    if (lower.endsWith('.webp')) return 'image/webp';
    if (lower.endsWith('.pdf')) return 'application/pdf';
    return 'image/jpeg';
  }

  Future<void> _pickAndUpload({
    required String docKey,
    required String stage,
    required String title,
    required bool isRequired,
    required ImageSource source,
  }) async {
    if (_busy) return;
    final hash = s.syncTicketHash;
    if (_serverUrl.isEmpty || hash.isEmpty) {
      toast(context, 'Connect your server URL in Settings first.');
      return;
    }
    try {
      final picked = await _picker.pickImage(
        source: source,
        imageQuality: 85,
        maxWidth: 2200,
        maxHeight: 2200,
      );
      if (picked == null) return;
      final bytes = await picked.readAsBytes();
      if (bytes.length > 8 * 1024 * 1024) {
        if (mounted) toast(context, 'File must be under 8 MB.');
        return;
      }
      setState(() => _busy = true);
      final safeName = picked.name.isNotEmpty ? picked.name : '${docKey}_${DateTime.now().millisecondsSinceEpoch}.jpg';
      final res = await BackendService.uploadLeadDocument(
        rawBaseUrl: _serverUrl,
        ticketHash: hash,
        mobileNumber: s.loginMobile,
        leadId: lead.id,
        docKey: docKey,
        stage: stage,
        title: title,
        isRequired: isRequired,
        stateId: _selectedStateId,
        fileName: safeName,
        mimeType: _mimeForName(safeName),
        base64Data: base64Encode(bytes),
      );
      if (!mounted) return;
      setState(() => _busy = false);
      if (res.ok) {
        _applyServerLeadSummary(res.lead);
        toast(context, 'Document saved to server.');
        await _load();
      } else {
        toast(context, res.error.isNotEmpty ? res.error : 'Upload failed.');
      }
    } catch (_) {
      if (mounted) {
        setState(() => _busy = false);
        toast(context, 'Could not pick or upload image.');
      }
    }
  }

  Future<void> _setStatus(String docId, String status) async {
    if (_busy || _serverUrl.isEmpty) return;
    setState(() => _busy = true);
    final res = await BackendService.updateLeadDocumentStatus(
      rawBaseUrl: _serverUrl,
      ticketHash: s.syncTicketHash,
      mobileNumber: s.loginMobile,
      leadId: lead.id,
      docId: docId,
      status: status,
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (res.ok) {
      _applyServerLeadSummary(res.lead);
      await _load();
    } else {
      toast(context, res.error.isNotEmpty ? res.error : 'Status update failed.');
    }
  }

  Future<void> _deleteDoc(String docId, String title) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Remove uploaded file?'),
        content: Text(title),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text('Delete', style: TextStyle(color: C.red)),
          ),
        ],
      ),
    );
    if (ok != true || _serverUrl.isEmpty) return;
    setState(() => _busy = true);
    final res = await BackendService.deleteLeadDocument(
      rawBaseUrl: _serverUrl,
      ticketHash: s.syncTicketHash,
      mobileNumber: s.loginMobile,
      leadId: lead.id,
      docId: docId,
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (res.ok) {
      _applyServerLeadSummary(res.lead);
      toast(context, 'Document removed.');
      await _load();
    } else {
      toast(context, res.error.isNotEmpty ? res.error : 'Delete failed.');
    }
  }

  Future<void> _openDownloadUrl(String relativeOrFull) async {
    if (relativeOrFull.isEmpty) return;
    final full = relativeOrFull.startsWith('http')
        ? relativeOrFull
        : '${BackendService.cleanBaseUrl(_serverUrl)}$relativeOrFull';
    try {
      await launchUrl(Uri.parse(full), mode: LaunchMode.externalApplication);
    } catch (_) {
      if (mounted) toast(context, 'Could not open document link.');
    }
  }

  Future<void> _showAddCustomDialog() async {
    final titleCtrl = TextEditingController();
    var stage = 'discom_subsidy';
    final saved = await showDialog<({String title, String stage})>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          title: const Text('Add custom document'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: titleCtrl,
                decoration: plainField().copyWith(hintText: 'e.g. Site NOC / Building Plan'),
              ),
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                initialValue: stage,
                isExpanded: true,
                decoration: plainField(),
                items: [
                  for (final st in kLeadDocumentStages)
                    DropdownMenuItem(value: st.id, child: Text(st.label)),
                ],
                onChanged: (v) => setDlg(() => stage = v ?? stage),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            FilledButton(
              onPressed: () {
                final t = titleCtrl.text.trim();
                if (t.isEmpty) return;
                Navigator.pop(ctx, (title: t, stage: stage));
              },
              child: const Text('Pick Photo'),
            ),
          ],
        ),
      ),
    );
    titleCtrl.dispose();
    if (saved == null) return;
    final key = 'custom_${DateTime.now().millisecondsSinceEpoch}';
    await _pickAndUpload(
      docKey: key,
      stage: saved.stage,
      title: saved.title,
      isRequired: false,
      source: ImageSource.gallery,
    );
  }

  Color _statusColor(String status) {
    switch (status.toLowerCase()) {
      case 'verified':
        return C.green;
      case 'uploaded':
        return C.sky;
      case 'rejected':
        return C.red;
      default:
        return C.amber;
    }
  }

  String _formatSize(num? bytes) {
    final b = (bytes ?? 0).toDouble();
    if (b <= 0) return '';
    if (b < 1024) return '${b.round()} B';
    if (b < 1024 * 1024) return '${(b / 1024).toStringAsFixed(0)} KB';
    return '${(b / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  @override
  Widget build(BuildContext context) {
    final stateInfo = getDocumentStateInfo(_selectedStateId);
    final templates = getChecklistTemplatesForState(_selectedStateId);
    final byKey = <String, Map<String, dynamic>>{};
    final customDocs = <Map<String, dynamic>>[];
    final templateKeys = templates.map((t) => t.key).toSet();
    for (final d in _docs) {
      final key = (d['docKey'] as String?) ?? '';
      if (templateKeys.contains(key)) {
        byKey[key] = d;
      } else {
        customDocs.add(d);
      }
    }

    final requiredTotal = templates.where((t) => t.required).length;
    final requiredDone = templates.where((t) {
      if (!t.required) return false;
      final d = byKey[t.key];
      final st = ((d?['status'] as String?) ?? 'pending').toLowerCase();
      return d != null && (st == 'uploaded' || st == 'verified');
    }).length;
    final pct = requiredTotal > 0 ? ((requiredDone * 100) / requiredTotal).round() : 0;

    final shownTemplates = templates
        .where((t) => _stageFilter == 'all' || t.stage == _stageFilter)
        .toList();
    final shownCustom = customDocs
        .where((d) => _stageFilter == 'all' || (d['stage'] as String?) == _stageFilter)
        .toList();

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(lead.name, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
            Text(
              'Documents · ${stateInfo.label} (${stateInfo.discomSummary})',
              style: TextStyle(fontSize: 11.5, color: C.mute),
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Add custom document',
            onPressed: _busy ? null : _showAddCustomDialog,
            icon: const Icon(Icons.note_add_outlined),
          ),
          IconButton(
            tooltip: 'Refresh',
            onPressed: _loading || _busy ? null : () => _load(),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 780),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 28),
              children: [
                Panel(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: DropdownButtonFormField<String>(
                              initialValue: _selectedStateId,
                              isExpanded: true,
                              decoration: plainField().copyWith(labelText: 'Customer State (Checklist)'),
                              items: [
                                for (final st in kSupportedDocumentStates)
                                  DropdownMenuItem(value: st.id, child: Text('${st.label} (${st.discomSummary})', overflow: TextOverflow.ellipsis)),
                              ],
                              onChanged: (v) {
                                if (v == null || v == _selectedStateId) return;
                                setState(() => _selectedStateId = v);
                                _load(overrideState: v);
                              },
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              'Mandatory documents: $requiredDone / $requiredTotal completed',
                              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                            ),
                          ),
                          Tag('$pct%', pct == 100 ? C.green : C.orange),
                        ],
                      ),
                      const SizedBox(height: 6),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: LinearProgressIndicator(
                          value: requiredTotal > 0 ? (requiredDone / requiredTotal).clamp(0.0, 1.0) : 0,
                          minHeight: 8,
                          backgroundColor: C.line,
                          color: pct == 100 ? C.green : C.orange,
                        ),
                      ),
                      if (lead.ownerName.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Text(
                          'Assigned employee: ${lead.ownerName}${lead.ownerMobile.isNotEmpty ? ' (+91 ${lead.ownerMobile})' : ''}',
                          style: TextStyle(fontSize: 11.5, color: C.mute),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                if (_error.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Panel(
                      padding: const EdgeInsets.all(12),
                      child: Row(
                        children: [
                          Icon(Icons.info_outline, color: C.amber, size: 18),
                          const SizedBox(width: 8),
                          Expanded(child: Text(_error, style: TextStyle(color: C.amber, fontSize: 12.5))),
                        ],
                      ),
                    ),
                  ),
                if (_busy)
                  const Padding(
                    padding: EdgeInsets.only(bottom: 8),
                    child: LinearProgressIndicator(minHeight: 3),
                  ),
                SizedBox(
                  height: 40,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: ChoiceChip(
                          label: const Text('All Stages'),
                          selected: _stageFilter == 'all',
                          onSelected: (_) => setState(() => _stageFilter = 'all'),
                        ),
                      ),
                      for (final st in kLeadDocumentStages)
                        Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: ChoiceChip(
                            label: Text(st.label),
                            selected: _stageFilter == st.id,
                            onSelected: (_) => setState(() => _stageFilter = st.id),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                if (_loading)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 40),
                    child: Center(child: CircularProgressIndicator()),
                  )
                else ...[
                  for (final t in shownTemplates)
                    _buildDocCard(
                      docKey: t.key,
                      stage: t.stage,
                      title: t.title,
                      isRequired: t.required,
                      existing: byKey[t.key],
                    ),
                  for (final d in shownCustom)
                    _buildDocCard(
                      docKey: (d['docKey'] as String?) ?? 'custom',
                      stage: (d['stage'] as String?) ?? 'discom_subsidy',
                      title: (d['title'] as String?) ?? 'Custom Document',
                      isRequired: d['required'] == true,
                      existing: d,
                    ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildDocCard({
    required String docKey,
    required String stage,
    required String title,
    required bool isRequired,
    required Map<String, dynamic>? existing,
  }) {
    final status = ((existing?['status'] as String?) ?? 'pending').toLowerCase();
    final hasFile = existing != null && ((existing['downloadUrl'] as String?) ?? '').isNotEmpty;
    final docId = (existing?['id'] as String?) ?? '';
    final stageLabel = kLeadDocumentStages.firstWhere(
      (s) => s.id == stage,
      orElse: () => kLeadDocumentStages.first,
    ).label;

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Panel(
        padding: const EdgeInsets.all(13),
        radius: 18,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
                      const SizedBox(height: 2),
                      Text(
                        '$stageLabel${isRequired ? ' · Required' : ' · Optional'}',
                        style: TextStyle(fontSize: 11.5, color: C.mute),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Tag(status.toUpperCase(), _statusColor(status)),
              ],
            ),
            if (hasFile) ...[
              const SizedBox(height: 6),
              Text(
                '${(existing['originalFileName'] as String?) ?? 'file'}'
                '${_formatSize(existing['sizeBytes'] as num?).isNotEmpty ? ' · ${_formatSize(existing['sizeBytes'] as num?)}' : ''}'
                '${((existing['uploadedByName'] as String?) ?? '').isNotEmpty ? ' · by ${existing['uploadedByName']}' : ''}',
                style: TextStyle(fontSize: 11.5, color: C.mute),
                overflow: TextOverflow.ellipsis,
              ),
            ],
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                OutlinedButton.icon(
                  onPressed: _busy
                      ? null
                      : () => _pickAndUpload(
                            docKey: docKey,
                            stage: stage,
                            title: title,
                            isRequired: isRequired,
                            source: ImageSource.camera,
                          ),
                  icon: const Icon(Icons.camera_alt_outlined, size: 16),
                  label: Text(hasFile ? 'Retake' : 'Camera'),
                ),
                OutlinedButton.icon(
                  onPressed: _busy
                      ? null
                      : () => _pickAndUpload(
                            docKey: docKey,
                            stage: stage,
                            title: title,
                            isRequired: isRequired,
                            source: ImageSource.gallery,
                          ),
                  icon: const Icon(Icons.photo_library_outlined, size: 16),
                  label: Text(hasFile ? 'Replace' : 'Upload'),
                ),
                if (hasFile)
                  TextButton.icon(
                    onPressed: () => _openDownloadUrl((existing['downloadUrl'] as String?) ?? ''),
                    icon: const Icon(Icons.open_in_new, size: 16),
                    label: const Text('View'),
                  ),
                if (hasFile && docId.isNotEmpty && status != 'verified')
                  TextButton.icon(
                    onPressed: _busy ? null : () => _setStatus(docId, 'verified'),
                    icon: Icon(Icons.verified_outlined, size: 16, color: C.green),
                    label: Text('Verify', style: TextStyle(color: C.green)),
                  ),
                if (hasFile && docId.isNotEmpty)
                  TextButton.icon(
                    onPressed: _busy ? null : () => _deleteDoc(docId, title),
                    icon: Icon(Icons.delete_outline, size: 16, color: C.red),
                    label: Text('Delete', style: TextStyle(color: C.red)),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
