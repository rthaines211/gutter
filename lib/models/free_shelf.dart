import 'creator.dart';

/// The "Free classics" feed: public-domain comics the app downloads straight
/// into the "On this device" library. Hosted at [freeShelfFeedUrl] on
/// getgutter.app, with a bundled copy as the first-launch fallback. The
/// format is in `docs/free-shelf/feed.md`.
class FreeShelfFeed {
  /// The newest `schema` this build reads. A newer feed is refused (the
  /// cached or bundled copy shows instead), so bump it only for breaking
  /// changes; new optional fields don't need a bump.
  static const supportedSchema = 1;

  final int schema;
  final String title;
  final String? blurb;

  /// Sections in feed order, each holding only the books that can be
  /// downloaded ([FreeBook.available]); sections left empty are dropped.
  final List<FreeShelfSection> sections;

  const FreeShelfFeed({
    required this.schema,
    required this.title,
    this.blurb,
    required this.sections,
  });

  /// Every listed book, in shelf order.
  Iterable<FreeBook> get books => sections.expand((s) => s.books);

  /// Throws [FormatException] for a feed this build can't read.
  factory FreeShelfFeed.fromJson(Map<String, dynamic> json) {
    final schema = (json['schema'] as num?)?.toInt();
    if (schema == null || schema < 1 || schema > supportedSchema) {
      throw FormatException('Unsupported free shelf schema: $schema');
    }
    final byId = <String, FreeBook>{};
    for (final raw in json['items'] as List<dynamic>? ?? const []) {
      try {
        final book = FreeBook.fromJson(raw as Map<String, dynamic>);
        if (book.available) byId.putIfAbsent(book.id, () => book);
      } catch (_) {
        // One malformed entry hides that book, not the shelf.
      }
    }
    final sections = <FreeShelfSection>[];
    for (final raw in json['sections'] as List<dynamic>? ?? const []) {
      if (raw is! Map<String, dynamic>) continue;
      final books = [
        for (final id in raw['items'] as List<dynamic>? ?? const [])
          if (byId[id] case final book?) book,
      ];
      if (books.isEmpty) continue;
      sections.add(FreeShelfSection(
        id: raw['id'] as String? ?? '',
        title: raw['title'] as String? ?? '',
        books: books,
      ));
    }
    return FreeShelfFeed(
      schema: schema,
      title: (json['title'] as String?)?.trim().isNotEmpty == true
          ? json['title'] as String
          : 'Free classics',
      blurb: json['blurb'] as String?,
      sections: sections,
    );
  }
}

class FreeShelfSection {
  final String id;
  final String title;
  final List<FreeBook> books;
  const FreeShelfSection(
      {required this.id, required this.title, required this.books});
}

class FreeBook {
  /// Stable slug, unique in the feed.
  final String id;
  final String series;

  /// Issue number as text ("12"); null for a one-shot.
  final String? number;
  final int? year;
  final String? publisher;

  /// One line about the book ("Wally Wood cover").
  final String? blurb;
  final String? cover;

  /// The CBZ. Only https downloads are listed.
  final String download;
  final int? sizeBytes;
  final int? pages;

  /// Who scanned and edited it, as role/name pairs ("scan", "Geo"). Shown
  /// on the shelf and saved with the comic, so the reader's Credits sheet
  /// lists them too.
  final List<Creator> credits;

  /// Where the scan comes from ("Digital Comic Museum") and its page there.
  final String? sourceName;
  final String? sourceUrl;

  /// The feed's off switch for one book.
  final bool active;

  const FreeBook({
    required this.id,
    required this.series,
    this.number,
    this.year,
    this.publisher,
    this.blurb,
    this.cover,
    required this.download,
    this.sizeBytes,
    this.pages,
    this.credits = const [],
    this.sourceName,
    this.sourceUrl,
    this.active = true,
  });

  factory FreeBook.fromJson(Map<String, dynamic> json) {
    final source = json['source'];
    String? text(Object? v) =>
        v is String && v.trim().isNotEmpty ? v.trim() : null;
    return FreeBook(
      id: json['id'] as String,
      series: (json['series'] as String).trim(),
      number: text(json['number']?.toString()),
      year: (json['year'] as num?)?.toInt(),
      publisher: text(json['publisher']),
      blurb: text(json['blurb']),
      cover: text(json['cover']),
      download: text(json['download']) ?? '',
      sizeBytes: (json['size_bytes'] as num?)?.toInt(),
      pages: (json['pages'] as num?)?.toInt(),
      credits: [
        for (final c in json['credits'] as List<dynamic>? ?? const [])
          if (c is Map<String, dynamic>)
            Creator(
                name: (c['name'] as String? ?? '').trim(),
                role: (c['role'] as String? ?? '').trim()),
      ].where((c) => c.name.isNotEmpty && c.role.isNotEmpty).toList(),
      sourceName: source is Map<String, dynamic> ? text(source['name']) : null,
      sourceUrl: source is Map<String, dynamic> ? text(source['url']) : null,
      active: json['active'] as bool? ?? true,
    );
  }

  /// Listed only when it's switched on and downloads over https.
  bool get available {
    if (!active || series.isEmpty) return false;
    final u = Uri.tryParse(download);
    return u != null && u.scheme == 'https' && u.host.isNotEmpty;
  }

  /// "Young Romance #1", or the series alone for a one-shot.
  String get title => number == null ? series : '$series #$number';

  /// "Prize · 1947"
  String get subtitle =>
      [if (publisher case final p?) p, if (year case final y?) '$y']
          .join(' · ');

  /// "Scan: Rangerhouse · Edits: Yoc · Collection: JVJ · via Digital Comic
  /// Museum"
  String get creditLine => [
        for (final c in credits) '${_cap(c.role)}: ${c.name}',
        if (sourceName != null) 'via $sourceName',
      ].join(' · ');

  /// What the comic's metadata.json keeps, so the Credits sheet and issue
  /// info can show it after the download.
  Map<String, dynamic> get importMetadata => {
        'free_shelf_id': id,
        if (publisher != null) 'publisher': publisher,
        if (year != null) 'year': year,
        'credits': [
          for (final c in credits) {'role': c.role, 'name': c.name},
          if (sourceName != null) {'role': 'source', 'name': sourceName},
        ],
        if (sourceUrl != null) 'source_url': sourceUrl,
      };

  /// The name the download is saved under. The import reads the series and
  /// issue number from it ([parseComicFileName]): "Young Romance 1.cbz".
  String get fileName {
    final safe = series.replaceAll(RegExp(r'[/\\:*?"<>|()\[\]#]'), ' ');
    final name = number == null ? safe : '$safe $number';
    return '${name.replaceAll(RegExp(r'\s+'), ' ').trim()}.cbz';
  }

  static String _cap(String s) =>
      s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);
}
