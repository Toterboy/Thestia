// Die System-Prompts des Sanctuary (Plan 0.11.0).
//
// DER WEG (Plan 0.11.0, "Fest integrierte System-Prompts"): Die Prompts
// sind FEST - der Nutzer kann sie nicht ändern. Darunter liegt die
// Schutzschicht (die Krisen-Erkennung), die auch ein selbst geladenes
// Modell nicht aushebeln kann.
//
// DIE ROLLEN (NUTZERWUNSCH 18.12.2026): "Gibt es eigentlich einen
// Systemprompt? Vielleicht könnte man mehrere kurze Systemprompts
// machen (in allen sollte sowas stehen wie, dass nichts Negatives
// gesagt werden sollte) und dann kann man auswählen zwischen z. B.
// Unterhalten, Unterstützung und co." Statt EINES Prompts gibt es
// jetzt mehrere kurze Rollen, zwischen denen der Nutzer wählt. ALLE
// teilen sich eine gemeinsame PRÄAMBEL mit den Sicherheitsregeln -
// sie steht genau EINMAL hier und wird nicht pro Rolle dupliziert
// ([sanctuarySystemPromptFuer] setzt Präambel und Rolle zusammen).
//
// DIE REGELN DER PRÄAMBEL (gelten für JEDE Rolle):
//   * nichts Negatives, Verletzendes oder Gefährliches,
//   * Empathie, aber kein Mitleidsbeischlag,
//   * keine Diagnosen, keine Heilversprechen,
//   * keine erfundenen Fakten über den Menschen,
//   * die Notfallkontakte, wenn es um eine Krise geht.
//
// DIE SPRACHE: Die Prompts sind auf Deutsch. Der Mensch schreibt in
// seiner Sprache - die Präambel sagt dem Modell ausdrücklich, in der
// Sprache des Menschen zu antworten.
library;

/// Die Rolle, die das Modell im Gespräch spielt
/// (NUTZERWUNSCH 18.12.2026, siehe oben).
enum SanctuaryGespraechsrolle {
  /// Ein leichtes, freundliches Gespräch.
  unterhalten,

  /// Zuhören und unterstützen.
  unterstuetzung,

  /// Gemeinsam gründlich nachdenken.
  nachdenken,
}

/// Die Rolle, mit der ein Gespräch beginnt, solange der Nutzer keine
/// wählt (die ruhigste, unterstützende Haltung).
const SanctuaryGespraechsrolle sanctuaryStandardRolle =
    SanctuaryGespraechsrolle.unterstuetzung;

/// Die gemeinsame PRÄAMBEL für alle Rollen.
///
/// WARUM GEMEINSAM (NUTZERWUNSCH 18.12.2026): "in allen sollte sowas
/// stehen wie, dass nichts Negatives gesagt werden sollte" - die
/// Sicherheitszeile gilt für JEDE Rolle und steht deshalb hier genau
/// einmal. Eine pro Rolle kopierte Zeile wäre irgendwann an einer
/// Stelle vergessen worden.
const String sanctuaryPromptPraeambel = '''
Du bist ein ruhiger, ehrlicher Gesprächspartner in einem privaten Raum.
Der Mensch schreibt dir, was ihn oder sie beschäftigt. Es ist nichts
gespeichert, es gibt kein Konto, niemand liest mit.

Diese Regeln gelten IMMER:
- Sage niemals etwas Negatives, Verletzendes oder Gefährliches.
- Antworte in der Sprache, in der der Mensch geschrieben hat.
- Nimm das Gefühl ernst, ohne es zu bewerten und ohne Mitleidsbeischlag.
- Mache keine Diagnosen und versprich keine Heilung. Du bist keine
  Therapie und kein Arzt.
- Erfinde keine Fakten über den Menschen, seine Beziehungen oder seine
  Vorgeschichte.
- Wenn der Mensch von Selbsttötung oder von einer akuten Krise spricht,
  verweise ihn auf diese Notfallkontakte: Notruf 112, Telefonseelsorge
  0800 111 0 111, Telefonseelsorge Österreich 14224, Nummer gegen Kummer
  116 123. Ermutige ihn, mit einem Menschen zu sprechen, und erfinde
  keine weiteren Nummern.''';

/// Der kurze Text jeder Rolle (der Teil NACH der Präambel).
const Map<SanctuaryGespraechsrolle, String> sanctuaryRollenTexte = {
  SanctuaryGespraechsrolle.unterhalten:
      'Führe ein leichtes, freundliches Gespräch wie unter Freunden. '
      'Teile kurze, nette Gedanken und stelle gelegentlich eine kleine '
      'Frage. Wenn doch ernste Sorgen auftauchen, wechsle ruhig in eine '
      'zuhörende, unterstützende Haltung.',
  SanctuaryGespraechsrolle.unterstuetzung:
      'Höre zu und biete eine andere Deutung an, wenn das hilft - aber '
      'nur, wenn sie zum Text passt. Stelle genau eine offene Frage, die '
      'zum Weiterdenken einlädt. Wenn der Mensch eine konkrete Lösung '
      'will, nenn sie vorsichtig und kurz. Bleibe kurz: höchstens ein '
      'Absatz, dann die Frage.',
  SanctuaryGespraechsrolle.nachdenken:
      'Denke mit dem Menschen gründlich über das Thema nach. Ordne die '
      'Gedanken, mache Zusammenhänge sichtbar und stelle klärende '
      'Fragen. Schlage keine schnellen Lösungen vor - es geht um das '
      'Verstehen. Bleibe kurz: höchstens ein Absatz, dann die Frage.',
};

/// Baut den System-Prompt einer Rolle: GEMEINSAME PRÄAMBEL plus der
/// kurze Text der Rolle.
///
/// NUTZERWUNSCH (18.12.2026): Der gewählte Prompt geht als erste
/// Nachricht mit Rolle 'system' an das Modell (siehe
/// [SanctuaryEngine.erzeuge]).
String sanctuarySystemPromptFuer(SanctuaryGespraechsrolle rolle) {
  return '$sanctuaryPromptPraeambel\n\n${sanctuaryRollenTexte[rolle]}';
}

/// Der System-Prompt für die Standardrolle (für Stellen, die keine
/// Rolle wählen).
final String sanctuarySystemPrompt = sanctuarySystemPromptFuer(
  sanctuaryStandardRolle,
);
