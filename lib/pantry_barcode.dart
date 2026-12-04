import 'pantry_database.dart';

/// Expands an eight-digit UPC-E (including number system and check digit).
String? pantryScannedBarcode(String raw, {bool compressedUpc = false}) {
  var code = raw.trim();
  if (compressedUpc && code.length == 8) {
    if (!RegExp(r'^[01]\d{7}$').hasMatch(code)) return null;
    final system = code[0];
    final digits = code.substring(1, 7);
    final last = digits[5];
    final expanded = switch (last) {
      '0' ||
      '1' ||
      '2' =>
        '${digits.substring(0, 2)}${last}0000${digits.substring(2, 5)}',
      '3' => '${digits.substring(0, 3)}00000${digits.substring(3, 5)}',
      '4' => '${digits.substring(0, 4)}00000${digits[4]}',
      _ => '${digits.substring(0, 5)}0000$last',
    };
    code = '$system$expanded${code[7]}';
  }
  return pantryBarcodeKey(code) == null ? null : code;
}
