/// Generic LRU (Least Recently Used) cache.
///
/// Side-effect free: only stores, retrieves, and evicts, with no dependency on any global state or the Flutter framework.
/// Used by internal scenarios such as the text measurement cache (Task 6).
class LruCache<K, V> {
  LruCache(this.capacity)
      : assert(capacity > 0, 'capacity must be positive'),
        _entries = <K, V>{};

  /// Maximum entry count, immutable after construction.
  final int capacity;

  // A Dart Map is a LinkedHashMap by default and keeps insertion order:
  // the end is the most recently used, `keys.first` the least recently used.
  final Map<K, V> _entries;

  int _hits = 0;
  int _misses = 0;

  /// On a hit, refreshes recency (moves to the end) and increments [hits];
  /// on a miss, increments [misses] and returns null.
  V? get(K key) {
    if (!_entries.containsKey(key)) {
      _misses++;
      return null;
    }
    final value = _entries.remove(key) as V;
    _entries[key] = value;
    _hits++;
    return value;
  }

  /// Writes a key-value pair. When the key exists, updates the value and refreshes recency;
  /// when over capacity, evicts the least recently used entry (`keys.first`).
  void put(K key, V value) {
    // Remove first, then insert, so the new entry lands at the end (most recently used).
    _entries.remove(key);
    _entries[key] = value;
    if (_entries.length > capacity) {
      _entries.remove(_entries.keys.first);
    }
  }

  /// Clears all entries but keeps the [hits] / [misses] counters.
  void clear() {
    _entries.clear();
  }

  /// Current entry count.
  int get length => _entries.length;

  /// Cumulative hit count.
  int get hits => _hits;

  /// Cumulative miss count.
  int get misses => _misses;
}
