import 'dart:async';
import 'dart:collection';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:levit_flutter/levit_flutter.dart';
import 'package:levit_flutter/tasks.dart';
import 'package:image/image.dart' as img;

/// Uploads and thumbnails share two CPU slots, independent of upload admission.
class PhotoResizer extends LevitController {
  PhotoResizer({this.render = renderPhoto});
  final LevitIsolateTask<(Uint8List, int), Uint8List?> render;
  final _waiting = Queue<Completer<void>>();
  int _available = 2;

  Future<void> _acquire(LevitTaskContext owner) async {
    owner.throwIfCancelled();
    if (_available > 0) {
      _available--;
      return;
    }
    final permit = Completer<void>();
    _waiting.addLast(permit);
    await Future.any([permit.future, owner.cancelled]);
    if (!permit.isCompleted) {
      _waiting.remove(permit);
      owner.throwIfCancelled();
    }
  }

  Future<Uint8List> resize(
    Uint8List bytes,
    int edge,
    LevitTaskContext owner, {
    double progressStart = 0,
    double progressEnd = 1,
  }) async {
    await _acquire(owner);
    try {
      final jpeg = await owner.offload(
        render,
        (bytes, edge),
        progressStart: progressStart,
        progressEnd: progressEnd,
      );
      if (jpeg == null) {
        throw const FormatException('Choose a readable JPEG or PNG photo');
      }
      return jpeg;
    } finally {
      if (_waiting.isEmpty) {
        _available++;
      } else {
        _waiting.removeFirst().complete();
      }
    }
  }
}

/// Returns a JPEG without source metadata. The white canvas also flattens alpha.
Future<Uint8List?> renderPhoto(
  (Uint8List, int) input,
  LevitIsolateTaskContext ctx,
) async {
  final (bytes, edge) = input;
  final decoder = img.JpegDecoder().isValidFile(bytes)
      ? img.JpegDecoder()
      : img.PngDecoder();
  if (!decoder.isValidFile(bytes)) return null;
  final decoded = decoder.decode(bytes, frame: 0);
  if (decoded == null) return null;
  // Let the isolate receive cancellation between synchronous codec operations.
  ctx.reportProgress(1 / 3);
  await Future<void>.delayed(Duration.zero);
  ctx.throwIfCancelled();
  var image = img.bakeOrientation(decoded);
  if (image.width > edge || image.height > edge) {
    final scale = edge / math.max(image.width, image.height);
    image = img.copyResize(
      image,
      width: math.max(1, (image.width * scale).round()),
      height: math.max(1, (image.height * scale).round()),
      interpolation: img.Interpolation.average,
    );
  }
  ctx.reportProgress(2 / 3);
  await Future<void>.delayed(Duration.zero);
  ctx.throwIfCancelled();
  final canvas = img.Image(width: image.width, height: image.height)
    ..clear(img.ColorRgb8(255, 255, 255));
  img.compositeImage(canvas, image);
  return img.encodeJpg(canvas, quality: 85);
}
