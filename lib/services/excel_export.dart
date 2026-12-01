import 'dart:io';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:path/path.dart' as p;

import '../core/app_config.dart';
import '../core/formatters.dart';
import '../models/models.dart';
import 'xlsx_writer.dart';

/// Excel (.xlsx) versions of the printed reports. Amounts are written as real numbers
/// (formatted #,##0) so they can be summed, filtered and charted in Excel.
class ExcelExport {
  ExcelExport._();

  static String _status(bool approved) => approved ? 'تاییدشده' : 'تاییدنشده';

  static List<Object?> _infoLine(String printedBy, String filterNote) => [
        '${AppConfig.companyName} | تاریخ: ${todayJalali()} | تهیه‌کننده: $printedBy'
            '${filterNote.isEmpty ? '' : ' | $filterNote'}',
      ];

  // ------------------------------------------------------------------ sheets

  /// «هزینه کرد کلی» = approved (checked) expenses only, as on the dashboard and in the PDF.
  static XlsxSheet dashboardSheet(List<ProjectSummary> rows,
      {required double budgetPercentage, required String printedBy}) {
    double sum(double Function(ProjectSummary s) f) => rows.fold<double>(0, (a, s) => a + f(s));
    return XlsxSheet(
      name: 'پروژه‌ها',
      title: 'گزارش مالی کلیه پروژه‌ها | درصد بودجه: ${formatPercent(budgetPercentage)} | '
          'تاریخ: ${todayJalali()} | تهیه‌کننده: $printedBy',
      headers: const [
        'ردیف',
        'نام پروژه',
        'درآمد کلی',
        'بودجه',
        'هزینه کرد کلی (تاییدشده)',
        'مانده هزینه (تاییدنشده)',
        'تراز کلی',
      ],
      widths: const [7, 30, 18, 18, 22, 22, 18],
      moneyColumns: const {2, 3, 4, 5, 6},
      rows: [
        for (var i = 0; i < rows.length; i++)
          [
            i + 1,
            rows[i].name,
            rows[i].income,
            rows[i].budgetedIncome,
            rows[i].approvedExpenses,
            rows[i].unapprovedExpenses,
            rows[i].balance,
          ],
      ],
      footers: [
        [
          null,
          'جمع کل',
          sum((s) => s.income),
          sum((s) => s.budgetedIncome),
          sum((s) => s.approvedExpenses),
          sum((s) => s.unapprovedExpenses),
          sum((s) => s.balance),
        ],
      ],
    );
  }

  static XlsxSheet expensesSheet(List<Expense> list,
      {bool withProject = false, String? title, String name = 'هزینه‌ها'}) {
    final total = list.fold<double>(0, (a, e) => a + e.amount);
    final approved = list.where((e) => e.isApproved).fold<double>(0, (a, e) => a + e.amount);
    final p = withProject ? 1 : 0;
    final amountCol = 4 + p; // ردیف, [پروژه], تاریخ, در وجه, شرح, مبلغ
    List<Object?> foot(String label, double v) => [
          for (var i = 0; i < 8 + p; i++) i == amountCol - 1 ? label : (i == amountCol ? v : null),
        ];
    return XlsxSheet(
      name: name,
      title: title,
      headers: [
        'ردیف',
        if (withProject) 'پروژه',
        'تاریخ',
        'در وجه',
        'شرح',
        'مبلغ',
        'وضعیت تایید',
        'تاییدکننده',
        'تاریخ تایید',
      ],
      widths: [7, if (withProject) 24, 12, 24, 44, 18, 13, 18, 12],
      moneyColumns: {amountCol},
      rows: [
        for (var i = 0; i < list.length; i++)
          [
            i + 1,
            if (withProject) list[i].projectName,
            list[i].date,
            list[i].payee,
            list[i].description,
            list[i].amount,
            _status(list[i].isApproved),
            list[i].isApproved ? displayUser(list[i].approvedBy) : null,
            list[i].isApproved ? list[i].approvedAt : null,
          ],
      ],
      footers: [
        foot('جمع کل', total),
        foot('جمع تاییدشده', approved),
        foot('جمع تاییدنشده', total - approved),
      ],
    );
  }

  static XlsxSheet incomesSheet(List<Income> list,
      {bool withProject = false, String? title, String name = 'درآمدها'}) {
    final total = list.fold<double>(0, (a, i) => a + i.amount);
    final p = withProject ? 1 : 0;
    return XlsxSheet(
      name: name,
      title: title,
      headers: ['ردیف', if (withProject) 'پروژه', 'تاریخ', 'مبلغ', 'ثبت‌کننده'],
      widths: [7, if (withProject) 24, 12, 18, 20],
      moneyColumns: {2 + p},
      rows: [
        for (var i = 0; i < list.length; i++)
          [
            i + 1,
            if (withProject) list[i].projectName,
            list[i].date,
            list[i].amount,
            displayUser(list[i].createdBy),
          ],
      ],
      footers: [
        [for (var i = 0; i < 4 + p; i++) i == 1 + p ? 'جمع کل' : (i == 2 + p ? total : null)],
      ],
    );
  }

  // --------------------------------------------------------------- workbooks

  static Uint8List dashboard(List<ProjectSummary> rows,
          {required double budgetPercentage, required String printedBy}) =>
      XlsxWriter.build([
        dashboardSheet(rows, budgetPercentage: budgetPercentage, printedBy: printedBy),
      ]);

  /// Three sheets: summary, expenses, incomes (the rows shown on the project page).
  static Uint8List project(ProjectSummary s,
      {required List<Expense> expenses,
      required List<Income> incomes,
      required String filterNote,
      required String printedBy}) {
    final info = _infoLine(printedBy, filterNote).first as String;
    return XlsxWriter.build([
      XlsxSheet(
        name: 'خلاصه',
        title: 'پروژه: ${s.name} | $info',
        headers: const [
          'درآمد کلی',
          'درصد بودجه',
          'بودجه',
          'هزینه کرد کلی (تاییدشده)',
          'مانده هزینه (تاییدنشده)',
          'تراز کلی',
        ],
        widths: const [18, 12, 18, 22, 22, 18],
        moneyColumns: const {0, 2, 3, 4, 5},
        rows: [
          [
            s.income,
            formatPercent(s.budgetPercentage),
            s.budgetedIncome,
            s.approvedExpenses,
            s.unapprovedExpenses,
            s.balance,
          ],
        ],
      ),
      expensesSheet(expenses, title: 'هزینه‌های پروژه ${s.name} | $info'),
      incomesSheet(incomes, title: 'درآمدهای پروژه ${s.name} | $info'),
    ]);
  }

  static Uint8List expenses(List<Expense> list,
          {required String filterNote, required String printedBy}) =>
      XlsxWriter.build([
        expensesSheet(list,
            withProject: true,
            title: 'فهرست هزینه‌ها | ${_infoLine(printedBy, filterNote).first}'),
      ]);

  static Uint8List incomes(List<Income> list,
          {required String filterNote, required String printedBy}) =>
      XlsxWriter.build([
        incomesSheet(list,
            withProject: true,
            title: 'فهرست درآمدها | ${_infoLine(printedBy, filterNote).first}'),
      ]);

  // ------------------------------------------------------------------ saving

  /// `گزارش-پروژه‌ها-1405-09-10.xlsx` (no characters Windows forbids in file names).
  static String suggestedName(String base) =>
      '${base.replaceAll(RegExp(r'[<>:"/\\|?*]'), '-')}-${todayJalali().replaceAll('/', '-')}.xlsx';

  /// Asks where to save (Windows "Save as" dialog), writes the file and returns its
  /// path, or null when the user cancelled.
  static Future<String?> saveWithDialog(Uint8List bytes, String base) async {
    final loc = await getSaveLocation(
      suggestedName: suggestedName(base),
      acceptedTypeGroups: const [
        XTypeGroup(label: 'Excel', extensions: ['xlsx']),
      ],
    );
    if (loc == null) return null;
    var path = loc.path;
    if (p.extension(path).toLowerCase() != '.xlsx') path = '$path.xlsx';
    await File(path).writeAsBytes(bytes, flush: true);
    return path;
  }

  /// Opens the file with its default program (Excel).
  static Future<void> open(String path) async {
    if (Platform.isWindows) {
      await Process.start('cmd.exe', ['/c', 'start', '', path], mode: ProcessStartMode.detached);
    }
  }
}
