import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:flutter/services.dart';
import '../core/accounts.dart';
import '../core/calc.dart';
import '../core/emp_data.dart';
import '../core/quotation.dart';
import '../core/store.dart';
import '../export/quotation_share.dart';
import 'doc_preview_page.dart';
import 'theme.dart';
import 'widgets.dart';

/// The one download window used by Quick Estimator, Give a Quotation and the Estimator tab.
/// It always builds the same PDF and Word file from the same [QuotationInput].
Future<void> showQuotationSheet(BuildContext context, AppState s, QuotationInput input) {
  return Navigator.of(context).push<void>(
    MaterialPageRoute(builder: (_) => _QuotationSheet(state: s, input: input.copy())),
  );
}

/// Fills in who prepared the quotation from the signed-in employee.
QuotationInput withPreparedBy(AppState s, QuotationInput q) {
  final a = s.account;
  if (a != null && a.role == UserRole.employee) {
    if (q.preparedBy.isEmpty) q.preparedBy = a.name.isNotEmpty ? a.name : a.designation;
    if (q.preparedByRole.isEmpty && a.name.isNotEmpty) q.preparedByRole = a.designation;
    if (q.preparedByMobile.isEmpty) {
      q.preparedByMobile = a.mobile.isNotEmpty ? a.mobile : s.loginMobile;
    }
  } else if (q.preparedByMobile.isEmpty && s.loginMobile.isNotEmpty) {
    q.preparedByMobile = s.loginMobile;
  }
  return q;
}

class _QuotationSheet extends StatefulWidget {
  final AppState state;
  final QuotationInput input;
  const _QuotationSheet({required this.state, required this.input});
  @override
  State<_QuotationSheet> createState() => _QuotationSheetState();
}

class _QuotationSheetState extends State<_QuotationSheet> {
  late final QuotationInput q;
  late final TextEditingController name, mobile, place, title;
  bool busy = false;
  String msg = '';
  bool msgErr = false;

  AppState get s => widget.state;

  @override
  void initState() {
    super.initState();
    q = withPreparedBy(s, widget.input);
    if (q.dateLabel.isEmpty) {
      final d = DateTime.now();
      q.dateLabel = '${d.day.toString().padLeft(2, '0')} ${kMonthShort[d.month - 1]} ${d.year}';
    }
    name = TextEditingController(text: q.customerName);
    mobile = TextEditingController(text: q.customerMobile);
    place = TextEditingController(text: q.sitePlace);
    title = TextEditingController(text: q.plantTitle);
    if (!q.quickProposal && q.siteAfterB64.isEmpty && s.lastRoofMapB64.isNotEmpty) {
      q.siteAfterB64 = s.lastRoofMapB64;
    }
    if (q.plantTitle.isEmpty) {
      final cn = q.customerName.trim();
      title.text = cn.isNotEmpty ? '${cn.toUpperCase()} SOLAR POWER PLANT' : 'ROOFTOP SOLAR POWER PLANT';
    }
  }

  @override
  void dispose() {
    for (final c in [name, mobile, place, title]) {
      c.dispose();
    }
    super.dispose();
  }

  void _readFields() {
    q.customerName = name.text.trim();
    q.customerMobile = onlyDigits(mobile.text).length >= 10 ? normalizeMobile(mobile.text) : mobile.text.trim();
    q.sitePlace = place.text.trim();
    q.plantTitle = title.text.trim();
  }

  bool _check() {
    _readFields();
    if (q.customerName.isEmpty) {
      setState(() {
        msg = 'Enter the customer name.';
        msgErr = true;
      });
      return false;
    }
    if (q.customerMobile.isNotEmpty && normalizeMobile(q.customerMobile).length != 10) {
      setState(() {
        msg = 'The mobile number should have 10 digits.';
        msgErr = true;
      });
      return false;
    }
    if (q.sitePlace.isEmpty) {
      setState(() {
        msg = 'Enter the site place. It is printed at the top of every page.';
        msgErr = true;
      });
      return false;
    }
    return true;
  }

  Future<void> _go(bool word) async {
    if (!_check()) return;
    if (q.quoteNumber.isEmpty) q.quoteNumber = s.emp.nextQuoteNumber();
    final quote = Quotation.build(q);
    setState(() {
      busy = true;
      msg = word ? 'Preparing the Word file...' : 'Preparing the PDF...';
      msgErr = false;
    });
    try {
      final pdfBytes = await quotationPdfBytes(quote);
      final docxBytes = await quotationDocxBytes(quote);
      s.emp.addQuote(QuoteRec(
        id: q.quoteNumber,
        number: q.quoteNumber,
        title: quote.title,
        customer: q.customerName,
        mobile: q.customerMobile,
        place: q.sitePlace,
        kwp: quote.capacityKwp,
        net: quote.netPayable,
        createdMs: DateTime.now().millisecondsSinceEpoch,
        data: q.toJson(),
      ));
      if (!mounted) return;
      setState(() {
        busy = false;
        msgErr = false;
        msg = 'Preview opened. Tap Save / Share inside preview to export.';
      });
      await openDocumentPreview(
        context,
        title: quote.title,
        subtitle: q.quickProposal ? '${q.quoteNumber}  |  5-Page Gensolar Proposal' : '${q.quoteNumber}  |  7-Page Gensolar DPR',
        pdfFilename: '${quote.fileBase}.pdf',
        pdfBytes: pdfBytes,
        docxBytes: docxBytes,
        docxFilename: '${quote.fileBase}.docx',
        preferWord: word,
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        busy = false;
        msgErr = true;
        msg = 'Could not create the file: $e';
      });
    }
  }

  Future<void> _pickSitePhoto(bool isBefore) async {
    try {
      final picked = await ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: 1200, imageQuality: 82);
      if (picked == null) return;
      final bytes = await picked.readAsBytes();
      if (!mounted) return;
      setState(() {
        if (isBefore) {
          q.siteBeforeB64 = base64Encode(bytes);
        } else {
          q.siteAfterB64 = base64Encode(bytes);
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        msg = 'Could not load gallery photo: $e';
        msgErr = true;
      });
    }
  }

  Widget _siteImageTile(String label, String b64, bool isBefore) {
    final hasImg = b64.isNotEmpty;
    return Expanded(
      child: Container(
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: C.card,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: C.line),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: C.mute)),
            const SizedBox(height: 6),
            Container(
              height: 76,
              decoration: BoxDecoration(
                color: C.bg,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: C.line),
              ),
              clipBehavior: Clip.antiAlias,
              child: hasImg
                  ? Stack(
                      fit: StackFit.expand,
                      children: [
                        Image.memory(base64Decode(b64), fit: BoxFit.contain),
                        Positioned(
                          top: 4,
                          right: 4,
                          child: InkWell(
                            onTap: () => setState(() {
                              if (isBefore) {
                                q.siteBeforeB64 = '';
                              } else {
                                q.siteAfterB64 = '';
                              }
                            }),
                            child: Container(
                              padding: const EdgeInsets.all(3),
                              decoration: const BoxDecoration(color: Colors.black54, shape: BoxShape.circle),
                              child: const Icon(Icons.close, size: 13, color: Colors.white),
                            ),
                          ),
                        ),
                      ],
                    )
                  : Center(child: Text('Optional', style: TextStyle(fontSize: 11, color: C.mute))),
            ),
            const SizedBox(height: 6),
            OutlinedButton.icon(
              onPressed: () => _pickSitePhoto(isBefore),
              icon: const Icon(Icons.photo_library_outlined, size: 15),
              label: Text(hasImg ? 'Change' : 'Gallery', style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size.fromHeight(34),
                padding: const EdgeInsets.symmetric(horizontal: 6),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _row(String k, String v, {bool bold = false, Color? color}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(children: [
          Expanded(child: Text(k, style: TextStyle(color: C.mute, fontWeight: FontWeight.w600, fontSize: 13))),
          Text(v, style: TextStyle(fontWeight: bold ? FontWeight.w800 : FontWeight.w700, fontSize: 13.5, color: color)),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    final quote = Quotation.build(q);
    return Scaffold(
      backgroundColor: C.bg,
      appBar: AppBar(
        backgroundColor: C.card,
        surfaceTintColor: Colors.transparent,
        title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Download Quotation', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
          Text(q.quoteNumber.isEmpty ? 'Number is given when you download' : q.quoteNumber, style: TextStyle(color: C.mute, fontSize: 12)),
        ]),
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(18, 14, 18, 28),
              children: [
          const FieldLabel('Customer name', icon: Icons.person_outline),
          TextField(controller: name, textCapitalization: TextCapitalization.words, decoration: plainField(), onChanged: (_) => setState(() {})),
          const FieldLabel('Mobile number', icon: Icons.phone_outlined),
          TextField(
            controller: mobile,
            keyboardType: TextInputType.phone,
            inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9+ ]')), LengthLimitingTextInputFormatter(14)],
            decoration: plainField(),
          ),
          const FieldLabel('Site place', icon: Icons.location_on_outlined),
          TextField(controller: place, textCapitalization: TextCapitalization.words, decoration: plainField().copyWith(hintText: 'Area, city'), onChanged: (_) => setState(() {})),
          const FieldLabel('Plant title', icon: Icons.solar_power_outlined),
          TextField(controller: title, decoration: plainField(), onChanged: (_) => setState(() {})),
          if (!q.quickProposal) ...[
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: C.card2, borderRadius: BorderRadius.circular(18), border: Border.all(color: C.line)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.photo_library_outlined, size: 16),
                      const SizedBox(width: 6),
                      const Expanded(
                        child: Text('Plant / Site Images (Page 7)', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800)),
                      ),
                      if (s.lastRoofMapB64.isNotEmpty)
                        TextButton.icon(
                          onPressed: () => setState(() => q.siteAfterB64 = s.lastRoofMapB64),
                          icon: const Icon(Icons.map_outlined, size: 14),
                          label: const Text('Use Roof Map', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
                          style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(children: [
                    _siteImageTile('Before (Site / Roof)', q.siteBeforeB64, true),
                    const SizedBox(width: 8),
                    _siteImageTile('After (Plant / Map)', q.siteAfterB64, false),
                  ]),
                ],
              ),
            ),
          ],
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(color: C.card2, borderRadius: BorderRadius.circular(18), border: Border.all(color: C.line)),
            child: Column(children: [
              _row('System size', '${math.max(1, quote.capacityKwp.round())} kW (${q.panelCount} x ${q.panelWp} Wp)'),
              _row('Gross cost (incl. GST)', inr(quote.grossCost)),
              _row('PM Surya Ghar subsidy', quote.subsidy > 0 ? '- ${inr(quote.subsidy)}' : 'Not applicable', color: quote.subsidy > 0 ? C.green : null),
              _row('Net payable', inr(quote.netPayable), bold: true, color: C.orange),
              _row('Generation per year', '${groupIndian(quote.annualGen)} kWh'),
              _row('Payback', quote.payback == null ? '-' : '${fmt1(quote.payback!)} years'),
            ]),
          ),
          if (msg.isNotEmpty)
            Container(
              margin: const EdgeInsets.only(top: 12),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: (msgErr ? C.red : C.green).withValues(alpha: .1),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: (msgErr ? C.red : C.green).withValues(alpha: .45)),
              ),
              child: Text(msg, style: TextStyle(color: msgErr ? C.red : C.green, fontSize: 13, fontWeight: FontWeight.w600)),
            ),
          const SizedBox(height: 14),
          Row(children: [
            Expanded(
              child: FilledButton.icon(
                onPressed: busy ? null : () => _go(false),
                icon: busy ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2.2, color: Colors.white)) : const Icon(Icons.picture_as_pdf_outlined, size: 20),
                label: const Text('PDF', style: TextStyle(fontWeight: FontWeight.w800)),
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52), backgroundColor: C.orange, foregroundColor: Colors.white, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18))),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: FilledButton.icon(
                onPressed: busy ? null : () => _go(true),
                icon: const Icon(Icons.article_outlined, size: 20),
                label: const Text('Word (.docx)', style: TextStyle(fontWeight: FontWeight.w800)),
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52), backgroundColor: C.blue, foregroundColor: Colors.white, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18))),
              ),
            ),
          ]),
          const SizedBox(height: 8),
          Text(q.quickProposal ? '5-page Gensolar Proposal with in-app preview. PDF and Word carry the same numbers.' : '7-page Gensolar DPR with in-app preview. PDF and Word carry the same numbers.', textAlign: TextAlign.center, style: TextStyle(color: C.mute, fontSize: 11.5)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
