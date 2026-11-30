import 'dart:js_interop';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:web/web.dart' as web;
import 'package:levit_flutter/levit_flutter.dart';

/// Chrome decodes with image orientation and encodes asynchronously.
class PhotoResizer extends LevitController {
  Future<Uint8List> resize(
    Uint8List bytes,
    int edge,
    LevitTaskContext owner, {
    double progressStart = 0,
    double progressEnd = 1,
  }) async {
    owner.throwIfCancelled();
    return _resizePhoto(bytes, edge);
  }
}

Future<Uint8List> _resizePhoto(Uint8List bytes, int edge) async {
  final jpeg =
      bytes.length >= 3 &&
      bytes[0] == 255 &&
      bytes[1] == 216 &&
      bytes[2] == 255;
  const png = [137, 80, 78, 71, 13, 10, 26, 10];
  if (!jpeg &&
      (bytes.length < png.length ||
          !png.indexed.every((v) => bytes[v.$1] == v.$2))) {
    throw const FormatException('Choose a JPEG or PNG photo');
  }
  final blob = web.Blob([bytes.toJS].toJS);
  final image = await web.window.createImageBitmap(blob).toDart;
  try {
    final scale = math.min(1.0, edge / math.max(image.width, image.height));
    final w = math.max(1, (image.width * scale).round());
    final h = math.max(1, (image.height * scale).round());
    final canvas = web.OffscreenCanvas(w, h);
    final context =
        canvas.getContext('2d')! as web.OffscreenCanvasRenderingContext2D;
    context.fillStyle = 'white'.toJS;
    context.fillRect(0, 0, w, h);
    context.drawImage(image, 0, 0, w, h);
    final result = await canvas
        .convertToBlob(
          web.ImageEncodeOptions(type: 'image/jpeg', quality: 0.85),
        )
        .toDart;
    return (await result.arrayBuffer().toDart).toDart.asUint8List();
  } finally {
    image.close();
  }
}
