import 'package:flutter_test/flutter_test.dart';
import 'package:link_lab/config.dart';
import 'package:link_lab/links.dart';

void main() {
  test('Routes only approved products and discards query strings', () {
    expect(parse('https://$host/tea?a=1#b')?.sku, 'tea');
    expect(
      parse('shortifyflutter://open/mint')?.url.toString(),
      'https://$host/mint',
    );
    for (final bad in [
      'https://$host.evil.test/tea',
      'http://$host/tea',
      'https://x@$host/tea',
      'https://$host/%74ea',
      'https://$host/other',
      'shortifyflutter://else/tea',
      'shortifyflutter://open/../tea',
    ]) {
      expect(parse(bad), isNull, reason: bad);
    }
  });
}
