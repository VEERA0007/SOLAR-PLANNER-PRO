import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import '../core/backend_service.dart';
import '../core/org_sync.dart';
import '../core/store.dart';
import 'animated_solar_icons.dart';
import 'theme.dart';
import 'widgets.dart';

class _VeeraMessage {
  final String id;
  final String role; // 'user' | 'assistant'
  final String persona; // 'customer' | 'employee'
  final String text;
  final String createdAtIso;

  const _VeeraMessage({
    required this.id,
    required this.role,
    required this.persona,
    required this.text,
    required this.createdAtIso,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'role': role,
        'persona': persona,
        'text': text,
        'createdAtIso': createdAtIso,
      };

  static _VeeraMessage? fromJson(Map<String, dynamic> j, String expectedPersona) {
    final p = (j['persona'] as String?) ?? '';
    final r = (j['role'] as String?) ?? '';
    final t = (j['text'] as String?) ?? '';
    // Strictly reject any entry whose persona does not match the active login
    if (p != expectedPersona || (r != 'user' && r != 'assistant') || t.isEmpty) return null;
    return _VeeraMessage(
      id: (j['id'] as String?) ?? '',
      role: r,
      persona: p,
      text: t,
      createdAtIso: (j['createdAtIso'] as String?) ?? '',
    );
  }
}

const List<String> _kCustomerPrompts = [
  'Explain my solar output & ideal system size',
  'How much PM Surya Ghar subsidy can I get?',
  'Is my solar inverter performing well?',
  'Simple panel cleaning & maintenance tips',
];

const List<String> _kEmployeePrompts = [
  'Draft a WhatsApp follow-up for a residential lead',
  'Telangana & AP DISCOM document checklist',
  'How to troubleshoot an inverter grid fault alert',
  'Key ROI pitch points to close a 5 kW customer',
];

/// Floating glowing electricity-ball icon that opens the role-isolated Veera AI assistant.
class VeeraFloatingButton extends StatefulWidget {
  /// Disable continuous glow pulse in widget tests so pumpAndSettle finishes immediately.
  static bool animate = true;

  final AppState state;
  const VeeraFloatingButton({super.key, required this.state});

  @override
  State<VeeraFloatingButton> createState() => _VeeraFloatingButtonState();
}

class _VeeraFloatingButtonState extends State<VeeraFloatingButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse;

  @override
  void initState() {
    super.initState();
    _pulse = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2200),
      value: 0.45,
    );
    if (VeeraFloatingButton.animate && AnimatedSolarIcon.animate) {
      _pulse.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  void _openVeera() {
    final s = widget.state;
    if (!s.isCustomer && !s.isEmployee) return;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _VeeraChatSheet(state: s),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.state;
    if (!s.isCustomer && !s.isEmployee) return const SizedBox.shrink();
    final isEmp = s.isEmployee;
    final coreColors = isEmp
        ? const [Color(0xFF4F46E5), Color(0xFF0EA5E9), Color(0xFF10B981)]
        : const [Color(0xFF0284C7), Color(0xFFF59E0B), Color(0xFF22D3EE)];

    return AnimatedBuilder(
      animation: _pulse,
      builder: (context, _) {
        final glow = 0.35 + (_pulse.value * 0.35);
        final spread = 1.0 + (_pulse.value * 3.0);
        return Tooltip(
          message: isEmp ? 'Ask Veera AI (Employee)' : 'Ask Veera AI (Customer)',
          child: GestureDetector(
            onTap: _openVeera,
            child: Container(
              width: 52,
              height: 52,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: coreColors,
                ),
                border: Border.all(color: Colors.white.withValues(alpha: 0.85), width: 2),
                boxShadow: [
                  BoxShadow(
                    color: coreColors[1].withValues(alpha: glow),
                    blurRadius: 16,
                    spreadRadius: spread,
                  ),
                ],
              ),
              child: const Stack(
                alignment: Alignment.center,
                children: [
                  Icon(Icons.bolt_rounded, color: Colors.white, size: 28),
                  Positioned(
                    right: 7,
                    top: 7,
                    child: Icon(Icons.auto_awesome, color: Color(0xFFFEF08A), size: 11),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _VeeraChatSheet extends StatefulWidget {
  final AppState state;
  const _VeeraChatSheet({required this.state});

  @override
  State<_VeeraChatSheet> createState() => _VeeraChatSheetState();
}

class _VeeraChatSheetState extends State<_VeeraChatSheet> {
  final TextEditingController _inputCtrl = TextEditingController();
  final ScrollController _scrollCtrl = ScrollController();
  List<_VeeraMessage> _messages = [];
  bool _sending = false;
  String _error = '';

  AppState get s => widget.state;
  String get _persona => s.isEmployee ? 'employee' : 'customer';

  String get _storageKey {
    final cleanMob = s.loginMobile.replaceAll(RegExp(r'\D'), '');
    final tail = cleanMob.length > 10 ? cleanMob.substring(cleanMob.length - 10) : cleanMob;
    return 'veera_ai_chat_v1_${_persona}_${tail.isEmpty ? 'default' : tail}';
  }

  @override
  void initState() {
    super.initState();
    _loadHistory();
  }

  @override
  void dispose() {
    _inputCtrl.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadHistory() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_storageKey);
      if (raw == null || raw.isEmpty) return;
      final list = jsonDecode(raw);
      if (list is! List) return;
      final loaded = <_VeeraMessage>[];
      for (final item in list.whereType<Map>()) {
        final msg = _VeeraMessage.fromJson(item.cast<String, dynamic>(), _persona);
        if (msg != null) loaded.add(msg);
      }
      if (mounted) setState(() => _messages = loaded);
    } catch (_) {}
  }

  Future<void> _saveHistory() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final trimmed = _messages.length > 40 ? _messages.sublist(_messages.length - 40) : _messages;
      await prefs.setString(_storageKey, jsonEncode(trimmed.map((m) => m.toJson()).toList()));
    } catch (_) {}
  }

  Map<String, dynamic> _buildRoleContext() {
    // Strictly send ONLY the active persona's context — never mix Customer & Employee!
    if (_persona == 'employee') {
      final online = s.fleet.where((p) {
        final st = (p.snap?.plantStatus ?? '').toLowerCase();
        return st == 'online' || (p.snap?.currentKw ?? 0) > 0.02;
      }).length;
      final faults = s.fleet.where((p) {
        final st = (p.snap?.plantStatus ?? '').toLowerCase();
        return st == 'fault' || st == 'alarm' || st == 'error';
      }).length;
      return {
        'employeeName': s.account?.name ?? s.loginMobile,
        'designation': s.account?.designation ?? 'Solar Executive',
        'branch': s.account?.branch ?? '',
        'city': s.site.city,
        'activeLeadsCount': s.emp.leads.length,
        'fleetTotal': s.fleet.length,
        'fleetOnline': online,
        'fleetFaults': faults,
      };
    }
    final active = s.activePlant;
    return {
      'city': s.site.city,
      'stateName': s.site.label,
      'tariffPerKwh': s.site.tariff,
      'recommendedKw': s.site.kwp,
      'plantName': active?.title ?? '',
      'livePowerKw': active?.snap?.currentKw ?? 0,
      'todayGenKwh': active?.snap?.todayKwh ?? 0,
      'plantStatus': active?.snap?.plantStatus ?? 'unconnected',
    };
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollCtrl.hasClients) {
        _scrollCtrl.animateTo(
          _scrollCtrl.position.maxScrollExtent,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
        );
      }
    });
  }

  Future<void> _send(String rawText) async {
    final text = rawText.trim();
    if (text.isEmpty || _sending) return;
    final userMsg = _VeeraMessage(
      id: 'u_${DateTime.now().millisecondsSinceEpoch}',
      role: 'user',
      persona: _persona,
      text: text,
      createdAtIso: DateTime.now().toIso8601String(),
    );
    final priorHistory = _messages.length > 8 ? _messages.sublist(_messages.length - 8) : _messages;
    setState(() {
      _messages = [..._messages, userMsg];
      _inputCtrl.clear();
      _sending = true;
      _error = '';
    });
    await _saveHistory();
    _scrollToBottom();

    final serverUrl = await OrgSyncService.resolveReachableServerUrl(s.prefs.backendUrl);
    final res = await BackendService.sendVeeraChat(
      rawBaseUrl: serverUrl,
      role: _persona,
      ticketHash: s.syncTicketHash,
      mobileNumber: s.loginMobile,
      sessionToken: s.centralSessionToken,
      message: text,
      history: priorHistory
          .where((m) => m.persona == _persona)
          .map((m) => {'role': m.role, 'persona': m.persona, 'text': m.text})
          .toList(),
      context: _buildRoleContext(),
    );

    if (!mounted) return;
    setState(() => _sending = false);

    if (!res.ok) {
      setState(() => _error = res.error);
      return;
    }
    // Double-check response persona matches active login
    if (res.persona != _persona) {
      setState(() => _error = 'Session role changed — please send your question again.');
      return;
    }
    final aiMsg = _VeeraMessage(
      id: 'a_${DateTime.now().millisecondsSinceEpoch}',
      role: 'assistant',
      persona: _persona,
      text: res.reply,
      createdAtIso: DateTime.now().toIso8601String(),
    );
    setState(() => _messages = [..._messages, aiMsg]);
    await _saveHistory();
    _scrollToBottom();
  }

  Future<void> _clearChat() async {
    setState(() {
      _messages = [];
      _error = '';
    });
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_storageKey);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final isEmp = _persona == 'employee';
    final accent = isEmp ? const Color(0xFF4F46E5) : const Color(0xFF0284C7);
    final prompts = isEmp ? _kEmployeePrompts : _kCustomerPrompts;
    final mq = MediaQuery.of(context);
    final bottomInset = mq.viewInsets.bottom;
    final screenH = mq.size.height;
    final availH = (screenH - bottomInset - mq.padding.top - 16).clamp(240.0, screenH * 0.82);

    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: Align(
        alignment: Alignment.bottomCenter,
        heightFactor: 1,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: Container(
            height: availH,
            decoration: BoxDecoration(
          color: C.bg,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          border: Border.all(color: C.line),
        ),
        child: Column(
          children: [
            // Header
            Container(
              padding: const EdgeInsets.fromLTRB(16, 12, 10, 12),
              decoration: BoxDecoration(
                color: accent,
                borderRadius: const BorderRadius.vertical(top: Radius.circular(23)),
              ),
              child: Row(
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: Colors.white.withValues(alpha: 0.2),
                    ),
                    child: const Icon(Icons.bolt_rounded, color: Colors.white, size: 22),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Veera AI',
                          style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 15.5),
                        ),
                        Text(
                          isEmp ? 'Employee EPC & O&M Assistant (Isolated)' : 'Customer Solar Guide (Isolated)',
                          style: TextStyle(color: Colors.white.withValues(alpha: 0.85), fontSize: 11.5),
                        ),
                      ],
                    ),
                  ),
                  if (_messages.isNotEmpty)
                    IconButton(
                      tooltip: 'Clear chat',
                      onPressed: _clearChat,
                      icon: const Icon(Icons.delete_outline, color: Colors.white),
                    ),
                  IconButton(
                    tooltip: 'Close',
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close, color: Colors.white),
                  ),
                ],
              ),
            ),

            // Messages
            Expanded(
              child: ListView(
                controller: _scrollCtrl,
                padding: const EdgeInsets.fromLTRB(14, 14, 14, 12),
                children: [
                  if (_messages.isEmpty) ...[
                    Text(
                      isEmp
                          ? 'Ask Veera for lead follow-ups, DISCOM document checklists, inverter fault triage, or ROI pitches.'
                          : 'Ask Veera about your electricity bill, PM Surya Ghar subsidy, inverter output, or panel care.',
                      style: TextStyle(color: C.mute, fontSize: 13),
                    ),
                    const SizedBox(height: 10),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: OutlinedButton.icon(
                        onPressed: () async {
                          final url = await OrgSyncService.resolveReachableServerUrl(s.prefs.backendUrl);
                          if (url.isEmpty) {
                            if (mounted) setState(() => _error = 'Connect your server URL in Settings to play Veera voice greeting.');
                            return;
                          }
                          final uri = Uri.parse('${BackendService.cleanBaseUrl(url)}/api/veera/intro-audio');
                          await launchUrl(uri, mode: LaunchMode.externalApplication);
                        },
                        icon: const Icon(Icons.volume_up_outlined, size: 17),
                        label: const Text('Hear Veera Voice Greeting'),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final p in prompts)
                          ActionChip(
                            label: Text(p, style: const TextStyle(fontSize: 12)),
                            onPressed: _sending ? null : () => _send(p),
                          ),
                      ],
                    ),
                  ] else
                    for (final m in _messages)
                      Align(
                        alignment: m.role == 'user' ? Alignment.centerRight : Alignment.centerLeft,
                        child: Container(
                          margin: const EdgeInsets.only(bottom: 10),
                          constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.78),
                          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
                          decoration: BoxDecoration(
                            color: m.role == 'user' ? accent : C.card,
                            borderRadius: BorderRadius.circular(16),
                            border: m.role == 'user' ? null : Border.all(color: C.line),
                          ),
                          child: SelectableText(
                            m.text,
                            style: TextStyle(
                              color: m.role == 'user' ? Colors.white : C.text,
                              fontSize: 13.5,
                              height: 1.4,
                            ),
                          ),
                        ),
                      ),
                  if (_sending)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            ),
                            const SizedBox(width: 8),
                            Text('Veera is thinking…', style: TextStyle(color: C.mute, fontSize: 12.5)),
                          ],
                        ),
                      ),
                    ),
                  if (_error.isNotEmpty)
                    Container(
                      margin: const EdgeInsets.only(top: 6),
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: C.red.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: C.red.withValues(alpha: 0.4)),
                      ),
                      child: Text(_error, style: TextStyle(color: C.red, fontSize: 12)),
                    ),
                ],
              ),
            ),

            // Composer
            Container(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 14),
              decoration: BoxDecoration(
                color: C.card,
                border: Border(top: BorderSide(color: C.line)),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _inputCtrl,
                      textInputAction: TextInputAction.send,
                      onSubmitted: (v) => _send(v),
                      decoration: plainField().copyWith(
                        hintText: isEmp ? 'Ask Veera (Employee mode)…' : 'Ask Veera about your solar…',
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filled(
                    style: IconButton.styleFrom(backgroundColor: accent),
                    onPressed: _sending ? null : () => _send(_inputCtrl.text),
                    icon: const Icon(Icons.send_rounded, color: Colors.white),
                  ),
                ],
              ),
            ),
          ],
        ),
          ),
        ),
      ),
    );
  }
}
