import 'dart:typed_data';
import 'dart:ui';

import 'package:pdfrx/pdfrx.dart' as pdf;

import 'recipe_pdf_reading_order.dart';

/// Reads actual PDF text and its coordinates, without sending the PDF off-device.
class RecipePdfTextLayer {
  static Future<List<String>?> tryRead(Uint8List bytes) async {
    try {
      await pdf.pdfrxFlutterInitialize(dismissPdfiumWasmWarnings: true);
      final document = await pdf.PdfDocument.openData(bytes);
      try {
        if (document.pages.length > 20) {
          throw const FormatException('PDF exceeds page limit');
        }
        final pages = <String>[];
        var length = 0;
        for (final page in document.pages) {
          final data = await page.loadText();
          // Image-only pages and sparse text layers use the existing raster OCR.
          if (data == null ||
              RegExp(r'[A-Za-z]').allMatches(data.fullText).take(30).length < 30) {
            return null;
          }
          if (data.fullText.length > 100000) {
            throw const FormatException('Text exceeds limit');
          }
          final text = arrange(data.fullText, data.charRects, page.height);
          length += text.length + 1;
          if (length > 100000) throw const FormatException('Text exceeds limit');
          pages.add(text);
        }
        return pages.isEmpty ? null : pages;
      } finally {
        await document.dispose();
      }
    } on FormatException {
      rethrow;
    } catch (_) {
      // Some PDFs have damaged/missing text maps, but can still be rasterized.
      return null;
    }
  }

  static String arrange(String raw, List<pdf.PdfRect> boxes, double pageHeight) {
    if (boxes.length != raw.length) return raw;
    final words = <RecipeOcrWord>[];
    for (final match in RegExp(r'\S+').allMatches(raw)) {
      pdf.PdfRect? bounds;
      for (var i = match.start; i < match.end; i++) {
        final box = boxes[i];
        if (box.isNotEmpty) bounds = bounds?.merge(box) ?? box;
      }
      if (bounds != null) {
        words.add(RecipeOcrWord(match.group(0)!,
            Rect.fromLTRB(bounds.left, pageHeight - bounds.top,
                bounds.right, pageHeight - bounds.bottom)));
      }
    }
    return RecipePdfReadingOrder.arrange(raw, words);
  }
}
