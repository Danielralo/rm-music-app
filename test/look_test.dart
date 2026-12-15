import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:musica_casa/ui/look.dart';

void main() {
  // En la PC el fondo del menú va dentro de una fila (Row), que no le da
  // ancho fijo: el fondo debe tomar el ancho del menú y no pedir infinito.
  testWidgets('el fondo del menú de la PC cabe en una fila', (tester) async {
    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(colorScheme: neonScheme()),
      home: Scaffold(
        body: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          PcSideBackground(
            child: NavigationRail(
              extended: true,
              backgroundColor: Colors.transparent,
              selectedIndex: 0,
              destinations: const [
                NavigationRailDestination(icon: Icon(Icons.music_note), label: Text('Canciones')),
                NavigationRailDestination(icon: Icon(Icons.search), label: Text('Buscar')),
              ],
            ),
          ),
          const Expanded(child: Placeholder()),
        ]),
      ),
    ));
    expect(tester.takeException(), isNull);
    final size = tester.getSize(find.byType(PcSideBackground));
    expect(size.width, lessThan(400));
    expect(size.height, 900);
  });
}
