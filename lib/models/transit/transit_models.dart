import 'package:flutter/material.dart';

import 'package:thestia/utils/common/json_leser.dart';

/// Ergebnis des Signal-Versands ("Blicke getauscht").
class TransitSparkResult {
  const TransitSparkResult({
    required this.matched,
    this.partnerId,
    this.partnerNote,
    this.alreadySpark = false,
    this.gedaempft = false,
  });

  /// true = die andere Person hatte ebenfalls signalisiert - der Funke
  /// wurde erzeugt (Match-Übernahme läuft über die Bestandspipeline).
  final bool matched;

  /// Partner-User-ID bei Match (sonst null).
  final String? partnerId;

  /// Freie Ergänzung der Gegenseite bei Match (sonst null, v0.9.1).
  final String? partnerNote;

  /// True, wenn mit der gefundenen Person BEREITS ein Funke bestand.
  ///
  /// BEFUND (09.11.2026, Betreiber): "Wenn man bei Transit Spark schon
  /// die Person als Funken hat, soll darauf hingewiesen werden."
  ///
  /// Der Server legt bei jedem Transit-Treffer Likes in beide
  /// Richtungen an; ein bestehender Match bleibt dabei bestehen
  /// (ON CONFLICT DO NOTHING). Ohne dieses Flag würde der Nutzer
  /// jedes Mal den Erfolgs-Dialog sehen - auch wenn es der gleiche
  /// Funke wie vorher war.
  final bool alreadySpark;

  /// True, wenn die Person heute BEREITS gedämpft war (Pendler-
  /// Dämpfung, Punkt 2): Begegnung, Funke oder Kühlung gab es heute
  /// schon. Dann war dieser Treffer ein AUTOMATISCHES Wiederfinden -
  /// es wird nicht als neuer Funke gefeiert, sondern als "heute schon
  /// gefunden" gemeldet. Der Wert wird rein clientseitig gesetzt
  /// (der Server kennt den Tages-Kontext dieses Geräts nicht).
  final bool gedaempft;

  factory TransitSparkResult.fromJson(Map<String, dynamic> json) {
    final note = textOf(json, ['partnerNote']);
    return TransitSparkResult(
      matched: json['matched'] == true,
      partnerId: textOf(json, ['partner']),
      partnerNote: (note == null || note.trim().isEmpty) ? null : note,
      alreadySpark: json['alreadySpark'] == true,
    );
  }
}

/// Ein Kandidat bei Transit Spark: eine Person in der Nähe, deren
/// Beschreibung zu meiner passt.
///
/// BEFUND (11.11.2026, Betreiber): "wenn es bei Transit Spark mehrere mit
/// der selben Beschreibung geben sollte, dass man dann alle dafür
/// vorgeschlagen bekommt".
///
/// **Der Name ist optional:** Er erscheint nur, wenn die Person ihn
/// freigegeben hat (`transit_show_name`). Wer ihn nicht freigibt, ist
/// trotzdem auffindbar - nur eben ohne Namen. Der Ort ist eine
/// Selbstauskunft ("Wagen 3"), keine Ortung.
class TransitCandidate {
  const TransitCandidate({
    required this.id,
    required this.tags,
    required this.selfTags,
    this.note,
    this.placeKind,
    this.placeText,
    this.name,
    this.showName = false,
  });

  /// Die User-ID (pseudonym - die App zeigt sie nicht an).
  final String id;

  /// Die Merkmale der Person.
  final List<String> tags;

  /// Die Selbstbeschreibung der Person.
  final List<String> selfTags;

  /// Die freie Notiz der Person.
  final String? note;

  /// Die Art des genannten Ortes (z. B. "zug", "messe").
  final String? placeKind;

  /// Der genannte Ort in den Worten der Person (z. B. "Wagen 3").
  final String? placeText;

  /// Der Name - nur wenn die Person ihn freigegeben hat.
  final String? name;

  /// Hat die Person den Namen freigegeben?
  final bool showName;

  /// Der Ort als Text (für die Anzeige).
  String? get place {
    final t = placeText?.trim();
    if (t == null || t.isEmpty) return null;
    return t;
  }

  factory TransitCandidate.fromJson(Map<String, dynamic> json) {
    return TransitCandidate(
      id: textOf(json, ['id']) ?? '',
      tags: _liste(json['tags']),
      selfTags: _liste(json['selfTags']),
      note: textOf(json, ['note'])?.trim(),
      placeKind: textOf(json, ['placeKind'])?.trim(),
      placeText: textOf(json, ['placeText'])?.trim(),
      name: textOf(json, ['name'])?.trim(),
      showName: json['showName'] == true,
    );
  }

  static List<String> _liste(Object? wert) {
    if (wert is! List) return const [];
    return wert.map((e) => '$e').toList();
  }
}

/// Ein lokal gecachter Encounter (anderes Gerät in BLE-Nähe).
class TransitEncounter {
  const TransitEncounter({required this.token, required this.seenAt});

  /// Ephemeres Token des anderen Geräts (rotiert bei dessen Aktivierung).
  final String token;

  /// Zeitpunkt der letzten Sichtung.
  final DateTime seenAt;

  /// 45-Minuten-Vorhaltezeit (Phase 2 asynchron - auch später funken).
  static const Duration retention = Duration(minutes: 45);

  /// Erweiterte Vorhaltezeit (v0.9.0-Nutzerwunsch): Nach Ablauf der 45
  /// Minuten bleiben gesehene Personen noch 2 Stunden SICHTBAR in der
  /// Liste ("in Ruhe finden"), funkenfähig sind sie ab dem Server-TTL-
  /// Ablauf allerdings nicht mehr (isFresh = funkenfähig).
  static const Duration softRetention = Duration(hours: 2);

  /// 45-Minuten-Fenster: funkenfähig (Server-TTL der Tokens).
  bool get isFresh => DateTime.now().difference(seenAt) < retention;

  /// 2-Stunden-Fenster: noch sichtbar in der Liste.
  bool get isSoftFresh => DateTime.now().difference(seenAt) < softRetention;
}

/// Kategorie eines Transit-Merkmals (v0.10.0, Migration 148).
///
/// BISHER war die Merkmalsauswahl eine flache Liste: "T-Shirt",
/// "Hoodie" und "Oberteil" standen gleichrangig nebeneinander, ohne
/// erkennbar zu sein, dass drei davon Oberteile sind und eines gar
/// nichts mit Kleidung zu tun hat. Wer "Hemd" suchte, musste alle
/// Einträge durchsehen.
///
/// JETZT: sieben Kategorien. Jede Kategorie hat eigene Werte, und
/// höchstens EIN Wert je Kategorie ist wählbar - "Hemd" und "Bluse"
/// gleichzeitig wäre keine Angabe mehr, sondern Unsinn.
///
/// Die Kategorien kommen aus dem Server (public.transit_tag_catalog),
/// die Werte sind im Katalog hier hinterlegt. Der Server ist die
/// Quelle der Wahrheit für WAS erlaubt ist, der Client die für WIE
/// es aussieht.
class TransitTagCategory {
  const TransitTagCategory(this.slug, this.icon);

  /// Technischer Slug (serverseitig in transit_tag_catalog).
  final String slug;

  final IconData icon;

  /// L10n-Schlüssel des Kategorienamens.
  String get labelKey => 'transit.cat.$slug';

  /// Reihenfolge der Anzeige.
  ///
  /// BEFUND (07.11.2026, Betreiber): "es so schon echt voll, braucht es
  /// schon fast ein Redesign vom wie siehst du aus screen."
  ///
  /// Die Reihenfolge ist deshalb nach der Bedeutung sortiert, nicht nach
  /// dem Alphabet: Was man im Gesicht sieht, steht oben. Die Haare sind
  /// das Erste, was andere wahrnehmen - und der Bildschirm heißt
  /// "Wie siehst du gerade aus?". Vorher standen die Haare ganz hinten
  /// (nach Ober- und Unterteil), also genau dort, wo niemand hinschaut.
  ///
  /// "Haarlänge" und "Frisur" sind eigene Kategorien (Migration 188):
  /// je Kategorie ist nur EIN Merkmal erlaubt, und "lockig" UND "lang"
  /// ist keine Alternative, sondern eine vollständige Beschreibung. In
  /// derselben Kategorie hütten sie sich ausgeschlossen.
  static const List<TransitTagCategory> values = [
    TransitTagCategory('hair', Icons.face_retouching_natural),
    TransitTagCategory('hair_length', Icons.straighten),
    TransitTagCategory('hair_style', Icons.auto_awesome),
    TransitTagCategory('eyes', Icons.remove_red_eye_outlined),
    TransitTagCategory('head', Icons.face),
    TransitTagCategory('top', Icons.checkroom),
    TransitTagCategory('bottom', Icons.airline_seat_legroom_reduced),
    TransitTagCategory('shoes', Icons.ice_skating),
    TransitTagCategory('accessory', Icons.watch),
  ];

  static TransitTagCategory? bySlug(String slug) {
    for (final c in values) {
      if (c.slug == slug) return c;
    }
    return null;
  }
}

/// Merkmal-Tags (v0.9.0, Kategoriesystem v0.10.0).
///
/// Es gibt ZWEI getrennte Merkmals-Ströme, die denselben Katalog
/// benutzen:
///
///  * [TransitTag] an der ANDEREN Person (was ich an ihr gesehen habe)
///    - gespeichert in transit_signals.tags
///  * [TransitTag] über sich selbst (wie ich aussehe)
///    - gespeichert in transit_signals.self_tags
///
/// Die Wire-Form bleibt FLACH: ein Slug je Array-Element, Farbe als
/// 'slug:farbe'. Grund: das Matching vergleicht Slugs. Ein
/// 'kategorie:wert'-Format würde alle Bestandswerte neu kodieren
/// müssen.
///
/// Haar- und Augenfarben haben eine EIGENE Palette. "schwarz" bei der
/// Kleidung und "schwarz" beim Haar sind verschiedene Angaben - mit
/// derselben Liste würde ein schwarzes Hemd mit schwarzem Haar
/// gleichgesetzt. Die Verwechslung wird dadurch verhindert, dass die
/// SLUGS verschieden sind ('hoodie:black' vs. 'hair_color:black').
class TransitTag {
  const TransitTag(
    this.slug,
    this.icon, {
    this.colorizable = false,
    this.category = 'top',
    this.allowedColors,
    this.allowedValues,
    this.searchAliases = const <String>[],
  });

  /// Technischer Slug (auch für das Matching, serverseitig whitelisted
  /// über public.transit_tag_catalog).
  final String slug;

  final IconData icon;

  /// Farbwahl möglich (optional, überspringbar) - Tag wird dann als
  /// 'slug:color' gesendet.
  final bool colorizable;

  /// Kategorie-Slug (siehe [TransitTagCategory]).
  final String category;

  /// Eigene Farbpalette. Leer = die Standard-Kleidungspalette.
  ///
  /// Die Kleidung nutzt "black/white/grey/...", das Haar "blonde/
  /// braun/schwarz/..." und die Augen "braun/blau/grün/...". Ohne
  /// getrennte Listen würde "schwarz" bei beiden dasselbe bedeuten.
  final List<String>? allowedColors;

  /// Eigene Werteliste (v0.10.0, Migration 187).
  ///
  /// BEFUND (07.11.2026, Betreiber): "Ja kannst du auch mit aufnehmen,
  /// also Hairstyle und so." Der Server kannte "hair_length" und
  /// "hair_style" schon - aber als blosse Merkmale sind sie wertlos:
  /// "hair_style" als Aussage sagt nichts aus ("hat eine Frisur"?).
  ///
  /// Deshalb hat der Katalog eine dritte Art von Wert bekommen:
  /// neben "slug" (Ja/Nein) und "slug:farbe" jetzt auch "slug:wert"
  /// ("hair_style:lockig").
  final List<String>? allowedValues;

  /// Zusätzliche Schreibweisen für die Suche (z. B. 't-shirt' für
  /// 'tshirt'). Kleinbuchstaben, ohne Umlaute.
  final List<String> searchAliases;

  /// L10n-Schlüssel des Labels.
  String get labelKey => 'transit.tag.$slug';

  /// Die Farben, die für DIESEN Wert wahlbar sind.
  ///
  /// Heißt "availableColors" und nicht "colors", weil es die statische
  /// Liste [TransitTag.colors] (die Kleidungspalette) bereits gibt.
  List<String> get availableColors =>
      allowedColors ?? (colorizable ? TransitTag.clothingColors : const []);

  /// Die Werte, die für DIESEN Merkmal wahlbar sind (leer = keine).
  List<String> get availableValues => allowedValues ?? const [];

  /// Hat dieses Merkmal eine Werteliste? Dann wird es als
  /// 'slug:wert' gesendet.
  bool get hasValues => availableValues.isNotEmpty;

  /// Kleidungsfarben - die Standardpalette.
  static const List<String> clothingColors = [
    'black',
    'white',
    'grey',
    'blue',
    'green',
    'red',
    'yellow',
    'orange',
    'pink',
    'brown',
    'purple',
    'teal',
  ];

  /// Haarfarben. EIGENE Palette, siehe [allowedColors].
  ///
  /// BEFUND (06.11.2026, Betreiber): "Es muss mehr Haarfarben zur
  /// Auswahl geben." Die acht Werte decken nur die grobsten
  /// Unterscheidungen ab - "dunkelbraun" und "hellbraun" sind für
  /// viele Menschen genau die Unterscheidung, die zählt, und "Kupferrot"
  /// sieht anders aus als "Rot".
  ///
  /// Die Reihenfolge hier ist die Reihenfolge in der Auswahl. Der
  /// Server kennt dieselben Werte (public.transit_tag_catalog,
  /// Migration 184 und 186) - ein Wert, den der Server nicht kennt,
  /// wird beim Senden abgelehnt.
  ///
  /// BEFUND (07.11.2026, Betreiber): "Zudem soll bei Haarfarben auch
  /// noch sowas wie lila usw. sein." Migration 186 hat die Palette um
  /// lila, rosa, blau und grün erweitert - 18 Werte.
  static const List<String> hairColors = [
    'black',
    'brown',
    'darkbrown',
    'lightbrown',
    'blonde',
    'platinum',
    'red',
    'copper',
    'auburn',
    'grey',
    'silver',
    'saltpepper',
    'white',
    'bald',
    'purple',
    'pink',
    'blue',
    'green',
  ];

  /// Haarlängen. EIGENE Werteliste, siehe [allowedValues].
  ///
  /// BEFUND (07.11.2026, Betreiber): "Ja kannst du auch mit aufnehmen,
  /// also Hairstyle und so." Der Server kannte "hair_length" schon -
  /// aber ohne Werte war das Merkmal wertlos ("hat Haarlänge"?).
  /// Migration 187 hat die Werteliste eingeführt.
  ///
  /// Die Reihenfolge hier ist die Reihenfolge in der Auswahl. Der Server
  /// kennt dieselben Werte (public.transit_tag_catalog, Migration 187).
  static const List<String> hairLengthValues = [
    'kurz',
    'schulterlang',
    'mittel',
    'lang',
    'sehrlang',
    'schulter',
    'stoppeln',
  ];

  /// Frisuren. EIGENE Werteliste, siehe [allowedValues].
  ///
  /// BEFUND (07.11.2026, Betreiber): "also Hairstyle und so."
  /// Migration 187 hat die Werteliste eingeführt.
  static const List<String> hairStyleValues = [
    'glatt',
    'lockig',
    'gewellt',
    'kraus',
    'flechtig',
    'zopf',
    'ponytail',
    'kurz_geschnitten',
  ];

  /// Augenfarben. EIGENE Palette, siehe [allowedColors].
  static const List<String> eyeColors = [
    'brown',
    'blue',
    'green',
    'grey',
    'hazel',
    'bluegrey',
    'amber',
  ];

  /// Die in der alten Fassung (v0.9.0) benutzten 12 Farben. Der Name
  /// bleibt, weil die Farbslugs in der Datenbank und in den
  /// L10n-Texten so vergeben sind.
  static const List<String> colors = clothingColors;

  /// Material-Farbe je Farbslug (Fallback grau bei unbekanntem Slug).
  static Color swatchOf(String color) => colorSwatch[color] ?? Colors.grey;

  /// Hauptfarbe eines Kleckses (Fallback grau bei unbekanntem Slug).
  static const Map<String, Color> colorSwatch = {
    'black': Colors.black,
    'white': Colors.white,
    'grey': Color(0xFF9E9E9E),
    'blue': Color(0xFF2196F3),
    'green': Color(0xFF4CAF50),
    'red': Color(0xFFF44336),
    'yellow': Color(0xFFFFEB3B),
    'orange': Color(0xFFFF9800),
    'pink': Color(0xFFE91E63),
    'brown': Color(0xFF795548),
    'purple': Color(0xFF9C27B0),
    'teal': Color(0xFF009688),
    // Haarfarben
    'blonde': Color(0xFFD9B36C),
    'auburn': Color(0xFF8B3A2A),
    'bald': Color(0xFFE0C9A6),
    'darkbrown': Color(0xFF4E342E),
    'lightbrown': Color(0xFFA1887F),
    'copper': Color(0xFFB87333),
    'platinum': Color(0xFFE8D8A0),
    'silver': Color(0xFFC0C0C0),
    'saltpepper': Color(0xFF7A7A7A),
    // Augenfarben
    'hazel': Color(0xFF9C7B4E),
    'bluegrey': Color(0xFF7A8C99),
    'amber': Color(0xFFC58F35),
  };

  static String colorLabelKey(String color) => 'transit.color.$color';

  /// Der Katalog, in Kategorien gegliedert (v0.10.0, Migration 148).
  ///
  /// Reihenfolge = Anzeigereihenfolge. Jeder Wert gehört zu genau
  /// einer Kategorie, und je Kategorie ist höchstens ein Wert wählbar.
  static const List<TransitTag> catalog = [
    // ---- Oberteil
    TransitTag(
      'hemd',
      Icons.checkroom,
      colorizable: true,
      category: 'top',
      searchAliases: ['shirt', 'hemden', 'oberhemd'],
    ),
    TransitTag(
      'bluse',
      Icons.checkroom_outlined,
      colorizable: true,
      category: 'top',
      searchAliases: ['blouse'],
    ),
    TransitTag(
      'tshirt',
      Icons.abc,
      colorizable: true,
      category: 'top',
      searchAliases: ['t-shirt', 'shirt', 'tee'],
    ),
    TransitTag(
      'hoodie',
      Icons.checkroom,
      colorizable: true,
      category: 'top',
      searchAliases: ['kapuzenpulli', 'kapuzenpullover'],
    ),
    TransitTag(
      'pullover',
      Icons.dry_cleaning,
      colorizable: true,
      category: 'top',
      searchAliases: ['pulli', 'strickpullover', 'sweater'],
    ),
    TransitTag(
      'jacke',
      Icons.dry_cleaning,
      colorizable: true,
      category: 'top',
      searchAliases: ['jacken', 'mantel'],
    ),
    TransitTag(
      'weste',
      Icons.dry_cleaning,
      colorizable: true,
      category: 'top',
      searchAliases: ['gilet', 'vest'],
    ),
    // ---- Unterteil
    TransitTag(
      'hose',
      Icons.checkroom_outlined,
      colorizable: true,
      category: 'bottom',
      searchAliases: ['hosen', 'pants'],
    ),
    TransitTag(
      'jeans',
      Icons.checkroom_outlined,
      colorizable: true,
      category: 'bottom',
      searchAliases: ['denim'],
    ),
    TransitTag(
      'rock',
      Icons.dry_cleaning,
      colorizable: true,
      category: 'bottom',
      searchAliases: ['rocke', 'kleid'],
    ),
    TransitTag(
      'shorts',
      Icons.airline_seat_legroom_reduced,
      colorizable: true,
      category: 'bottom',
      searchAliases: ['kurze hose', 'kurzhosen'],
    ),
    TransitTag(
      'leggings',
      Icons.checkroom_outlined,
      colorizable: true,
      category: 'bottom',
      searchAliases: ['leggins'],
    ),
    // ---- Kopf
    TransitTag(
      'cap',
      Icons.sports_baseball,
      colorizable: true,
      category: 'head',
      searchAliases: ['muetze', 'kappe'],
    ),
    TransitTag(
      'muetze',
      Icons.face,
      colorizable: true,
      category: 'head',
      searchAliases: ['beanie', 'stirnband'],
    ),
    TransitTag('helm', Icons.motorcycle, category: 'head'),
    // ---- Schuhe
    TransitTag(
      'sneaker',
      Icons.ice_skating,
      colorizable: true,
      category: 'shoes',
      searchAliases: ['schuhe', 'turnschuhe', 'sneakers'],
    ),
    TransitTag(
      'stiefel',
      Icons.ice_skating,
      colorizable: true,
      category: 'shoes',
      searchAliases: ['stiefel', 'boots'],
    ),
    TransitTag('sandalen', Icons.ice_skating, category: 'shoes'),
    TransitTag(
      'halbschuhe',
      Icons.ice_skating,
      colorizable: true,
      category: 'shoes',
      searchAliases: ['schuhe', 'loafer'],
    ),
    // ---- Accessoires
    TransitTag(
      'brille',
      Icons.visibility,
      category: 'accessory',
      searchAliases: ['glasses', 'sonnenbrille'],
    ),
    TransitTag(
      'kopfhoerer',
      Icons.headphones,
      category: 'accessory',
      searchAliases: ['headphones', 'ohrhoerer'],
    ),
    TransitTag(
      'schal',
      Icons.stay_current_landscape,
      colorizable: true,
      category: 'accessory',
      searchAliases: ['stola', 'tuch'],
    ),
    TransitTag(
      'rucksack',
      Icons.backpack,
      category: 'accessory',
      searchAliases: ['backpack'],
    ),
    TransitTag(
      'tasche',
      Icons.shopping_bag,
      colorizable: true,
      category: 'accessory',
      searchAliases: ['shoppingbag', 'tote bag', 'umhaengetasche'],
    ),
    TransitTag(
      'ausweis',
      Icons.badge,
      category: 'accessory',
      searchAliases: ['lanyard', 'badge'],
    ),
    TransitTag(
      'sportlich',
      Icons.fitness_center,
      category: 'accessory',
      searchAliases: ['sportkleidung', 'sporty'],
    ),
    // ---- Haar
    TransitTag(
      'hair_color',
      Icons.face_retouching_natural,
      colorizable: true,
      category: 'hair',
      allowedColors: hairColors,
      searchAliases: ['haarfarbe', 'hair colour'],
    ),
    TransitTag(
      'hair_length',
      Icons.straighten,
      // EIGENE Kategorie (Migration 188): je Kategorie ist nur EIN
      // Merkmal erlaubt. Haarlänge und Frisur sind keine Alternative,
      // sondern zwei Angaben - in derselben Kategorie würden sie sich
      // ausschliessen.
      category: 'hair_length',
      // BEFUND (07.11.2026, Betreiber): "also Hairstyle und so". Als
      // blosse Merkmale waren Haarlänge und Frisur wertlos ("hat
      // Haarlänge?"). Migration 187 hat die Wertelisten eingeführt.
      allowedValues: hairLengthValues,
      searchAliases: ['haarlaenge', 'hair length'],
    ),
    TransitTag(
      'hair_style',
      Icons.auto_awesome,
      category: 'hair_style',
      allowedValues: hairStyleValues,
      searchAliases: ['frisur', 'haartyp'],
    ),
    // ---- Augen
    TransitTag(
      'eyes_color',
      Icons.remove_red_eye_outlined,
      colorizable: true,
      category: 'eyes',
      allowedColors: eyeColors,
      searchAliases: ['augenfarbe', 'eye colour'],
    ),
  ];

  /// Alle Werte einer Kategorie, in Katalog-Reihenfolge.
  static List<TransitTag> byCategory(String category) =>
      catalog.where((t) => t.category == category).toList();

  /// Sucht im Katalog.
  ///
  /// Verglichen wird gegen den Slug und die Schreibweisen aus
  /// [searchAliases]. Die SUCHE IM TEXT des Labels braucht die
  /// Übersetzung und passiert deshalb in der Oberfläche, nicht hier.
  static List<TransitTag> search(String query) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return catalog;
    final normalisiert = q
        .replaceAll('ä', 'ae')
        .replaceAll('ö', 'oe')
        .replaceAll('ü', 'ue')
        .replaceAll('ß', 'ss')
        .replaceAll(' ', '-');
    return catalog.where((t) {
      if (t.slug.toLowerCase().contains(normalisiert)) return true;
      for (final alias in t.searchAliases) {
        if (alias.toLowerCase().contains(normalisiert)) return true;
      }
      return false;
    }).toList();
  }

  static TransitTag? bySlug(String slug) {
    final base = slug.split(':').first;
    for (final t in catalog) {
      if (t.slug == base) return t;
    }
    return null;
  }
}

/// Transit-Modi (v0.9.0): Bestimmt die Empfindlichkeit der Encounter-
/// Erkennung CLIENTSEITIG (Messe = nur starke Signale = echter
/// Sichtkontakt); serverseitig nur Metadatum.
enum TransitMode {
  transit('transit', Icons.directions_transit),
  convention('convention', Icons.festival);

  const TransitMode(this.value, this.icon);

  final String value;
  final IconData icon;

  String get labelKey => 'transit.mode.$value';

  /// RSSI-Schwellwert: In Messe-Umgebungen (dichte BLE-Umgebung) zählen
  /// nur starke Signale als echter Sichtkontakt (> -75 dBm).
  int get rssiThreshold => this == TransitMode.convention ? -75 : -100;
}
