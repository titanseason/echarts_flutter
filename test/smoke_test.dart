import 'package:echarts_flutter/echarts_flutter.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('exposes subset version', () {
    expect(kEchartsSubsetVersion, '1.0');
  });
}
