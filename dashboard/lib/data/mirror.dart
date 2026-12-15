import 'package:hive_ce/hive_ce.dart';

/// One cached API response and when it was fetched.
class MirrorEntry {
  const MirrorEntry(this.json, this.atMs);
  final String json;
  final int atMs;
}

/// Offline copy of recent API responses so the dashboard still shows the last known data when the core is down.
abstract class Mirror {
  Future<MirrorEntry?> read(String key);
  Future<void> write(String key, String json, int atMs);
}

/// Hive-backed mirror. Values are stored as `"<atMs>\n<json>"`; the box is bounded to `maxEntries`, oldest dropped first.
class HiveMirror implements Mirror {
  HiveMirror(this._box, {this.maxEntries = 120});

  final Box<String> _box;
  final int maxEntries;

  @override
  Future<MirrorEntry?> read(String key) async {
    final v = _box.get(key);
    if (v == null) return null;
    final nl = v.indexOf('\n');
    final at = nl < 0 ? null : int.tryParse(v.substring(0, nl));
    if (at == null) return null; // corrupt entry: treat as absent rather than crash
    return MirrorEntry(v.substring(nl + 1), at);
  }

  @override
  Future<void> write(String key, String json, int atMs) async {
    await _box.put(key, '$atMs\n$json');
    if (_box.length > maxEntries) await _evict();
  }

  Future<void> _evict() async {
    int at(String? v) => v == null ? 0 : (int.tryParse(v.substring(0, v.indexOf('\n').clamp(0, v.length))) ?? 0);
    final keys = _box.keys.cast<String>().toList()..sort((a, b) => at(_box.get(a)).compareTo(at(_box.get(b))));
    final drop = keys.take(_box.length - maxEntries).toList();
    await _box.deleteAll(drop);
  }
}
