// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:levit_flutter/levit_flutter.dart';

void main() {
  runApp(const MaterialApp(home: OrdersHome()));
}

class OrdersRepository implements LevitDisposable {
  final _orders = ['Inspect the pump'];

  String get nextOrder => _orders.first;

  @override
  void dispose() => _orders.clear();
}

class OrdersHome extends StatefulWidget {
  const OrdersHome({super.key, this.createRepository = OrdersRepository.new});
  final OrdersRepository Function() createRepository;

  @override
  State<OrdersHome> createState() => _OrdersHomeState();
}

class _OrdersHomeState extends State<OrdersHome> {
  late final OrdersRepository repository;

  @override
  void initState() {
    super.initState();
    repository = widget.createRepository();
  }

  @override
  void dispose() {
    repository.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        body: Center(
          child: FilledButton(
            onPressed: () => Navigator.of(context).push<void>(
              MaterialPageRoute(builder: (_) => OrdersFeature(repository)),
            ),
            child: const Text('Open orders'),
          ),
        ),
      );
}

class OrdersController extends LevitController {
  OrdersController(this.repository);
  final OrdersRepository repository;

  String get nextOrder => repository.nextOrder;
}

class OrdersFeature extends StatelessWidget {
  const OrdersFeature(this.repository, {super.key});
  final OrdersRepository repository;

  @override
  Widget build(BuildContext context) => LScopedView<OrdersController>.put(
        () => OrdersController(repository),
        builder: (_, controller) => Scaffold(
          appBar: AppBar(title: const Text('Next order')),
          body: Center(child: Text(controller.nextOrder)),
        ),
      );
}
