import 'package:file_selector/file_selector.dart';
import 'package:sembast_web/sembast_web.dart';
import 'repository.dart';

Future<WorkRepository> openWorkspace({String name = 'workspace'}) =>
    LocalRepository.open(databaseFactoryWeb, 'field-desk-$name');
Future<bool> deliverReport(XFile file) async {
  await file.saveTo(file.name);
  return true;
}
