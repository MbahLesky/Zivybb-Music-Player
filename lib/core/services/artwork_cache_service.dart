import 'dart:collection';

import 'package:flutter/services.dart';
import 'package:on_audio_query_pluse/on_audio_query.dart';

typedef _ArtworkKey = ({int songId, int targetSize});

/// Bounded LRU cache and in-flight deduplicator for local album artwork bytes.
///
/// `QueryArtworkWidget` in `on_audio_query_pluse` is stateless and issues a
/// fresh platform-channel bitmap query on every widget build/scroll recycle,
/// with default circular clipping and low quality. Centralizing reads here
/// prevents redundant platform calls, caches negative lookups (tracks without
/// embedded artwork), and lets thumbnails and Now Playing artwork request
/// appropriate resolutions.
class ArtworkCacheService {
  ArtworkCacheService._();

  static final ArtworkCacheService instance = ArtworkCacheService._();

  static const int _maxImageEntries = 120;
  static const int _maxMissingEntries = 500;

  final OnAudioQuery _audioQuery = OnAudioQuery();
  final LinkedHashMap<_ArtworkKey, Uint8List> _images = LinkedHashMap();
  final LinkedHashSet<_ArtworkKey> _missing = LinkedHashSet();
  final Map<_ArtworkKey, Future<Uint8List?>> _inFlight = {};

  /// Picks a cache bucket resolution for a logical widget [displaySize]:
  /// crisp 160px thumbnails for lists/mini-player, 512px for large art slots.
  static int bucketSizeFor(double displaySize) => displaySize <= 80 ? 160 : 512;

  /// Returns cached image bytes synchronously if present, refreshing LRU order.
  Uint8List? peek(int songId, int targetSize) {
    final key = (songId: songId, targetSize: targetSize);
    final bytes = _images.remove(key);
    if (bytes != null) {
      _images[key] = bytes;
    }
    return bytes;
  }

  /// Whether [songId] at [targetSize] is already known to have no artwork.
  bool isKnownMissing(int songId, int targetSize) =>
      _missing.contains((songId: songId, targetSize: targetSize));

  /// Loads artwork bytes for [songId], deduplicating concurrent requests and
  /// caching both hits and misses.
  Future<Uint8List?> load(int songId, int targetSize) {
    final key = (songId: songId, targetSize: targetSize);
    final cached = peek(songId, targetSize);
    if (cached != null) return Future<Uint8List?>.value(cached);
    if (_missing.contains(key)) return Future<Uint8List?>.value(null);

    return _inFlight.putIfAbsent(key, () => _fetch(key));
  }

  Future<Uint8List?> _fetch(_ArtworkKey key) async {
    try {
      final quality = key.targetSize <= 160 ? 80 : 90;
      final bytes = await _audioQuery.queryArtwork(
        key.songId,
        ArtworkType.AUDIO,
        format: ArtworkFormat.JPEG,
        size: key.targetSize,
        quality: quality,
      );
      if (bytes != null && bytes.isNotEmpty) {
        _putImage(key, bytes);
        return bytes;
      }
      _putMissing(key);
      return null;
    } on MissingPluginException {
      // Running in unit/widget tests or an unsupported desktop platform.
      _putMissing(key);
      return null;
    } on PlatformException {
      return null;
    } catch (_) {
      return null;
    } finally {
      _inFlight.remove(key);
    }
  }

  void _putImage(_ArtworkKey key, Uint8List bytes) {
    _missing.remove(key);
    _images.remove(key);
    _images[key] = bytes;
    while (_images.length > _maxImageEntries) {
      _images.remove(_images.keys.first);
    }
  }

  void _putMissing(_ArtworkKey key) {
    _missing.remove(key);
    _missing.add(key);
    while (_missing.length > _maxMissingEntries) {
      _missing.remove(_missing.first);
    }
  }

  /// Clears all cached artwork entries (useful after library rescans or tests).
  void clear() {
    _images.clear();
    _missing.clear();
    _inFlight.clear();
  }
}
