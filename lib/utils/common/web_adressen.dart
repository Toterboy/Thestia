// Die Adresse einer thestia.de-Seite passend zur App-Sprache.
//
// WARUM (12.12.2026, Nutzerwunsch): "Die passende Sprache soll
// abhängig von der ausgewählten Sprache in der App aufgerufen werden."
// Die englische Fassung der Seiten liegt unter /en/ (auth.thestia.de und
// thestia.de liefern dieselben Dateien, der Sprachpfad wählt die
// Fassung). Ohne diese Zuordnung bekam eine englische App den
// Sicherheitscheck und die Rechtsseiten auf Deutsch.
//
// Betroffen sind nur die Ziele, die die App WIRKLICH öffnet: der
// Sicherheitscheck (WebView) und die Kinderschutz-Seite. Die übrigen
// Rechtsseiten stehen als Text in der App (Impressum ist in-App,
// die App öffnet thestia.de bewusst nicht).

/// Baut den Seitenpfad für die Sprache [sprachcode] ("de", "en").
///
/// [pfad] beginnt mit einem Slash ("/" = Startseite des Hosts,
/// "/kinderschutz", ...). Für Deutsch bleibt der Pfad unverändert,
/// für Englisch kommt das Sprachverzeichnis davor ("/en/...", "/en/").
String thestiaSeite(String pfad, String sprachcode) {
  assert(pfad.startsWith('/'), 'Seitenpfade beginnen mit einem Slash');
  if (sprachcode != 'en') return pfad;
  if (pfad == '/') return '/en/';
  return '/en$pfad';
}
