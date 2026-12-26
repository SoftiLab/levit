import 'package:levit_reactive/levit_reactive.dart';

Future<void> main() async {
  // 1. Create a reactive variable.
  final count = 0.lx;

  // 2. Create a derived computed value.
  final doubleCount = LxComputed(() => count() * 2);

  // 3. Observe synchronous changes.
  void listener() {
    print('Count: ${count()}, Double: ${doubleCount()}');
  }

  doubleCount.addListener(listener);

  // 4. Update state.
  print('Incrementing...');
  count.value++; // Prints: Count: 1, Double: 2

  print('Incrementing again...');
  count.value++; // Prints: Count: 2, Double: 4

  // 5. Build an async computation (read dependencies before awaiting).
  final asyncValue = LxComputed.async(() async {
    final current = count();
    final doubled = doubleCount();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    return current * 10 + doubled;
  });

  // Wait for the initial async computation, then trigger an update.
  final initial = await asyncValue.wait;
  print('Initial async result: $initial');

  count.value++;
  final updated = await asyncValue.wait;
  print('Updated async result: $updated (status: ${asyncValue.status})');

  // 6. Explicitly close owned reactives in reverse dependency order.
  doubleCount.removeListener(listener);
  await asyncValue.dispose();
  await doubleCount.dispose();
  await count.dispose();
}
