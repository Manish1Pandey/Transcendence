import 'package:material_ui/material_ui.dart';

import '../theme/theme.dart';
import '../theme/tokens.dart';

/// Shows the markdown Transcendence writes: headings, paragraphs, bullet lists, tables, and `code`, **bold**, *italic*.
/// Not a general markdown renderer; it covers exactly what the generated documents use.
class DsMarkdown extends StatelessWidget {
  const DsMarkdown(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) {
    final p = DsTheme.of(context).p;
    final t = Theme.of(context).textTheme;
    final mono = TextStyle(fontFamily: DsFont.mono, fontSize: 12, color: p.text, backgroundColor: p.border.withValues(alpha: 0.4));
    final base = (t.bodyMedium ?? const TextStyle()).copyWith(color: p.text);
    final out = <Widget>[];
    final lines = text.split('\n');
    var i = 0;
    final para = StringBuffer();
    void flush() {
      if (para.isEmpty) return;
      out.add(Padding(padding: const EdgeInsets.only(bottom: DsSpace.x2), child: SelectableText.rich(TextSpan(children: _inline(para.toString().trim(), base, mono)))));
      para.clear();
    }

    while (i < lines.length) {
      final l = lines[i];
      if (l.startsWith('#')) {
        flush();
        final lvl = l.codeUnits.takeWhile((c) => c == 0x23).length.clamp(1, 6);
        final style = switch (lvl) { 1 => t.headlineSmall, 2 => t.titleLarge, 3 => t.titleMedium, _ => t.titleSmall };
        out.add(Padding(padding: EdgeInsets.only(top: lvl <= 2 ? DsSpace.x4 : DsSpace.x3, bottom: DsSpace.x2), child: SelectableText.rich(TextSpan(children: _inline(l.substring(lvl).trim(), (style ?? base).copyWith(color: p.text), mono)))));
      } else if (l.startsWith('- ')) {
        flush();
        out.add(Padding(padding: const EdgeInsets.only(left: DsSpace.x3, bottom: 2), child: SelectableText.rich(TextSpan(children: [TextSpan(text: '•  ', style: base), ..._inline(l.substring(2), base, mono)]))));
      } else if (l.startsWith('|')) {
        flush();
        final rows = <List<String>>[];
        while (i < lines.length && lines[i].startsWith('|')) {
          rows.add(_cells(lines[i]));
          i++;
        }
        out.add(_table(rows, base, mono, p.border));
        continue;
      } else if (l.trim().isEmpty) {
        flush();
      } else {
        if (para.isNotEmpty) para.write(' ');
        para.write(l.trim());
      }
      i++;
    }
    flush();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: out);
  }

  static List<String> _cells(String row) {
    final r = row.trim().replaceFirst(RegExp(r'^\|'), '').replaceFirst(RegExp(r'\|$'), '');
    final cells = <String>[];
    final cur = StringBuffer();
    for (var k = 0; k < r.length; k++) {
      if (r[k] == r'\' && k + 1 < r.length && r[k + 1] == '|') {
        cur.write('|');
        k++;
      } else if (r[k] == '|') {
        cells.add(cur.toString().trim());
        cur.clear();
      } else {
        cur.write(r[k]);
      }
    }
    cells.add(cur.toString().trim());
    return cells;
  }

  Widget _table(List<List<String>> rows, TextStyle base, TextStyle mono, Color border) {
    // Row 1 is the separator line.
    final data = [rows.first, ...rows.skip(2)];
    final width = rows.first.length;
    return Padding(
      padding: const EdgeInsets.only(bottom: DsSpace.x3),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Table(
          defaultColumnWidth: const IntrinsicColumnWidth(),
          border: TableBorder.all(color: border),
          children: [
            for (var r = 0; r < data.length; r++)
              TableRow(children: [
                for (var c = 0; c < width; c++)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    child: SelectableText.rich(TextSpan(children: _inline(c < data[r].length ? data[r][c] : '', r == 0 ? base.copyWith(fontWeight: FontWeight.w700) : base, mono))),
                  ),
              ]),
          ],
        ),
      ),
    );
  }

  static List<InlineSpan> _inline(String s, TextStyle base, TextStyle mono) {
    final spans = <InlineSpan>[];
    final buf = StringBuffer();
    var code = false, bold = false, ital = false;
    void put() {
      if (buf.isEmpty) return;
      spans.add(TextSpan(text: buf.toString(), style: code ? mono : base.copyWith(fontWeight: bold ? FontWeight.w700 : null, fontStyle: ital ? FontStyle.italic : null)));
      buf.clear();
    }

    for (var k = 0; k < s.length; k++) {
      final ch = s[k];
      if (ch == '`') {
        put();
        code = !code;
      } else if (!code && ch == '*' && k + 1 < s.length && s[k + 1] == '*') {
        put();
        bold = !bold;
        k++;
      } else if (!code && ch == '*') {
        put();
        ital = !ital;
      } else {
        buf.write(ch);
      }
    }
    put();
    return spans;
  }
}
