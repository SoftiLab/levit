import 'package:levit_dart_core/levit_testing.dart';
import 'package:test/test.dart';

class _Editor extends LevitController {
  final draft = ''.lx;
  var releases = 0;

  @override
  void onInit() {
    super.onInit();
    own(Object(), dispose: (_) {
      releases++;
    });
    throw StateError('Editor unavailable');
  }
}

void main() {
  test('failed factory controllers release owned and auto-linked resources',
      () async {
    final harness = LevitTestScope();
    addTearDown(harness.close);
    final editors = <_Editor>[];
    harness.lazyPut(() {
      final editor = _Editor();
      editors.add(editor);
      return editor;
    }, isFactory: true);
    for (var i = 0; i < 3; i++) {
      expect(() => harness.find<_Editor>(), throwsStateError);
    }
    await harness.settle();
    for (final editor in editors) {
      expect(editor.isDisposed, isTrue);
      expect(editor.draft.isDisposed, isTrue);
      expect(editor.releases, 1);
    }
    await harness.close();
    expect(editors.map((editor) => editor.releases), [1, 1, 1]);
  });
}
