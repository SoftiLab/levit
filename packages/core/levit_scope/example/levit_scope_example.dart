import 'package:levit_scope/levit_scope.dart';

abstract interface class QueryRunner {
  void query(String sql);
}

final class DatabaseService extends LevitScopeDisposable
    implements QueryRunner {
  bool connected = false;

  @override
  void onInit() {
    print('DatabaseService: Initializing...');
    connected = true;
  }

  @override
  Future<void> onClose() async {
    await Future<void>.delayed(const Duration(milliseconds: 10));
    print('DatabaseService: Closed.');
    connected = false;
  }

  @override
  void query(String sql) {
    if (!connected) throw StateError('Database not connected');
    print('DatabaseService: Executing "$sql"');
  }
}

class UserRepository {
  UserRepository(this.db);

  final QueryRunner db;

  void findUser(int id) {
    db.query('SELECT * FROM users WHERE id = $id');
  }
}

Future<void> main() async {
  // 1. Create a root scope and bind one singleton under an interface alias.
  final appScope = LevitScope.root('app');
  appScope.put(() => DatabaseService());
  appScope.bindExisting<QueryRunner, DatabaseService>();

  // 2. Create an owned child scope for a feature or request.
  final requestScope = appScope.createScope('request');
  requestScope.lazyPut(() => UserRepository(Ls.find<QueryRunner>()));

  // 3. Resolve inside the child scope's Zone.
  requestScope.run(() {
    final repo = Ls.find<UserRepository>();
    repo.findUser(42);
  });

  // 4. Disposing appScope closes owned child scopes first, then parent deps.
  await appScope.dispose();
}
