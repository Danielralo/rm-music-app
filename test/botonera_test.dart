import 'package:flutter_test/flutter_test.dart';
import 'package:musica_casa/state/botonera.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('ordenar los botones de la botonera', () async {
    SharedPreferences.setMockInitialValues({});
    final b = Botonera.instance;
    b.pads
      ..clear()
      ..addAll([
        Pad(id: 'a', name: 'A', file: 'a.mp3'),
        Pad(id: 'b', name: 'B', file: 'b.mp3'),
        Pad(id: 'c', name: 'C', file: 'c.mp3'),
      ]);
    // como ReorderableListView: llevar el primero al final
    await b.move(0, 3);
    expect(b.pads.map((p) => p.id), ['b', 'c', 'a']);
    await b.move(2, 0);
    expect(b.pads.map((p) => p.id), ['a', 'b', 'c']);

    final saved = (await SharedPreferences.getInstance()).getString('botonera_pads');
    expect(saved, contains('"id":"a"'));
  });
}
