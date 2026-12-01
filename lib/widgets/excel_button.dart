import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../services/excel_export.dart';
import 'ui_helpers.dart';

/// «خروجی اکسل»: builds the workbook, asks where to save it, then offers to open it.
class ExcelButton extends StatefulWidget {
  const ExcelButton({super.key, required this.fileName, required this.build});

  /// File name without date/extension, e.g. «گزارش پروژه‌ها».
  final String fileName;

  /// Builds the .xlsx bytes from what the screen currently shows.
  final Uint8List Function() build;

  @override
  State<ExcelButton> createState() => _ExcelButtonState();
}

class _ExcelButtonState extends State<ExcelButton> {
  bool _busy = false;

  Future<void> _export() async {
    setState(() => _busy = true);
    try {
      final path = await ExcelExport.saveWithDialog(widget.build(), widget.fileName);
      if (path != null && mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(
            content: Text('فایل اکسل ذخیره شد:\n$path'),
            duration: const Duration(seconds: 8),
            action: SnackBarAction(label: 'باز کردن', onPressed: () => ExcelExport.open(path)),
          ));
      }
    } catch (e) {
      if (mounted) showSnack(context, 'خطا در ساخت فایل اکسل: $e', error: true);
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) => OutlinedButton.icon(
        onPressed: _busy ? null : _export,
        icon: _busy
            ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
            : const Icon(Icons.grid_on_rounded),
        label: const Text('خروجی اکسل'),
      );
}
