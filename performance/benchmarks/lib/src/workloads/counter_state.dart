import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Mutable integer state for the BLoC implementations.
class CounterCubit extends Cubit<int> {
  CounterCubit([super.initialState = 0]);

  void increment() => emit(state + 1);

  void update(int value) => emit(value);
}

/// Mutable integer state for the Riverpod implementations.
class CounterNotifier extends Notifier<int> {
  CounterNotifier([this._initial = 0]);

  final int _initial;

  @override
  int build() => _initial;

  void increment() => state++;

  void update(int value) => state = value;
}

typedef CounterProvider = NotifierProvider<CounterNotifier, int>;

/// Creates an independent [CounterNotifier] provider.
CounterProvider counterProvider([int initial = 0]) =>
    CounterProvider(() => CounterNotifier(initial));
