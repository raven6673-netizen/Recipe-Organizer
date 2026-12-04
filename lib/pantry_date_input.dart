import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'pantry_database.dart';

class PantryDateFormatter extends TextInputFormatter {
  static final _nonDigit = RegExp(r'[^0-9]');

  static String? dateKey(String text) {
    if (!RegExp(r'^\d{2}/\d{2}/\d{4}$').hasMatch(text)) return null;
    final parts = text.split('/');
    final key = '${parts[2]}-${parts[0]}-${parts[1]}';
    final year = int.parse(parts[2]);
    return year >= 1900 && year <= 2200 && PantryItem.validDateKey(key)
        ? key
        : null;
  }

  @override
  TextEditingValue formatEditUpdate(
      TextEditingValue oldValue, TextEditingValue newValue) {
    final originalDigits = oldValue.text.replaceAll(_nonDigit, '');
    var digits = newValue.text.replaceAll(_nonDigit, '');
    if (digits.length > 8) return oldValue;
    final offset =
        newValue.selection.extentOffset.clamp(0, newValue.text.length).toInt();
    var digitOffset =
        newValue.text.substring(0, offset).replaceAll(_nonDigit, '').length;
    if (digits == originalDigits &&
        newValue.text.length == oldValue.text.length - 1 &&
        oldValue.selection.isCollapsed &&
        oldValue.selection.extentOffset > offset &&
        digitOffset > 0) {
      digits = digits.replaceRange(digitOffset - 1, digitOffset, '');
      digitOffset--;
    }
    final formatted = StringBuffer();
    var cursor = 0;
    for (var i = 0; i < digits.length; i++) {
      if (i == 2 || i == 4) formatted.write('/');
      formatted.write(digits[i]);
      if (i + 1 == digitOffset) cursor = formatted.length;
    }
    return TextEditingValue(
        text: formatted.toString(),
        selection: TextSelection.collapsed(offset: cursor));
  }
}

class PantryDateInput extends StatefulWidget {
  const PantryDateInput({super.key, this.current});
  final String? current;

  @override
  State<PantryDateInput> createState() => _PantryDateInputState();
}

class _PantryDateInputState extends State<PantryDateInput> {
  final _form = GlobalKey<FormState>();
  late final _date = TextEditingController(
      text: widget.current == null
          ? ''
          : '${widget.current!.substring(5, 7)}/${widget.current!.substring(8)}/${widget.current!.substring(0, 4)}');

  @override
  void dispose() {
    _date.dispose();
    super.dispose();
  }

  void _submit() {
    if (_form.currentState!.validate()) {
      Navigator.pop(context, PantryDateFormatter.dateKey(_date.text));
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Enter expiration date'),
        content: Form(
          key: _form,
          child: TextFormField(
            controller: _date,
            autofocus: true,
            keyboardType: TextInputType.number,
            inputFormatters: [PantryDateFormatter()],
            decoration: const InputDecoration(
                labelText: 'Expiration date', hintText: 'MM/DD/YYYY'),
            validator: (value) =>
                PantryDateFormatter.dateKey(value ?? '') == null
                    ? 'Enter a valid date as MM/DD/YYYY'
                    : null,
            onFieldSubmitted: (_) => _submit(),
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel')),
          FilledButton(onPressed: _submit, child: const Text('Use date')),
        ],
      );
}
