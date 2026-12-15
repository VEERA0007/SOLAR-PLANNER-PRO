import 'dart:io';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';
import '../core/quotation.dart';
import 'quotation_docx.dart';
import 'quotation_pdf.dart';

const _docxMime = 'application/vnd.openxmlformats-officedocument.wordprocessingml.document';

Future<Uint8List?> _tryAsset(String path) async {
  try {
    return (await rootBundle.load(path)).buffer.asUint8List();
  } catch (_) {
    return null;
  }
}

/// Loads the bundled Gensolar letterhead and visual assets once per build.
Future<({Uint8List header, Uint8List footer, Uint8List? coverBg, Uint8List? stepsImg, Uint8List? paymentTermsImg, Uint8List? stampImg})>
    loadLetterhead() async {
  final h = (await rootBundle.load('assets/images/gensolar-lh-header.png')).buffer.asUint8List();
  final f = (await rootBundle.load('assets/images/gensolar-lh-footer.png')).buffer.asUint8List();
  final cover = await _tryAsset('assets/images/gensolar-cover-bg.jpg');
  final steps = await _tryAsset('assets/images/gensolar-steps.jpg');
  final pay = await _tryAsset('assets/images/gensolar-payment-terms.jpg');
  final stamp = await _tryAsset('assets/images/gensolar-stamp.png');
  return (header: h, footer: f, coverBg: cover, stepsImg: steps, paymentTermsImg: pay, stampImg: stamp);
}

Future<Uint8List> quotationPdfBytes(Quotation q) async {
  final lh = await loadLetterhead();
  return buildQuotationPdf(
    q,
    header: lh.header,
    footer: lh.footer,
    coverBg: lh.coverBg,
    stepsImg: lh.stepsImg,
    paymentTermsImg: lh.paymentTermsImg,
    stampImg: lh.stampImg,
  );
}

Future<Uint8List> quotationDocxBytes(Quotation q) async {
  final lh = await loadLetterhead();
  return buildQuotationDocx(q, header: lh.header, footer: lh.footer);
}

/// Keeps a copy in the app's Quotations folder (phones/desktop) and returns the path, or '' on the web.
Future<String> keepQuotationFile(String name, Uint8List bytes) async {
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

/// Saves and shares already-built PDF bytes.
Future<String> shareSavedPdfBytes(Uint8List bytes, String filename) async {
  final saved = await keepQuotationFile(filename, bytes);
  try {
    await Printing.sharePdf(bytes: bytes, filename: filename);
  } catch (_) {
    if (!kIsWeb && saved.isNotEmpty) {
      await OpenFilex.open(saved);
    }
  }
  return saved;
}

/// Saves and shares already-built Word (.docx) bytes.
Future<String> shareSavedDocxBytes(Uint8List bytes, String filename, {String subject = 'Gensolar Quotation'}) async {
  final saved = await keepQuotationFile(filename, bytes);
  try {
    final file = saved.isNotEmpty
        ? XFile(saved, mimeType: _docxMime, name: filename)
        : XFile.fromData(bytes, mimeType: _docxMime, name: filename);
    await Share.shareXFiles([file], subject: subject, text: subject);
  } catch (_) {
    if (!kIsWeb && saved.isNotEmpty) {
      await OpenFilex.open(saved);
    }
  }
  return saved;
}

/// Builds the PDF, keeps a copy, and opens the share / save sheet. Returns the saved path.
Future<String> downloadQuotationPdf(Quotation q) async {
  final bytes = await quotationPdfBytes(q);
  return shareSavedPdfBytes(bytes, '${q.fileBase}.pdf');
}

/// Builds the Word file, keeps a copy, and opens the share / save sheet. Returns the saved path.
Future<String> downloadQuotationDocx(Quotation q) async {
  final bytes = await quotationDocxBytes(q);
  return shareSavedDocxBytes(bytes, '${q.fileBase}.docx', subject: '${q.title} - Gensolar Quotation');
}
