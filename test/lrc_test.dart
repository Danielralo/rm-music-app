import 'package:flutter_test/flutter_test.dart';
import 'package:musica_casa/api/models.dart';

void main() {
  test('lee letras .lrc', () {
    final l = LyricLine.parseLrc('[ar:Grupo Firme]\n[00:12.50] Primera línea\n[01:02.00][02:10.25]Coro\n[00:20.3]Segunda\n');
    expect(l.map((x) => x.ms).toList(), [12500, 20300, 62000, 130250]);
    expect(l.map((x) => x.text).toList(), ['Primera línea', 'Segunda', 'Coro', 'Coro']);
  });
}
