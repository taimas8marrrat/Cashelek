import 'dart:typed_data';

import 'package:pdfrx/pdfrx.dart';

import 'pdf_layout.dart';

/// Reads a PDF file and returns its text as layout-style lines
/// (see [rebuildLayoutLines]). Scanned PDFs without a text layer give
/// no lines.
abstract class PdfTextExtractor {
  Future<List<String>> extractLines(Uint8List bytes);
}

class PdfrxTextExtractor implements PdfTextExtractor {
  const PdfrxTextExtractor();

  static bool _ready = false;

  @override
  Future<List<String>> extractLines(Uint8List bytes) async {
    if (!_ready) {
      await pdfrxFlutterInitialize();
      _ready = true;
    }
    final document = await PdfDocument.openData(bytes);
    try {
      final pages = <List<LayoutChar>>[];
      for (final page in document.pages) {
        final text = await page.loadText();
        if (text == null) {
          continue;
        }
        final chars = <LayoutChar>[];
        final full = text.fullText;
        final rects = text.charRects;
        if (full.length != rects.length) {
          throw StateError('Text and character boxes do not match');
        }
        for (var i = 0; i < full.length; i++) {
          final r = rects[i];
          chars.add(LayoutChar(full[i], r.left, r.right, -r.top, r.top - r.bottom));
        }
        pages.add(chars);
      }
      return rebuildLayoutLines(pages);
    } finally {
      await document.dispose();
    }
  }
}
