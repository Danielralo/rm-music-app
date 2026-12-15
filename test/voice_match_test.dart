import 'package:flutter_test/flutter_test.dart';
import 'package:musica_casa/api/models.dart';
import 'package:musica_casa/state/music_match.dart';

var _n = 0;
Song s(String title, String artist) => Song(id: '${_n++}', title: title, artist: artist);

void main() {
  final lib = [
    s('Disfrute Engañarte', 'La Adictiva Banda San José de Mesillas'),
    s('Mi Princesa', 'Remmy Valenzuela'),
    s('Treinta Cartas', 'Remmy Valenzuela'),
    s('Agua de Horchata', 'Neton Vega, Rey Quinto'),
    s('Mi Cama Huele a Ti', 'Neton Vega'),
    s('Un X100to', 'Grupo Frontera, Bad Bunny'),
    s('Ya Acabó', 'Grupo Firme'),
    s('El Tóxico', 'Grupo Firme'),
    s('Tu Name', 'Grupo Frontera'),
    s('Obsesión', 'La Obsesión'),
    s('Ojos Negros', 'La Obsesión'),
    s('La Obsesión', 'Yeyo'),
    s('Mi Obsesión', 'Palomo'),
    s('AGUA SALADA', 'Los Tigres del Norte'),
    s('Jefe de Jefes', 'Los Tigres del Norte'),
    s('Aguanta Corazón', 'Los Invasores de Nuevo León'),
    s('Laura', 'Los Invasores de Nuevo León'),
  ];
  final m = MusicMatch(lib);
  String r(String q) {
    final h = m.find(q);
    if (h == null) return '-';
    return h.song != null ? 'cancion:${h.song!.title}' : 'artista:${h.artist}';
  }

  test('artistas', () {
    expect(r('la obsesion'), 'artista:La Obsesión');
    expect(r('grupo firme'), 'artista:Grupo Firme');
    expect(r('firme'), 'artista:Grupo Firme');
    expect(r('neton vega'), 'artista:Neton Vega');
    expect(r('neto vega'), 'artista:Neton Vega'); // mal entendido
    expect(r('remi valenzuela'), 'artista:Remmy Valenzuela');
    expect(r('tigres del norte'), 'artista:Los Tigres del Norte');
    expect(r('los invasores de nuevo leon'), 'artista:Los Invasores de Nuevo León');
    expect(r('la adictiva'), 'artista:La Adictiva Banda San José de Mesillas');
    expect(r('algo de grupo frontera por favor'), 'artista:Grupo Frontera');
  });
  test('canciones', () {
    expect(r('la obsesion de yeyo'), 'cancion:La Obsesión');
    expect(r('mi obsesion de palomo'), 'cancion:Mi Obsesión');
    expect(r('agua salada'), 'cancion:AGUA SALADA');
    expect(r('jefe de jefes'), 'cancion:Jefe de Jefes');
    expect(r('aguanta corazon'), 'cancion:Aguanta Corazón');
    expect(r('el toxico'), 'cancion:El Tóxico');
    expect(r('qwertyuiop'), '-');
  });
}
