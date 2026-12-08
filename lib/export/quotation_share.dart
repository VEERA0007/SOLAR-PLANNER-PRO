import 'dart:io' show File, Directory;
import 'dart:typed_data';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart' show rootBundle;
import 'package:path_provider/path_provider.dart';
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';
import '../core/quotation.dart';
import 'quotation_docx.dart';
import 'quotation_pdf.dart';

const _docxMime = 'application/vnd.openxmlformats-officedocument.wordprocessingml.document';

Future<({Uint8List header, Uint8List footer})> loadLetterhead() async {
  final h = (await rootBundle.load('assets/images/gensolar-lh-header.png')).buffer.asUint8List();
  final f = (await rootBundle.load('assets/images/gensolar-lh-footer.png')).buffer.asUint8List();
  return (header: h, footer: f);
}

Future<Uint8List> quotationPdfBytes(Quotation q) async {
  final lh = await loadLetterhead();
  return buildQuotationPdf(q, header: lh.header, footer: lh.footer);
}

Future<Uint8List> quotationDocxBytes(Quotation q) async {
  final lh = await loadLetterhead();
  return buildQuotationDocx(q, header: lh.header, footer: lh.footer);
}

/// Keeps a copy in the app's Quotations folder (phones only) and returns the path, or '' on the web.
Future<String> _keep(String name, Uint8List bytes) async {
  if (kIsWeb) return '';
  try {
    final base = await getApplicationDocumentsDirectory();
    final dir = Directory('${base.path}/Quotations');
    if (!dir.existsSync()) dir.createSync(recursive: true);
    final f = File('${dir.path}/$name');
    await f.writeAsBytes(bytes, flush: true);
    return f.path;
  } catch (_) {
    return '';
  }
}

/// Builds the PDF, keeps a copy, and opens the share / save sheet. Returns the saved path.
Future<String> downloadQuotationPdf(Quotation q) async {
  final bytes = await quotationPdfBytes(q);
  final name = '${q.fileBase}.pdf';
  final saved = await _keep(name, bytes);
  await Printing.sharePdf(bytes: bytes, filename: name);
  return saved;
}

/// Builds the Word file, keeps a copy, and opens the share / save sheet. Returns the saved path.
Future<String> downloadQuotationDocx(Quotation q) async {
  final bytes = await quotationDocxBytes(q);
  final name = '${q.fileBase}.docx';
  final saved = await _keep(name, bytes);
  final file = saved.isNotEmpty ? XFile(saved, mimeType: _docxMime, name: name) : XFile.fromData(bytes, mimeType: _docxMime, name: name);
  await Share.shareXFiles([file], subject: '${q.title} - Gensolar quotation', text: 'Gensolar quotation ${q.i.quoteNumber}');
  return saved;
}
