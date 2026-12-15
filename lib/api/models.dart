int _int(dynamic v) => v is int ? v : int.tryParse('${v ?? ''}') ?? 0;
String _str(dynamic v) => v == null ? '' : '$v';

String _genre(Map<String, dynamic> j) {
  final g = _str(j['genre']);
  if (g.isNotEmpty) return g;
  final list = j['genres'];
  if (list is List && list.isNotEmpty) return _str((list.first as Map)['name']);
  return '';
}

double? _gain(Map<String, dynamic> j, String key) {
  final rg = j['replayGain'];
  if (rg is! Map) return null;
  final v = rg[key];
  if (v is num) return v == 0 ? null : v.toDouble();
  return null;
}

class Song {
  final String id;
  final String title;
  final String artist;
  final String artistId;
  final String album;
  final String albumId;
  final String coverArt;
  final int duration; // segundos
  final int track;
  final String suffix;
  final int size;
  final int playCount;
  final String created;
  final String starred;
  final String genre;
  final int year;
  final int bpm;
  final double? trackGain; // ReplayGain en dB (null = sin dato)
  final double? albumGain;

  const Song({
    required this.id,
    required this.title,
    this.artist = '',
    this.artistId = '',
    this.album = '',
    this.albumId = '',
    this.coverArt = '',
    this.duration = 0,
    this.track = 0,
    this.suffix = 'mp3',
    this.size = 0,
    this.playCount = 0,
    this.created = '',
    this.starred = '',
    this.genre = '',
    this.year = 0,
    this.bpm = 0,
    this.trackGain,
    this.albumGain,
  });

  factory Song.fromJson(Map<String, dynamic> j) => Song(
        id: _str(j['id']),
        title: _str(j['title']).isEmpty ? 'Sin título' : _str(j['title']),
        artist: _str(j['artist']),
        artistId: _str(j['artistId']),
        album: _str(j['album']),
        albumId: _str(j['albumId']),
        coverArt: _str(j['coverArt']),
        duration: _int(j['duration']),
        track: _int(j['track']),
        suffix: _str(j['suffix']).isEmpty ? 'mp3' : _str(j['suffix']),
        size: _int(j['size']),
        playCount: _int(j['playCount']),
        created: _str(j['created']),
        starred: _str(j['starred']),
        genre: _genre(j),
        year: _int(j['year']),
        bpm: _int(j['bpm']),
        trackGain: _gain(j, 'trackGain'),
        albumGain: _gain(j, 'albumGain'),
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'artist': artist,
        'artistId': artistId,
        'album': album,
        'albumId': albumId,
        'coverArt': coverArt,
        'duration': duration,
        'track': track,
        'suffix': suffix,
        'size': size,
        'playCount': playCount,
        'created': created,
        'starred': starred,
        'genre': genre,
        'year': year,
        'bpm': bpm,
        if (trackGain != null || albumGain != null)
          'replayGain': {'trackGain': trackGain, 'albumGain': albumGain},
      };
}

/// Una biblioteca de Navidrome (carpeta de música). El admin ve varias.
class MusicFolder {
  final String id;
  final String name;
  const MusicFolder(this.id, this.name);

  factory MusicFolder.fromJson(Map<String, dynamic> j) =>
      MusicFolder(_str(j['id']), _str(j['name']));

  Map<String, dynamic> toJson() => {'id': id, 'name': name};
}

class Album {
  final String id;
  final String name;
  final String artist;
  final String artistId;
  final String coverArt;
  final int songCount;
  final int year;
  final List<Song> songs;

  const Album({
    required this.id,
    required this.name,
    this.artist = '',
    this.artistId = '',
    this.coverArt = '',
    this.songCount = 0,
    this.year = 0,
    this.songs = const [],
  });

  factory Album.fromJson(Map<String, dynamic> j) => Album(
        id: _str(j['id']),
        name: _str(j['name'] ?? j['title']),
        artist: _str(j['artist']),
        artistId: _str(j['artistId']),
        coverArt: _str(j['coverArt']),
        songCount: _int(j['songCount']),
        year: _int(j['year']),
        songs: ((j['song'] as List?) ?? [])
            .map((e) => Song.fromJson(e as Map<String, dynamic>))
            .toList(),
      );
}

class Artist {
  final String id;
  final String name;
  final int albumCount;
  final String coverArt;
  final List<Album> albums;

  const Artist({
    required this.id,
    required this.name,
    this.albumCount = 0,
    this.coverArt = '',
    this.albums = const [],
  });

  factory Artist.fromJson(Map<String, dynamic> j) => Artist(
        id: _str(j['id']),
        name: _str(j['name']),
        albumCount: _int(j['albumCount']),
        coverArt: _str(j['coverArt']),
        albums: ((j['album'] as List?) ?? [])
            .map((e) => Album.fromJson(e as Map<String, dynamic>))
            .toList(),
      );
}

class Playlist {
  final String id;
  final String name;
  final int songCount;
  final int duration;
  final String coverArt;
  final String owner;
  final bool shared; // la ven los demás perfiles
  final List<Song> songs;

  const Playlist({
    required this.id,
    required this.name,
    this.songCount = 0,
    this.duration = 0,
    this.coverArt = '',
    this.owner = '',
    this.shared = false,
    this.songs = const [],
  });

  factory Playlist.fromJson(Map<String, dynamic> j) => Playlist(
        id: _str(j['id']),
        name: _str(j['name']),
        shared: j['public'] == true,
        songCount: _int(j['songCount']),
        duration: _int(j['duration']),
        coverArt: _str(j['coverArt']),
        owner: _str(j['owner']),
        songs: ((j['entry'] as List?) ?? [])
            .map((e) => Song.fromJson(e as Map<String, dynamic>))
            .toList(),
      );
}

class SearchResult {
  final List<Artist> artists;
  final List<Album> albums;
  final List<Song> songs;
  const SearchResult(this.artists, this.albums, this.songs);
  bool get isEmpty => artists.isEmpty && albums.isEmpty && songs.isEmpty;
}

String formatDuration(int seconds) {
  final h = seconds ~/ 3600;
  final m = (seconds % 3600) ~/ 60;
  final s = seconds % 60;
  final ss = s.toString().padLeft(2, '0');
  if (h > 0) return '$h:${m.toString().padLeft(2, '0')}:$ss';
  return '$m:$ss';
}

/// Canción en la papelera del servidor.
class TrashItem {
  final String item, title, artist, file, user, date;
  final int daysLeft;
  const TrashItem(this.item, this.title, this.artist, this.file, this.user, this.date, this.daysLeft);

  factory TrashItem.fromJson(Map<String, dynamic> j) {
    final file = '${j['file'] ?? ''}';
    // las borradas antes de esta versión no guardaban título: se saca del archivo
    var title = '${j['title'] ?? ''}';
    if (title.isEmpty) {
      title = file.split('/').last.replaceFirst(RegExp(r'\.[^.]+$'), '')
          .replaceFirst(RegExp(r'^\d+[ .\-_]+'), '');
    }
    return TrashItem('${j['item']}', title, '${j['artist'] ?? ''}', file, '${j['user'] ?? ''}',
        '${j['date'] ?? ''}', _int(j['days_left']));
  }

  /// "2026-12-01_100000" → "1 dic"
  String get when {
    final m = RegExp(r'^(\d{4})-(\d{2})-(\d{2})').firstMatch(date);
    if (m == null) return date;
    const months = ['ene', 'feb', 'mar', 'abr', 'may', 'jun', 'jul', 'ago', 'sep', 'oct', 'nov', 'dic'];
    return '${int.parse(m.group(3)!)} ${months[int.parse(m.group(2)!) - 1]}';
  }
}

/// Canción de "De los dos": quién la agregó y cuándo.
class TogetherEntry {
  final String id, by, at;
  const TogetherEntry(this.id, this.by, this.at);
  factory TogetherEntry.fromJson(Map<String, dynamic> j) =>
      TogetherEntry('${j['id']}', '${j['by'] ?? ''}', '${j['at'] ?? ''}');
}

/// Una línea de letra sincronizada: empieza en [ms].
class LyricLine {
  final int ms;
  final String text;
  const LyricLine(this.ms, this.text);

  /// Lee el formato .lrc: "[01:23.45] texto".
  static List<LyricLine> parseLrc(String lrc) {
    final re = RegExp(r'\[(\d+):(\d+(?:[.:]\d+)?)\]');
    final out = <LyricLine>[];
    for (final raw in lrc.split('\n')) {
      final tags = re.allMatches(raw).toList();
      if (tags.isEmpty) continue;
      final text = raw.substring(tags.last.end).trim();
      for (final m in tags) {
        final min = int.parse(m.group(1)!);
        final sec = double.parse(m.group(2)!.replaceAll(':', '.'));
        out.add(LyricLine(((min * 60 + sec) * 1000).round(), text));
      }
    }
    out.sort((a, b) => a.ms.compareTo(b.ms));
    return out;
  }
}
