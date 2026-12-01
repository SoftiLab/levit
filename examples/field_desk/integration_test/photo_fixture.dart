import 'dart:async';
import 'dart:typed_data';
import 'package:file_selector/file_selector.dart';
import 'package:image/image.dart' as img;

/// Actual PNG files passed through the same queue as the native file chooser.
XFile evidencePhoto(String name) => XFile.fromData(
  img.encodePng(
    img.Image(width: 12, height: 8)..clear(img.ColorRgb8(26, 88, 132)),
  ),
  name: name,
  path: name,
  mimeType: 'image/png',
);

class HeldEvidencePhoto extends XFile {
  HeldEvidencePhoto(String name) : super(name);
  final started = Completer<void>();
  final release = Completer<void>();

  @override
  Future<Uint8List> readAsBytes() async {
    started.complete();
    await release.future;
    return evidencePhoto(name).readAsBytes();
  }
}
