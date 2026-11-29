import 'dart:io';
import 'package:file_selector/file_selector.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sembast/sembast_io.dart';
import 'repository.dart';

Future<WorkRepository> openWorkspace({String name = 'workspace'}) async {
  final dir = await getApplicationSupportDirectory();
  await dir.create(recursive: true);
  return LocalRepository.open(databaseFactoryIo, '${dir.path}/$name.db');
}

Future<bool> deliverReport(XFile file) async {
  final target = await getSaveLocation(suggestedName: file.name);
  if (target == null) return false;
  await File(target.path).writeAsBytes(await file.readAsBytes(), flush: true);
  return true;
}
