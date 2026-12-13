import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:pdf/pdf.dart';
import 'package:printing/printing.dart';
import '../export/quotation_share.dart';
import 'theme.dart';

/// Opens the universal in-app document preview page before saving or sharing PDF / Word files.
Future<void> openDocumentPreview(
  BuildContext context, {
  required String title,
  required String pdfFilename,
  required Uint8List pdfBytes,
  Uint8List? docxBytes,
  String? docxFilename,
  String? subtitle,
  bool preferWord = false,
}) {
  return Navigator.of(context).push<void>(
    MaterialPageRoute(
      builder: (_) => DocumentPreviewPage(
        title: title,
        subtitle: subtitle,
        pdfFilename: pdfFilename,
        pdfBytes: pdfBytes,
        docxBytes: docxBytes,
        docxFilename: docxFilename,
        preferWord: preferWord,
      ),
    ),
  );
}

class DocumentPreviewPage extends StatefulWidget {
  final String title;
  final String? subtitle;
  final String pdfFilename;
  final Uint8List pdfBytes;
  final Uint8List? docxBytes;
  final String? docxFilename;
  final bool preferWord;

  const DocumentPreviewPage({
    super.key,
    required this.title,
    this.subtitle,
    required this.pdfFilename,
    required this.pdfBytes,
    this.docxBytes,
    this.docxFilename,
    this.preferWord = false,
  });

  @override
  State<DocumentPreviewPage> createState() => _DocumentPreviewPageState();
}

class _DocumentPreviewPageState extends State<DocumentPreviewPage> {
  bool _saving = false;
  String _status = '';

  Future<void> _savePdf() async {
    setState(() {
      _saving = true;
      _status = 'Saving PDF...';
    });
    try {
      final path = await shareSavedPdfBytes(widget.pdfBytes, widget.pdfFilename);
      if (!mounted) return;
      setState(() {
        _saving = false;
        _status = path.isEmpty ? 'PDF ready to save or share.' : 'Saved in Quotations folder.';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _status = 'Could not share PDF: $e';
      });
    }
  }

  Future<void> _saveDocx() async {
    final bytes = widget.docxBytes;
    if (bytes == null) return;
    setState(() {
      _saving = true;
      _status = 'Saving Word (.docx)...';
    });
    try {
      final name = widget.docxFilename ?? widget.pdfFilename.replaceAll('.pdf', '.docx');
      final path = await shareSavedDocxBytes(bytes, name, subject: widget.title);
      if (!mounted) return;
      setState(() {
        _saving = false;
        _status = path.isEmpty ? 'Word file ready to save or share.' : 'Saved in Quotations folder.';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _status = 'Could not share Word file: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final hasWord = widget.docxBytes != null;
    return Scaffold(
      backgroundColor: C.bg,
      appBar: AppBar(
        backgroundColor: C.card,
        surfaceTintColor: Colors.transparent,
        title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(widget.title, style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800), overflow: TextOverflow.ellipsis),
          if (widget.subtitle != null && widget.subtitle!.isNotEmpty)
            Text(widget.subtitle!, style: TextStyle(color: C.mute, fontSize: 11.5), overflow: TextOverflow.ellipsis),
        ]),
        actions: [
          IconButton(
            tooltip: 'Share / Save PDF',
            onPressed: _saving ? null : _savePdf,
            icon: const Icon(Icons.share_outlined),
          ),
        ],
      ),
      body: Column(
        children: [
          if (_status.isNotEmpty)
            Container(
              width: double.infinity,
              color: C.green.withValues(alpha: .12),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Text(_status, style: TextStyle(color: C.green, fontWeight: FontWeight.w700, fontSize: 12.5)),
            ),
          Expanded(
            child: PdfPreview(
              build: (PdfPageFormat _) async => widget.pdfBytes,
              canChangeOrientation: false,
              canChangePageFormat: false,
              canDebug: false,
              allowPrinting: true,
              allowSharing: true,
              pdfFileName: widget.pdfFilename,
              initialPageFormat: PdfPageFormat.a4,
            ),
          ),
          SafeArea(
            top: false,
            child: Container(
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
              decoration: BoxDecoration(
                color: C.card,
                border: Border(top: BorderSide(color: C.line)),
              ),
              child: Row(children: [
                Expanded(
                  child: FilledButton.icon(
                    onPressed: _saving ? null : _savePdf,
                    icon: const Icon(Icons.picture_as_pdf_outlined, size: 19),
                    label: const Text('Save / Share PDF', style: TextStyle(fontWeight: FontWeight.w800)),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(48),
                      backgroundColor: widget.preferWord ? C.blue : C.orange,
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                    ),
                  ),
                ),
                if (hasWord) ...[
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: _saving ? null : _saveDocx,
                      icon: const Icon(Icons.article_outlined, size: 19),
                      label: const Text('Save / Share Word', style: TextStyle(fontWeight: FontWeight.w800)),
                      style: FilledButton.styleFrom(
                        minimumSize: const Size.fromHeight(48),
                        backgroundColor: widget.preferWord ? C.orange : C.blue,
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                      ),
                    ),
                  ),
                ],
              ]),
            ),
          ),
        ],
      ),
    );
  }
}
