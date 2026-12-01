import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

/// One worksheet. Cells are `num` (written as real numbers, so Excel can sum them),
/// `String`, or null (empty). [moneyColumns] get a `#,##0` number format.
class XlsxSheet {
  XlsxSheet({
    required this.name,
    required this.headers,
    required this.rows,
    this.footers = const [],
    this.title,
    this.widths = const [],
    this.moneyColumns = const {},
    this.rightToLeft = true,
  });

  final String name;
  final String? title; // bold first line above the table
  final List<String> headers;
  final List<List<Object?>> rows;
  final List<List<Object?>> footers; // bold totals rows
  final List<double> widths; // column widths in characters
  final Set<int> moneyColumns;
  final bool rightToLeft;
}

/// Minimal, dependency-free .xlsx (Office Open XML) writer: one zip of a few XML parts.
/// (The `excel` package cannot be used: it needs an older `xml` than the PDF library.)
class XlsxWriter {
  XlsxWriter._();

  // style ids in styles.xml (cellXfs order)
  static const _plain = 0, _bold = 1, _money = 2, _moneyBold = 3, _header = 4, _title = 5;

  static Uint8List build(List<XlsxSheet> sheets) {
    if (sheets.isEmpty) throw ArgumentError('at least one sheet');
    final names = _uniqueNames(sheets.map((s) => s.name).toList());
    final a = Archive();
    void add(String path, String xml) {
      final bytes = utf8.encode(xml);
      a.addFile(ArchiveFile(path, bytes.length, bytes));
    }

    add('[Content_Types].xml', _contentTypes(sheets.length));
    add('_rels/.rels', _rootRels);
    add('docProps/app.xml', _app);
    add('xl/workbook.xml', _workbook(names));
    add('xl/_rels/workbook.xml.rels', _workbookRels(sheets.length));
    add('xl/styles.xml', _styles);
    for (var i = 0; i < sheets.length; i++) {
      add('xl/worksheets/sheet${i + 1}.xml', _sheet(sheets[i]));
    }
    return Uint8List.fromList(ZipEncoder().encode(a));
  }

  /// Excel sheet names: max 31 chars, none of : \ / ? * [ ], unique (case-insensitive).
  static List<String> _uniqueNames(List<String> raw) {
    final used = <String>{};
    return [
      for (final r in raw)
        () {
          var base = r.replaceAll(RegExp(r'[:\\/?*\[\]]'), ' ').trim();
          if (base.isEmpty) base = 'Sheet';
          if (base.length > 31) base = base.substring(0, 31);
          var name = base;
          for (var n = 2; used.contains(name.toLowerCase()); n++) {
            final suffix = ' ($n)';
            name = (base.length + suffix.length > 31 ? base.substring(0, 31 - suffix.length) : base) + suffix;
          }
          used.add(name.toLowerCase());
          return name;
        }(),
    ];
  }

  static String _esc(String s) => s
      .replaceAll(RegExp(r'[\x00-\x08\x0B\x0C\x0E-\x1F]'), '') // illegal in XML
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;');

  static String colName(int index) {
    var n = index + 1, s = '';
    while (n > 0) {
      final r = (n - 1) % 26;
      s = String.fromCharCode(65 + r) + s;
      n = (n - 1) ~/ 26;
    }
    return s;
  }

  static String _cell(int row, int col, Object? v, int style) {
    final ref = '${colName(col)}$row';
    if (v == null || (v is String && v.isEmpty)) {
      return style == _plain ? '' : '<c r="$ref" s="$style"/>';
    }
    if (v is num && v.isFinite) {
      final text = v == v.roundToDouble() && v.abs() < 1e15 ? v.toInt().toString() : v.toString();
      return '<c r="$ref" s="$style"><v>$text</v></c>';
    }
    return '<c r="$ref" s="$style" t="inlineStr"><is><t xml:space="preserve">${_esc('$v')}</t></is></c>';
  }

  static String _sheet(XlsxSheet s) {
    final b = StringBuffer()
      ..write('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
          '<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" '
          'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">');
    final headerRow = s.title == null ? 1 : 3;
    b.write('<sheetViews><sheetView workbookViewId="0"'
        '${s.rightToLeft ? ' rightToLeft="1"' : ''}>'
        // freeze everything above the first data row
        '<pane ySplit="$headerRow" topLeftCell="A${headerRow + 1}" activePane="bottomLeft" state="frozen"/>'
        '</sheetView></sheetViews>');
    if (s.widths.isNotEmpty) {
      b.write('<cols>');
      for (var i = 0; i < s.widths.length; i++) {
        b.write('<col min="${i + 1}" max="${i + 1}" width="${s.widths[i]}" customWidth="1"/>');
      }
      b.write('</cols>');
    }
    b.write('<sheetData>');
    var r = 1;
    if (s.title != null) {
      b.write('<row r="$r">${_cell(r, 0, s.title, _title)}</row>');
      r += 2; // blank line under the title
    }
    void line(List<Object?> cells, {bool header = false, bool bold = false}) {
      b.write('<row r="$r">');
      for (var c = 0; c < cells.length; c++) {
        final money = s.moneyColumns.contains(c) && cells[c] is num;
        final style = header
            ? _header
            : money
                ? (bold ? _moneyBold : _money)
                : (bold ? _bold : _plain);
        b.write(_cell(r, c, cells[c], style));
      }
      b.write('</row>');
      r++;
    }

    line(s.headers, header: true);
    for (final row in s.rows) {
      line(row);
    }
    for (final f in s.footers) {
      line(f, bold: true);
    }
    b.write('</sheetData>');
    if (s.rows.isNotEmpty) {
      // filter buttons on the header row, over the data rows (not the totals)
      b.write('<autoFilter ref="A$headerRow:${colName(s.headers.length - 1)}${headerRow + s.rows.length}"/>');
    }
    b.write('</worksheet>');
    return b.toString();
  }

  static String _contentTypes(int n) =>
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
      '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
      '<Default Extension="xml" ContentType="application/xml"/>'
      '<Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>'
      '<Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>'
      '<Override PartName="/docProps/app.xml" ContentType="application/vnd.openxmlformats-officedocument.extended-properties+xml"/>'
      '${[for (var i = 1; i <= n; i++) '<Override PartName="/xl/worksheets/sheet$i.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>'].join()}'
      '</Types>';

  static const _rootRels = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
      '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/>'
      '<Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/extended-properties" Target="docProps/app.xml"/>'
      '</Relationships>';

  static const _app = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<Properties xmlns="http://schemas.openxmlformats.org/officeDocument/2006/extended-properties">'
      '<Application>budget_management</Application></Properties>';

  static String _workbook(List<String> names) =>
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" '
      'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">'
      '<bookViews><workbookView/></bookViews><sheets>'
      '${[for (var i = 0; i < names.length; i++) '<sheet name="${_esc(names[i])}" sheetId="${i + 1}" r:id="rId${i + 1}"/>'].join()}'
      '</sheets></workbook>';

  static String _workbookRels(int n) =>
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
      '${[for (var i = 1; i <= n; i++) '<Relationship Id="rId$i" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet$i.xml"/>'].join()}'
      '<Relationship Id="rId${n + 1}" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>'
      '</Relationships>';

  // fonts: 0 normal, 1 bold, 2 bold 14pt. fills: 0/1 required, 2 light blue header.
  // cellXfs: 0 plain, 1 bold, 2 #,##0, 3 #,##0 bold, 4 header (bold+fill+border), 5 title
  static const _styles = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">'
      '<numFmts count="1"><numFmt numFmtId="164" formatCode="#,##0"/></numFmts>'
      '<fonts count="3">'
      '<font><sz val="11"/><name val="Tahoma"/><family val="2"/></font>'
      '<font><b/><sz val="11"/><name val="Tahoma"/><family val="2"/></font>'
      '<font><b/><sz val="14"/><name val="Tahoma"/><family val="2"/></font>'
      '</fonts>'
      '<fills count="3">'
      '<fill><patternFill patternType="none"/></fill>'
      '<fill><patternFill patternType="gray125"/></fill>'
      '<fill><patternFill patternType="solid"><fgColor rgb="FFDDE3F7"/><bgColor indexed="64"/></patternFill></fill>'
      '</fills>'
      '<borders count="2"><border><left/><right/><top/><bottom/><diagonal/></border>'
      '<border><left/><right/><top/><bottom style="thin"><color rgb="FF8A94B8"/></bottom><diagonal/></border></borders>'
      '<cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>'
      '<cellXfs count="6">'
      '<xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/>'
      '<xf numFmtId="0" fontId="1" fillId="0" borderId="0" xfId="0" applyFont="1"/>'
      '<xf numFmtId="164" fontId="0" fillId="0" borderId="0" xfId="0" applyNumberFormat="1"/>'
      '<xf numFmtId="164" fontId="1" fillId="0" borderId="0" xfId="0" applyNumberFormat="1" applyFont="1"/>'
      '<xf numFmtId="0" fontId="1" fillId="2" borderId="1" xfId="0" applyFont="1" applyFill="1" applyBorder="1"/>'
      '<xf numFmtId="0" fontId="2" fillId="0" borderId="0" xfId="0" applyFont="1"/>'
      '</cellXfs>'
      '<cellStyles count="1"><cellStyle name="Normal" xfId="0" builtinId="0"/></cellStyles>'
      '</styleSheet>';
}
