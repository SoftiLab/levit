import 'package:levit/levit.dart';

Future<void> main() async {
  // `levit` exposes reactive, scope, and dart-core APIs from one import.
  final count = 0.lx;
  count.addListener(() {
    print('Count changed: ${count.value}');
  });

  count.value++;
  await count.dispose();
}
