import 'dart:typed_data';

/// Kleiner PDF-Schreiber für reinen Text (A4, Helvetica). Kein fremdes Paket, nichts wird geladen.
/// Reicht für den Arztbericht: Überschrift, Zeilen, Seitenumbruch, Seitenzahl.

const _pageWidth = 595.0;
const _pageHeight = 842.0;
const _margin = 56.0;
const _size = 11.0;
const _leading = 15.0;
const _titleSize = 16.0;

/// Zeichen außerhalb von Latin-1, die es in WinAnsi gibt.
const _winAnsi = {0x20AC: 0x80, 0x201A: 0x82, 0x201E: 0x84, 0x2026: 0x85, 0x2018: 0x91, 0x2019: 0x92, 0x201C: 0x93, 0x201D: 0x94, 0x2022: 0x95, 0x2013: 0x96, 0x2014: 0x97};

List<int> _encode(String text) => [
      for (final r in text.runes)
        if (r >= 0x20 && r <= 0x7E || r >= 0xA0 && r <= 0xFF) r else _winAnsi[r] ?? 0x3F,
    ];

String _literal(String text) {
  final b = StringBuffer('(');
  for (final c in _encode(text)) {
    if (c == 0x28 || c == 0x29 || c == 0x5C) {
      b.write('\\${String.fromCharCode(c)}');
    } else if (c < 0x80) {
      b.writeCharCode(c);
    } else {
      b.write('\\${c.toRadixString(8).padLeft(3, '0')}');
    }
  }
  b.write(')');
  return b.toString();
}

/// Bricht lange Zeilen an Wortgrenzen um. Helvetica 11 pt: im Mittel gut 5,5 pt je Zeichen.
List<String> wrapLines(String text, {int width = 86}) {
  final out = <String>[];
  for (final raw in text.split('\n')) {
    var line = raw.trimRight();
    final indent = line.length - line.trimLeft().length;
    while (line.length > width) {
      var cut = line.lastIndexOf(' ', width);
      if (cut <= indent) cut = width;
      out.add(line.substring(0, cut).trimRight());
      line = '${' ' * indent}${line.substring(cut).trimLeft()}';
    }
    out.add(line);
  }
  return out;
}

Uint8List buildPdf({required String title, required String text, String footer = ''}) {
  final lines = wrapLines(text);
  final perPage = ((_pageHeight - 2 * _margin - 40) / _leading).floor();
  final pages = <List<String>>[];
  for (var i = 0; i < lines.length; i += perPage) {
    pages.add(lines.sublist(i, i + perPage > lines.length ? lines.length : i + perPage));
  }
  if (pages.isEmpty) pages.add(const []);

  final out = BytesBuilder();
  final offsets = <int>[];
  void write(String s) => out.add(s.codeUnits);
  void object(String body) {
    offsets.add(out.length);
    write('${offsets.length} 0 obj\n$body\nendobj\n');
  }

  write('%PDF-1.4\n');
  // 1 Katalog, 2 Seitenbaum, 3 Schrift, 4 Schrift fett, danach je Seite: Seite und Inhalt
  final kids = [for (var i = 0; i < pages.length; i++) '${5 + i * 2} 0 R'].join(' ');
  object('<< /Type /Catalog /Pages 2 0 R >>');
  object('<< /Type /Pages /Kids [$kids] /Count ${pages.length} >>');
  object('<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>');
  object('<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica-Bold /Encoding /WinAnsiEncoding >>');
  for (var p = 0; p < pages.length; p++) {
    final c = StringBuffer('BT\n');
    var y = _pageHeight - _margin;
    if (p == 0) {
      c.write('/F2 $_titleSize Tf\n1 0 0 1 $_margin $y Tm\n${_literal(title)} Tj\n');
    }
    y -= 30;
    c.write('/F1 $_size Tf\n$_leading TL\n1 0 0 1 $_margin $y Tm\n');
    for (final line in pages[p]) {
      c.write('${_literal(line)} Tj\nT*\n');
    }
    final foot = [if (footer.isNotEmpty) footer, 'Seite ${p + 1} von ${pages.length}'].join('   ');
    c.write('/F1 9 Tf\n1 0 0 1 $_margin ${_margin - 20} Tm\n${_literal(foot)} Tj\nET');
    final stream = c.toString();
    object('<< /Type /Page /Parent 2 0 R /MediaBox [0 0 $_pageWidth $_pageHeight] /Resources << /Font << /F1 3 0 R /F2 4 0 R >> >> /Contents ${6 + p * 2} 0 R >>');
    object('<< /Length ${stream.length} >>\nstream\n$stream\nendstream');
  }
  final xref = out.length;
  write('xref\n0 ${offsets.length + 1}\n0000000000 65535 f \n');
  for (final o in offsets) {
    write('${o.toString().padLeft(10, '0')} 00000 n \n');
  }
  write('trailer\n<< /Size ${offsets.length + 1} /Root 1 0 R >>\nstartxref\n$xref\n%%EOF\n');
  return out.toBytes();
}
