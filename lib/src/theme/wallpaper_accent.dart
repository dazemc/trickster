import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

/// Bounds for one wallpaper accent source. The byte cap runs before the file
/// is read; the dimension and pixel caps run before a codec is instantiated.
/// The decode cap keeps the pixel scan at thumbnail size.
class WallpaperSourceLimits {
  const WallpaperSourceLimits({
    this.maxBytes = 64 * 1024 * 1024,
    this.maxDimension = 16384,
    this.maxPixels = 40000000,
    this.maxDecodedDimension = 64,
  });

  /// Largest encoded source accepted, in bytes.
  final int maxBytes;

  /// Largest width or height accepted.
  final int maxDimension;

  /// Largest width * height accepted (40 MP covers 8K UHD at 33.2 MP).
  final int maxPixels;

  /// Longest side of the decoded thumbnail.
  final int maxDecodedDimension;

  bool allowsEncoded(int length) => length > 0 && length <= maxBytes;

  bool allowsSource(int width, int height) =>
      width > 0 &&
      height > 0 &&
      width <= maxDimension &&
      height <= maxDimension &&
      width * height <= maxPixels;
}

/// Ported from Denial's `wallpaper_accent.dart` (GPL-3.0-or-later).
///
/// Decodes [encoded] at thumbnail size and returns its dominant vibrant
/// seed, or null for effectively monochrome images.
Future<Color?> extractWallpaperAccent(
  Uint8List encoded, {
  WallpaperSourceLimits limits = const WallpaperSourceLimits(),
}) async =>
    (await extractWallpaperAccents(encoded, limits: limits)).firstOrNull;

/// The wallpaper's potential accents, strongest first.
///
/// The source is rejected by byte size, intrinsic dimensions, and pixel count
/// before a codec is created. Only the first frame of an animated source is
/// decoded, and both target dimensions are bounded.
Future<List<Color>> extractWallpaperAccents(
  Uint8List encoded, {
  WallpaperSourceLimits limits = const WallpaperSourceLimits(),
}) async {
  if (!limits.allowsEncoded(encoded.lengthInBytes)) {
    return const <Color>[];
  }
  ui.ImmutableBuffer? buffer;
  ui.ImageDescriptor? descriptor;
  ui.Codec? codec;
  ui.Image? image;
  try {
    buffer = await ui.ImmutableBuffer.fromUint8List(encoded);
    descriptor = await ui.ImageDescriptor.encoded(buffer);
    if (!limits.allowsSource(descriptor.width, descriptor.height)) {
      return const <Color>[];
    }
    final longest = math.max(descriptor.width, descriptor.height);
    final scale = math.min(1.0, limits.maxDecodedDimension / longest);
    codec = await descriptor.instantiateCodec(
      targetWidth: math.max(1, (descriptor.width * scale).round()),
      targetHeight: math.max(1, (descriptor.height * scale).round()),
    );
    image = (await codec.getNextFrame()).image;
    final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    if (data == null) {
      return const <Color>[];
    }
    return vibrantCandidates(data);
  } finally {
    image?.dispose();
    codec?.dispose();
    descriptor?.dispose();
    buffer?.dispose();
  }
}

/// Scores 15-degree hue buckets by chroma-weighted frequency over raw RGBA
/// pixels and rebuilds the winning bucket as a canonical seed. Near-gray and
/// near-black pixels carry no vote; when nothing votes the image has no
/// usable accent.
@visibleForTesting
Color? dominantVibrantColor(ByteData rgba) =>
    vibrantCandidates(rgba).firstOrNull;

/// The wallpaper's potential accents, strongest accent-quality first.
///
/// Filtered pixels are clustered in RGB with deterministic farthest-point
/// initialization and bounded k-means iterations, then each cluster is scored
/// by vibrancy and contrast against the dominant background cluster rather
/// than by raw population. Candidates are deduplicated by visible RGB
/// distance, so a large dull background cannot crowd out a minority highlight
/// and one hue family does not produce several near-identical swatches.
@visibleForTesting
List<Color> vibrantCandidates(ByteData rgba, {int max = 5}) {
  if (max <= 0) {
    return const <Color>[];
  }
  final pixelCount = rgba.lengthInBytes ~/ 4;
  if (pixelCount == 0) {
    return const <Color>[];
  }

  // Bounded by the decoded thumbnail size (at most 64x64 pixels).
  final samples = Float64List(pixelCount * 5);
  var sampleCount = 0;
  for (var index = 0; index < pixelCount; index += 1) {
    final offset = index * 4;
    final rByte = rgba.getUint8(offset);
    final gByte = rgba.getUint8(offset + 1);
    final bByte = rgba.getUint8(offset + 2);
    final r = rByte / 255.0;
    final g = gByte / 255.0;
    final b = bByte / 255.0;
    final high = math.max(r, math.max(g, b));
    final low = math.min(r, math.min(g, b));
    final chroma = high - low;
    final saturation = high == 0.0 ? 0.0 : chroma / high;
    if (saturation < _minPixelSaturation || high < _minPixelValue) {
      continue;
    }
    final sampleOffset = sampleCount * 5;
    samples[sampleOffset] = rByte.toDouble();
    samples[sampleOffset + 1] = gByte.toDouble();
    samples[sampleOffset + 2] = bByte.toDouble();
    samples[sampleOffset + 3] = saturation;
    samples[sampleOffset + 4] = high;
    sampleCount += 1;
  }
  if (sampleCount == 0) {
    return const <Color>[];
  }

  // Deterministic farthest-point initialization: start at the most vibrant
  // filtered pixel, then seed each next cluster at the pixel farthest from
  // the seeds so minority colors are represented alongside the dominant one.
  final centers = Float64List(_clusterLimit * 3);
  var centerCount = 0;
  void addCenter(double r, double g, double b) {
    final offset = centerCount * 3;
    centers[offset] = r;
    centers[offset + 1] = g;
    centers[offset + 2] = b;
    centerCount += 1;
  }

  var brightest = 0;
  var bestVibrancy = -1.0;
  for (var i = 0; i < sampleCount; i += 1) {
    final offset = i * 5;
    final saturation = samples[offset + 3];
    final vibrancy = saturation * saturation * samples[offset + 4];
    if (vibrancy > bestVibrancy) {
      bestVibrancy = vibrancy;
      brightest = i;
    }
  }
  final brightestOffset = brightest * 5;
  addCenter(
    samples[brightestOffset],
    samples[brightestOffset + 1],
    samples[brightestOffset + 2],
  );

  while (centerCount < _clusterLimit) {
    var bestDistanceSq = -1.0;
    var bestR = 0.0;
    var bestG = 0.0;
    var bestB = 0.0;
    for (var i = 0; i < sampleCount; i += 1) {
      final offset = i * 5;
      final r = samples[offset];
      final g = samples[offset + 1];
      final b = samples[offset + 2];
      var nearestSq = double.infinity;
      for (var c = 0; c < centerCount; c += 1) {
        final centerOffset = c * 3;
        final distanceSq = _weightedDistanceSq(
          r,
          g,
          b,
          centers[centerOffset],
          centers[centerOffset + 1],
          centers[centerOffset + 2],
        );
        if (distanceSq < nearestSq) {
          nearestSq = distanceSq;
        }
      }
      if (nearestSq > bestDistanceSq) {
        bestDistanceSq = nearestSq;
        bestR = r;
        bestG = g;
        bestB = b;
      }
    }
    if (bestDistanceSq <= 1e-6) {
      break;
    }
    addCenter(bestR, bestG, bestB);
  }

  final sums = Float64List(centerCount * 3);
  final counts = Int32List(centerCount);
  for (var iteration = 0; iteration < _kMeansIterations; iteration += 1) {
    sums.fillRange(0, centerCount * 3, 0);
    counts.fillRange(0, centerCount, 0);
    for (var i = 0; i < sampleCount; i += 1) {
      final offset = i * 5;
      final r = samples[offset];
      final g = samples[offset + 1];
      final b = samples[offset + 2];
      var nearest = 0;
      var nearestSq = double.infinity;
      for (var c = 0; c < centerCount; c += 1) {
        final centerOffset = c * 3;
        final distanceSq = _weightedDistanceSq(
          r,
          g,
          b,
          centers[centerOffset],
          centers[centerOffset + 1],
          centers[centerOffset + 2],
        );
        if (distanceSq < nearestSq) {
          nearestSq = distanceSq;
          nearest = c;
        }
      }
      counts[nearest] += 1;
      final sumOffset = nearest * 3;
      sums[sumOffset] += r;
      sums[sumOffset + 1] += g;
      sums[sumOffset + 2] += b;
    }
    var maxMoveSq = 0.0;
    for (var c = 0; c < centerCount; c += 1) {
      final count = counts[c];
      if (count == 0) {
        continue;
      }
      final centerOffset = c * 3;
      final sumOffset = c * 3;
      final nr = sums[sumOffset] / count;
      final ng = sums[sumOffset + 1] / count;
      final nb = sums[sumOffset + 2] / count;
      final moveSq = _weightedDistanceSq(
        nr,
        ng,
        nb,
        centers[centerOffset],
        centers[centerOffset + 1],
        centers[centerOffset + 2],
      );
      if (moveSq > maxMoveSq) {
        maxMoveSq = moveSq;
      }
      centers[centerOffset] = nr;
      centers[centerOffset + 1] = ng;
      centers[centerOffset + 2] = nb;
    }
    if (maxMoveSq <= 1e-6) {
      break;
    }
  }

  final clusterCounts = Int32List(centerCount);
  final clusterR = Float64List(centerCount);
  final clusterG = Float64List(centerCount);
  final clusterB = Float64List(centerCount);
  final clusterSat = Float64List(centerCount);
  final clusterVal = Float64List(centerCount);
  for (var i = 0; i < sampleCount; i += 1) {
    final offset = i * 5;
    final r = samples[offset];
    final g = samples[offset + 1];
    final b = samples[offset + 2];
    var nearest = 0;
    var nearestSq = double.infinity;
    for (var c = 0; c < centerCount; c += 1) {
      final centerOffset = c * 3;
      final distanceSq = _weightedDistanceSq(
        r,
        g,
        b,
        centers[centerOffset],
        centers[centerOffset + 1],
        centers[centerOffset + 2],
      );
      if (distanceSq < nearestSq) {
        nearestSq = distanceSq;
        nearest = c;
      }
    }
    clusterCounts[nearest] += 1;
    clusterR[nearest] += r;
    clusterG[nearest] += g;
    clusterB[nearest] += b;
    clusterSat[nearest] += samples[offset + 3];
    clusterVal[nearest] += samples[offset + 4];
  }

  final minCount = math.max(1, (pixelCount * _minClusterFraction).ceil());
  final clusters = <_PaletteCluster>[];
  for (var c = 0; c < centerCount; c += 1) {
    final count = clusterCounts[c];
    if (count == 0) {
      continue;
    }
    final saturation = clusterSat[c] / count;
    final value = clusterVal[c] / count;
    if (saturation < _minClusterSaturation || value < _minClusterValue) {
      continue;
    }
    clusters.add(
      _PaletteCluster(
        count: count,
        r: clusterR[c] / count,
        g: clusterG[c] / count,
        b: clusterB[c] / count,
        saturation: saturation,
        value: value,
      ),
    );
  }
  if (clusters.isEmpty) {
    return const <Color>[];
  }

  var background = clusters.first;
  for (var i = 1; i < clusters.length; i += 1) {
    if (clusters[i].count > background.count) {
      background = clusters[i];
    }
  }

  final scored = <_ScoredCluster>[];
  for (var index = 0; index < clusters.length; index += 1) {
    final cluster = clusters[index];
    if (cluster.count < minCount) {
      continue;
    }
    final population = cluster.count / sampleCount;
    final contrast = math.min(
      1.0,
      _weightedDistance(
            cluster.r,
            cluster.g,
            cluster.b,
            background.r,
            background.g,
            background.b,
          ) /
          255.0,
    );
    final vibrancy = cluster.saturation * cluster.value;
    final support = math.min(1.0, math.sqrt(population) * 2.0);
    final score = vibrancy * (0.65 + 0.35 * contrast) * (0.55 + 0.45 * support);
    final seed = _seedForCluster(cluster);
    final argb = seed.toARGB32();
    scored.add(
      _ScoredCluster(
        order: index,
        score: score,
        r: (argb >> 16) & 0xff,
        g: (argb >> 8) & 0xff,
        b: argb & 0xff,
      ),
    );
  }
  scored.sort((left, right) {
    final byScore = right.score.compareTo(left.score);
    return byScore != 0 ? byScore : left.order.compareTo(right.order);
  });

  final picked = <_ScoredCluster>[];
  final result = <Color>[];
  for (final candidate in scored) {
    final duplicate = picked.any(
      (other) =>
          _weightedDistance(
            candidate.r.toDouble(),
            candidate.g.toDouble(),
            candidate.b.toDouble(),
            other.r.toDouble(),
            other.g.toDouble(),
            other.b.toDouble(),
          ) <
          _minAccentDistance,
    );
    if (duplicate) {
      continue;
    }
    picked.add(candidate);
    result.add(Color.fromARGB(255, candidate.r, candidate.g, candidate.b));
    if (result.length == max) {
      break;
    }
  }
  return result;
}

Color _seedForCluster(_PaletteCluster cluster) {
  final mean = Color.fromARGB(
    255,
    cluster.r.round().clamp(0, 255),
    cluster.g.round().clamp(0, 255),
    cluster.b.round().clamp(0, 255),
  );
  final hue = HSVColor.fromColor(mean).hue;
  final saturation = cluster.saturation
      .clamp(_seedSaturationMin, _seedSaturationMax)
      .toDouble();
  return HSVColor.fromAHSV(1.0, hue, saturation, _seedValue).toColor();
}

double _weightedDistanceSq(
  double r1,
  double g1,
  double b1,
  double r2,
  double g2,
  double b2,
) {
  final dr = r1 - r2;
  final dg = g1 - g2;
  final db = b1 - b2;
  return 2.0 * dr * dr + 4.0 * dg * dg + 3.0 * db * db;
}

double _weightedDistance(
  double r1,
  double g1,
  double b1,
  double r2,
  double g2,
  double b2,
) => math.sqrt(_weightedDistanceSq(r1, g1, b1, r2, g2, b2));

const int _clusterLimit = 16;
const int _kMeansIterations = 10;
const double _minPixelSaturation = 0.15;
const double _minPixelValue = 0.12;
const double _minClusterSaturation = 0.20;
const double _minClusterValue = 0.15;
const double _minClusterFraction = 0.002;
const double _minAccentDistance = 40.0;
const double _seedSaturationMin = 0.35;
const double _seedSaturationMax = 0.74;
const double _seedValue = 0.65;

class _PaletteCluster {
  const _PaletteCluster({
    required this.count,
    required this.r,
    required this.g,
    required this.b,
    required this.saturation,
    required this.value,
  });

  final int count;
  final double r;
  final double g;
  final double b;
  final double saturation;
  final double value;
}

class _ScoredCluster {
  const _ScoredCluster({
    required this.order,
    required this.score,
    required this.r,
    required this.g,
    required this.b,
  });

  final int order;
  final double score;
  final int r;
  final int g;
  final int b;
}

/// The candidate closest in hue to [target], or null when there are none.
Color? closestAccentCandidate(List<Color> candidates, Color target) {
  if (candidates.isEmpty) {
    return null;
  }
  final targetHue = HSVColor.fromColor(target).hue;
  Color best = candidates.first;
  var bestDistance = double.infinity;
  for (final candidate in candidates) {
    final hue = HSVColor.fromColor(candidate).hue;
    final distance = (hue - targetHue).abs();
    final wrapped = math.min(distance, 360.0 - distance);
    if (wrapped < bestDistance) {
      bestDistance = wrapped;
      best = candidate;
    }
  }
  return best;
}
