// Reads the text of a PDF on the phone (nothing is uploaded anywhere).
// This is the only file that depends on the pdfrx package.

import 'dart:typed_data';

import 'package:pdfrx/pdfrx.dart';

/// Thrown when the PDF is password-protected and no / a wrong password was given.
class PdfPasswordRequired implements Exception {
  const PdfPasswordRequired();
}

/// Returns the text of every page as lines, top to bottom.
Future<List<String>> extractPdfLines(Uint8List bytes, {String? password}) async {
  PdfDocument doc;
  try {
    doc = await PdfDocument.openData(
      bytes,
      passwordProvider: () => password,
    );
  } on PdfPasswordException {
    throw const PdfPasswordRequired();
  }
  try {
    final lines = <String>[];
    for (final page in doc.pages) {
      final text = await page.loadText();
      final full = text?.fullText ?? '';
      lines.addAll(full.split(RegExp(r'\r?\n')));
    }
    return lines;
  } finally {
    await doc.dispose();
  }
}
