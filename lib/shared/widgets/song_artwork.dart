import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../core/services/artwork_cache_service.dart';
import '../../data/models/song.dart';

/// A song's album art, falling back to an icon when there is none.
///
/// Videos never reach the artwork query: their ids are namespaced (see
/// [videoSongIdPrefix]) and so aren't the numeric MediaStore.Audio ids the
/// query expects — passing one through would throw. They get a film icon
/// instead, which doubles as the badge identifying them in the player.
///
/// Artwork bytes are served through [ArtworkCacheService] so fast scrolling
/// and widget rebuilds reuse decoded memory without re-querying MediaStore or
/// clipping rounded squares into circles.
class SongArtwork extends StatefulWidget {
  const SongArtwork({
    super.key,
    required this.song,
    required this.size,
    this.borderRadius = 12,
    this.iconSize,
    this.fallback,
  });

  final Song song;
  final double size;
  final double borderRadius;
  final double? iconSize;

  /// Shown in place of the icon placeholder when the song has no artwork —
  /// Now Playing passes a visualizer here when the user has asked for one.
  /// Must size itself to [size]; it fills the same slot the art would.
  final Widget? fallback;

  @override
  State<SongArtwork> createState() => _SongArtworkState();
}

class _SongArtworkState extends State<SongArtwork> {
  Uint8List? _bytes;
  int? _loadedArtworkId;
  int _loadedBucket = 0;
  int _requestToken = 0;

  int? get _artworkId =>
      widget.song.isVideo ? null : int.tryParse(widget.song.id);

  int get _bucketSize => ArtworkCacheService.bucketSizeFor(widget.size);

  @override
  void initState() {
    super.initState();
    _syncArtwork(keepOldWhileLoading: false);
  }

  @override
  void didUpdateWidget(covariant SongArtwork oldWidget) {
    super.didUpdateWidget(oldWidget);
    final nextId = _artworkId;
    final nextBucket = _bucketSize;
    if (nextId != _loadedArtworkId || nextBucket != _loadedBucket) {
      // Keep the previous bitmap only when upgrading resolution for the same
      // song; when switching to a different song, clear or replace from cache
      // immediately so stale art never lingers on a song that has no artwork.
      _syncArtwork(keepOldWhileLoading: nextId == _loadedArtworkId);
    }
  }

  void _syncArtwork({required bool keepOldWhileLoading}) {
    final artworkId = _artworkId;
    final bucket = _bucketSize;
    _loadedArtworkId = artworkId;
    _loadedBucket = bucket;
    final token = ++_requestToken;

    if (artworkId == null) {
      _bytes = null;
      return;
    }

    final cache = ArtworkCacheService.instance;
    final cached = cache.peek(artworkId, bucket);
    if (cached != null) {
      _bytes = cached;
      return;
    }
    if (cache.isKnownMissing(artworkId, bucket)) {
      _bytes = null;
      return;
    }
    if (!keepOldWhileLoading) {
      _bytes = null;
    }

    cache.load(artworkId, bucket).then((bytes) {
      if (!mounted || token != _requestToken) return;
      if (bytes != _bytes) {
        setState(() => _bytes = bytes);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final bytes = _bytes;
    final fallbackWidget =
        widget.fallback ??
        _placeholder(
          context,
          widget.song.isVideo ? Icons.movie_outlined : Icons.music_note,
        );

    return ClipRRect(
      borderRadius: BorderRadius.circular(widget.borderRadius),
      child: SizedBox(
        width: widget.size,
        height: widget.size,
        child: bytes == null
            ? fallbackWidget
            : Image.memory(
                bytes,
                width: widget.size,
                height: widget.size,
                fit: BoxFit.cover,
                gaplessPlayback: true,
                errorBuilder: (_, _, _) => fallbackWidget,
              ),
      ),
    );
  }

  Widget _placeholder(BuildContext context, IconData icon) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: widget.size,
      height: widget.size,
      color: scheme.surfaceContainerHighest,
      child: Icon(icon, size: widget.iconSize, color: scheme.onSurfaceVariant),
    );
  }
}
