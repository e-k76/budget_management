import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:budget_management/models/models.dart';
import 'package:budget_management/services/excel_export.dart';
import 'package:budget_management/services/xlsx_writer.dart';
import 'package:flutter_test/flutter_test.dart';

ProjectSummary summary(String name, {required double income, required double total, required double approved}) =>
    ProjectSummary(
      project: Project(id: 1, name: name, budgetPercentage: 100, totalIncome: income),
      totalExpenses: total,
      approvedExpenses: approved,
      budgetPercentage: 50,
    );

Map<String, String> unzip(List<int> bytes) => {
      for (final f in ZipDecoder().decodeBytes(bytes))
        if (f.isFile) f.name: utf8.decode(f.content as List<int>),
    };

void main() {
  final projects = [
    summary('Alpha', income: 1000, total: 500, approved: 300),
    summary('Beta & <Co>', income: 2000, total: 100, approved: 100),
  ];
  final expenses = [
    const Expense(projectName: 'Alpha', date: '1405/01/05', amount: 300, payee: 'ایرانسل', description: 'قبض', isApproved: true, approvedBy: 'Ali', approvedAt: '1405/01/06'),
    const Expense(projectName: 'Alpha', date: '1405/01/07', amount: 200.5, payee: 'B', description: 'y'),
  ];
  const incomes = [Income(projectName: 'Alpha', amount: 1000, date: '1405/01/01', createdBy: 'a')];

  group('XlsxWriter', () {
    test('column letters', () {
      expect(XlsxWriter.colName(0), 'A');
      expect(XlsxWriter.colName(25), 'Z');
      expect(XlsxWriter.colName(26), 'AA');
      expect(XlsxWriter.colName(701), 'ZZ');
      expect(XlsxWriter.colName(702), 'AAA');
    });

    test('a valid package: parts, RTL, numbers as numbers, text escaped, unique sheet names', () {
      final bytes = XlsxWriter.build([
        XlsxSheet(name: 'a/b:c', headers: ['h1', 'h2'], rows: [
          [1234567, 'x < y & "z"'],
          [null, 'ok'],
        ], moneyColumns: {0}),
        XlsxSheet(name: 'A B C', headers: ['h'], rows: const []),
        XlsxSheet(name: 'x' * 40, headers: ['h'], rows: const [], rightToLeft: false),
      ]);
      final files = unzip(bytes);
      expect(files.keys, containsAll(['[Content_Types].xml', '_rels/.rels', 'xl/workbook.xml',
          'xl/_rels/workbook.xml.rels', 'xl/styles.xml', 'xl/worksheets/sheet1.xml', 'xl/worksheets/sheet3.xml']));
      final wb = files['xl/workbook.xml']!;
      expect(wb, contains('name="a b c"'));
      expect(wb, contains('name="A B C (2)"')); // case-insensitive duplicate renamed
      expect(wb, contains('name="${'x' * 31}"')); // max 31 chars
      final s1 = files['xl/worksheets/sheet1.xml']!;
      expect(s1, contains('rightToLeft="1"'));
      expect(s1, contains('<c r="A2" s="2"><v>1234567</v></c>')); // number + #,##0 style
      expect(s1, contains('x &lt; y &amp; &quot;z&quot;'));
      expect(files['xl/worksheets/sheet3.xml']!, isNot(contains('rightToLeft')));
    });
  });

  group('ExcelExport sheets', () {
    test('dashboard: «هزینه کرد کلی» is the approved amount, as real numbers, with totals', () {
      final s = ExcelExport.dashboardSheet(projects, budgetPercentage: 50, printedBy: 'x');
      final col = s.headers.indexOf('هزینه کرد کلی (تاییدشده)');
      expect(s.rows[0][col], 300); // not 500
      expect(s.rows[1][col], 100);
      expect(s.footers.single[col], 400);
      expect(s.rows[0][s.headers.indexOf('مانده هزینه (تاییدنشده)')], 200);
      expect(s.rows[0][s.headers.indexOf('تراز کلی')], 200); // 1000*50% - 300
      expect(s.moneyColumns.contains(col), isTrue);
      for (final r in [...s.rows, ...s.footers]) {
        expect(r.length, s.headers.length);
      }
    });

    test('expenses: every row, amounts as numbers, status, totals in the amount column', () {
      for (final withProject in [false, true]) {
        final s = ExcelExport.expensesSheet(expenses, withProject: withProject);
        final amount = s.headers.indexOf('مبلغ');
        expect(s.rows.map((r) => r[amount]), [300, 200.5]);
        expect(s.rows.map((r) => r[s.headers.indexOf('وضعیت تایید')]), ['تاییدشده', 'تاییدنشده']);
        expect(s.rows[1][s.headers.indexOf('تاییدکننده')], isNull); // not approved
        expect(s.footers.map((f) => f[amount]), [500.5, 300, 200.5]);
        expect(s.footers.map((f) => f[amount - 1]), ['جمع کل', 'جمع تاییدشده', 'جمع تاییدنشده']);
        expect(s.moneyColumns, {amount});
        expect(s.headers.contains('پروژه'), withProject);
        for (final r in [...s.rows, ...s.footers]) {
          expect(r.length, s.headers.length);
        }
        expect(s.widths.length, s.headers.length);
      }
    });

    test('incomes: total under the amount column', () {
      final s = ExcelExport.incomesSheet(incomes, withProject: true);
      final amount = s.headers.indexOf('مبلغ');
      expect(s.footers.single[amount], 1000);
      expect(s.footers.single[amount - 1], 'جمع کل');
      expect(s.footers.single.length, s.headers.length);
    });

    test('workbooks build: project has three sheets; empty lists are fine', () {
      final project = unzip(ExcelExport.project(projects.first,
          expenses: expenses, incomes: incomes, filterNote: 'فیلتر: x', printedBy: 'x'));
      expect(project['xl/workbook.xml'], allOf(contains('خلاصه'), contains('هزینه‌ها'), contains('درآمدها')));
      for (final b in [
        ExcelExport.dashboard(projects, budgetPercentage: 50, printedBy: 'x'),
        ExcelExport.expenses(expenses, filterNote: '', printedBy: 'x'),
        ExcelExport.incomes(incomes, filterNote: '', printedBy: 'x'),
        ExcelExport.expenses(const [], filterNote: '', printedBy: 'x'),
        ExcelExport.dashboard(const [], budgetPercentage: 100, printedBy: 'x'),
      ]) {
        expect(unzip(b).containsKey('xl/worksheets/sheet1.xml'), isTrue);
      }
    });

    test('suggested file name has no characters Windows forbids', () {
      final n = ExcelExport.suggestedName('پروژه A/B:C?');
      expect(n, endsWith('.xlsx'));
      expect(n, isNot(matches(RegExp(r'[<>:"/\\|?*]'))));
    });
  });

  // Writes sample files for an external check with a real spreadsheet reader.
  test('write samples', () async {
    final dir = Platform.environment['XLSX_SAMPLES'];
    if (dir == null) return;
    await Directory(dir).create(recursive: true);
    final many = [for (var i = 0; i < 300; i++) Expense(projectName: 'پروژه ${i % 5}', date: '1405/08/${(i % 28 + 1).toString().padLeft(2, '0')}', amount: 1e6 + i, payee: 'ذینفع $i', description: 'شرح & <$i>', isApproved: i.isEven, approvedBy: 'admin', approvedAt: '1405/08/10')];
    File('$dir/dashboard.xlsx').writeAsBytesSync(ExcelExport.dashboard(projects, budgetPercentage: 50, printedBy: 'کیوان'));
    File('$dir/project.xlsx').writeAsBytesSync(ExcelExport.project(projects.first, expenses: expenses, incomes: incomes, filterNote: 'فیلتر: تست', printedBy: 'کیوان'));
    File('$dir/expenses.xlsx').writeAsBytesSync(ExcelExport.expenses(many, filterNote: '', printedBy: 'کیوان'));
    File('$dir/incomes.xlsx').writeAsBytesSync(ExcelExport.incomes(incomes, filterNote: '', printedBy: 'کیوان'));
  });
}
