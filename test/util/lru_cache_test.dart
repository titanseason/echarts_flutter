import 'package:echarts_flutter/src/util/lru_cache.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('evicts least recently used', () {
    final c = LruCache<int, String>(2);
    c.put(1, 'a');
    c.put(2, 'b');
    c.get(1); // 1 becomes most recently used
    c.put(3, 'c'); // evicts 2
    expect(c.get(2), isNull);
    expect(c.get(1), 'a');
    expect(c.get(3), 'c');
  });

  test('counts hits and misses', () {
    final c = LruCache<int, int>(2);
    c.put(1, 1);
    c.get(1);
    c.get(9);
    expect(c.hits, 1);
    expect(c.misses, 1);
    expect(c.length, 1);
  });

  test('put on existing key updates value and refreshes recency', () {
    final c = LruCache<int, String>(2);
    c.put(1, 'a');
    c.put(2, 'b');
    c.put(1, 'a2'); // update 1's value and refresh recency; 2 becomes least recently used
    c.put(3, 'c'); // evicts 2, not 1
    expect(c.get(2), isNull);
    expect(c.get(1), 'a2');
    expect(c.get(3), 'c');
  });

  test('clear resets entries but keeps counters', () {
    final c = LruCache<int, int>(2)..put(1, 1);
    c.get(1); // hit
    c.get(9); // miss
    expect(c.hits, greaterThan(0));
    expect(c.misses, greaterThan(0));
    final hitsBefore = c.hits;
    final missesBefore = c.misses;
    c.clear();
    expect(c.length, 0);
    expect(c.hits, hitsBefore);
    expect(c.misses, missesBefore);
    expect(c.get(1), isNull);
  });
}
