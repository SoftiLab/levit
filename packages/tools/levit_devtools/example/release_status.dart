import 'package:levit_devtools/levit_devtools.dart';

/// Native release monitoring stays off unless this private build opts in.
/// No VM service or relay credentials are required for a local snapshot.
Future<void> main() async {
  await LevitDevTools.attach(
    allowInRelease: const bool.fromEnvironment('INTERNAL_MONITORING'),
    historyCapacity: 0,
  );
  try {
    final status = await LevitDevTools.status();
    print(status);
  } finally {
    await LevitDevTools.detach();
  }
}
