import 'package:flutter_test/flutter_test.dart';
import 'package:recipe_organizer/pantry_catalog.dart';

void main() {
  test('accepts equivalent UPC-A and EAN codes and bounds product fields', () {
    final suggestion = PantryCatalog.parseResponse({
      'status': 1,
      'code': '0036000291452',
      'product': {'product_name': ' Example   Oats ', 'quantity': '500 g', 'brands': ' Example Mills '},
    }, '036000291452');
    expect(suggestion?.name, 'Example Oats');
    expect(suggestion?.packageSize, '500 g');
    expect(suggestion?.brand, 'Example Mills');
  });
  test('missing products can be entered manually', () {
    expect(PantryCatalog.parseResponse({'status': 0}, '036000291452'), isNull);
    expect(PantryCatalog.parseResponse({
      'status': 1, 'code': '036000291452',
      'product': {'product_name': List.filled(121, 'x').join(), 'quantity': 500},
    }, '036000291452'), isNull);
  });
  test('malformed and mismatched catalog responses cannot fill a draft', () {
    expect(() => PantryCatalog.parseResponse([], '036000291452'), throwsFormatException);
    expect(() => PantryCatalog.parseResponse({
      'status': 1, 'code': '96385074', 'product': {'product_name': 'Wrong'},
    }, '036000291452'), throwsFormatException);
  });
  test('invalid input cannot start any lookup', () async {
    PantryCatalog.testLookup = (_) async => throw StateError('Unexpected request');
    addTearDown(() => PantryCatalog.testLookup = null);
    expect(await PantryCatalog.lookup('036000291453'), isNull);
  });
}
