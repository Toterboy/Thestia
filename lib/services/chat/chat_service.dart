import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:hive/hive.dart';

import 'package:thestia/models/chat/match.dart';
import 'package:thestia/models/chat/message.dart';
import 'package:thestia/models/profile/user_profile.dart';
import 'package:thestia/services/chat/message_envelope.dart';
import 'package:thestia/services/storage/secure_hive.dart';
import 'package:thestia/utils/common/constants.dart';
import 'package:thestia/utils/common/best_effort.dart';
import 'package:thestia/utils/common/app_log.dart';

/// Lokaler Speicher für Matches und Chat-Verläufe.
///
/// Verwaltet NUR die Liste der Matches sowie die Nachrichten pro Match
/// (In-Memory). Nachrichten werden bewusst nicht an Server gesendet:
/// Der echte Nachrichtenaustausch läuft E2E-verschlüsselt über den
/// P2P-DataChannel (P2PChatService); hier landen gesendete UND empfangene
/// Nachrichten nur für die Anzeige.
///
/// Audit N-8: Die frühere OPTIONALE Hive-Persistenz (`messagesBox`) wurde
/// ENTFERNT. Sie war eine Fußfalle: Jeder künftige Aufrufer, der eine
/// plain `Hive.openBox` statt einer [SecureHive]-Box übergeben hätte,
/// hätte entschlüsselte Chat-Texte im Klartext auf der Platte abgelegt -
/// im Widerspruch zur Design-Entscheidung, Nachrichten bewusst NICHT zu
/// persistieren (chat_provider.dart). Persistente Verläufe sind damit
/// strukturell ausgeschlossen.
class ChatService {
  ChatService() {
    // Früher wurden hier persistierte Nachrichten geladen - nach der
    // Entfernung der Persistenz (N-8) verbleibt ein bewusst In-Memory-
    // only Speicher.
    if (kDebugMode) {
      appLog('[ChatService] In-Memory-only Modus (keine Persistenz).');
    }
  }

  final List<Match> _matches = [];
  final Map<String, List<Message>> _messages = {};

  /// Kontowechsel-Trennung (Audit: "Setup fehlt / verifiziert ohne
  /// Verifizierung" durch Vorgänger-Daten): Persistente Boxen
  /// (Verlauf, QR-Kontakte) sind pro Konto namespaced
  /// (`<basis>_<userId>`), In-Memory-Listen werden beim Wechsel
  /// geleert. So sieht Konto B auf demselben Gerät niemals Matches,
  /// Nachrichten oder gespeicherte Profile von Konto A.
  String? _ownerId;

  static const String _legacyHistoryBox = 'chat_history';
  static const String _legacyQrBox = 'qr_contacts';

  String get _historyBoxName => historyBoxNameFor(_ownerId);
  String get _qrBoxName => qrBoxNameFor(_ownerId);

  /// Box-Name für den Verlauf eines Besitzers (testbar): Ohne Besitzer
  /// der Legacy-Name, sonst namespaced. Unterschiedliche Besitzer
  /// erhalten IMMER unterschiedliche Boxen (Kontowechsel-Trennung).
  @visibleForTesting
  static String historyBoxNameFor(String? ownerId) =>
      ownerId == null ? _legacyHistoryBox : '${_legacyHistoryBox}_$ownerId';

  /// Box-Name für QR-Kontakte eines Besitzers (testbar, s. o.).
  @visibleForTesting
  static String qrBoxNameFor(String? ownerId) =>
      ownerId == null ? _legacyQrBox : '${_legacyQrBox}_$ownerId';

  /// Wechselt den Box-Besitzer (Login/Logout). Leert In-Memory-State,
  /// vergisst geöffnete Boxen und migriert einmalig Legacy-Bestände
  /// (vor-Namensraum) in den Namensraum des Besitzers.
  Future<void> setOwner(String? userId) async {
    if (_ownerId == userId) return;
    _ownerId = userId;
    _historyBox = null;
    _qrContactsBox = null;
    _matches.clear();
    _messages.clear();
    if (userId != null) {
      await _migrateLegacyBoxes();
    }
  }

  /// Löscht alle eigenen Box-Daten vom Gerät (Account-Löschung).
  Future<void> deleteOwnedData(String userId) async {
    _historyBox = null;
    _qrContactsBox = null;
    _matches.clear();
    _messages.clear();
    for (final name in <String>[
      '${_legacyHistoryBox}_$userId',
      '${_legacyQrBox}_$userId',
      _legacyHistoryBox,
      _legacyQrBox,
    ]) {
      await bestEffort('close', () async {
        if (Hive.isBoxOpen(name)) {
          await Hive.box<dynamic>(name).close();
        }
      });
      await bestEffort('deleteBoxFromDisk', () async {
        await Hive.deleteBoxFromDisk(name);
      });
    }
  }

  /// Zieht Einträge aus einer Legacy-Box (ohne Suffix) in die
  /// namensraum-Box um und löscht das Original. Best-effort: Bei
  /// jedem Fehler bleibt der Altbestand erhalten (kein Datenverlust,
  /// altes Verhalten).
  Future<void> _migrateLegacyBoxes() async {
    await _migrateLegacyBox(_legacyHistoryBox, _historyBoxName);
    await _migrateLegacyBox(_legacyQrBox, _qrBoxName);
  }

  Future<void> _migrateLegacyBox(String legacy, String namespaced) async {
    if (legacy == namespaced) return;
    try {
      if (!await Hive.boxExists(legacy)) return;
      if (await Hive.boxExists(namespaced)) {
        // Bereits migriert (oder Ziel befüllt): Legacy-Rest löschen.
        await bestEffort('deleteBoxFromDisk', () async {
          if (Hive.isBoxOpen(legacy)) {
            await Hive.box<dynamic>(legacy).close();
          }
          await Hive.deleteBoxFromDisk(legacy);
        });
        return;
      }
      final oldBox = await SecureHive.instance.openBox<String>(legacy);
      if (oldBox.isEmpty) {
        await oldBox.close();
        await bestEffort('deleteBoxFromDisk', () async {
          await Hive.deleteBoxFromDisk(legacy);
        });
        return;
      }
      final newBox = await SecureHive.instance.openBox<String>(namespaced);
      for (final key in oldBox.keys) {
        if (!newBox.containsKey(key)) {
          final v = oldBox.get(key);
          if (v != null) await newBox.put(key, v);
        }
      }
      await newBox.flush();
      // DIE BOXEN BLEIBEN OFFEN (BEFUND 28.11.2026, der CI-Lauf 625 war
      // rot): Hive schließt sie am Ende (beim Beenden der App, im Test
      // beim Aufräumen). Schließt der Dienst sie hier selbst, kann
      // Hive sie zweimal schließen - das zweite Mal scheitert, weil
      // die Sperrdatei dann schon weg ist ("Cannot delete file ...
      // .lock"). Deshalb wird nur die ALTE Box geschlossen (die wird
      // ja gleich von der Platte gelöscht) - die neue bleibt offen.
      await bestEffort('close', () async {
        if (Hive.isBoxOpen(legacy)) {
          await Hive.box<dynamic>(legacy).close();
        }
      });
      _historyBox = null;
      _qrContactsBox = null;
      await bestEffort('deleteBoxFromDisk', () async {
        await Hive.deleteBoxFromDisk(legacy);
      });
    } catch (e) {
      appLog('[ChatService] Legacy-Migration übersprungen: $e');
    }
  }

  // ---------------------------------------------------------------------
  // Persistente QR-Kontakte ("gespeicherte Profile", v0.9.1)
  // ---------------------------------------------------------------------
  // Zweck (Nutzerfeedback): Ohne Internet scannen und die Profile LOKAL
  // behalten, um sie später anzuschreiben. Max. 5, einzeln löschbar,
  // AES-256-verschlüsselt (SecureHive). Ohne SecureHive (Web/Test) läuft
  // alles wie bisher rein in-memory (fail-open, wie der Chat-Verlauf).
  // Box-Name: siehe _qrBoxName-Getter oben (pro Konto namespaced).
  static const int maxQrContacts = 5;
  Box<String>? _qrContactsBox;

  Future<Box<String>?> _qrContactsBoxFuture() async {
    if (_qrContactsBox != null) return _qrContactsBox;
    try {
      _qrContactsBox = await SecureHive.instance.openBox<String>(_qrBoxName);
      return _qrContactsBox;
    } catch (e) {
      appLog(
        '[ChatService] QR-Kontakt-Box nicht verfügbar '
        '(in-memory only): $e',
      );
      _qrContactsBox = null;
      return null;
    }
  }

  /// Stellt die beim letzten Mal gespeicherten QR-Kontakte wieder her
  /// (App-Neustart). Duplikate (bereits im Speicher) werden übersprungen.
  /// Ohne Besitzer (ausgeloggt) kein Restore: Die Legacy-Box könnte Daten
  /// eines anderen Kontos enthalten.
  Future<void> restoreQrContacts() async {
    if (_ownerId == null) return;
    final box = await _qrContactsBoxFuture();
    if (box == null) return;
    try {
      for (final key in box.keys) {
        final raw = box.get(key);
        if (raw == null) continue;
        final map = jsonDecode(raw) as Map<dynamic, dynamic>;
        final partner = UserProfile.fromJson(Map<String, dynamic>.from(map));
        if (getMatchByPartnerId(partner.id) != null) continue;
        if (getMatchById(key) != null) continue;
        _matches.add(
          Match(
            id: key,
            partner: partner,
            matchedAt: DateTime.now(),
            photosUnlocked: true,
            isQrContact: true,
          ),
        );
        _messages[key] = _messages[key] ?? [];
      }
    } catch (e) {
      appLog('[ChatService] QR-Kontakte-Restore fehlgeschlagen: $e');
    }
  }

  /// Legt einen PERSISTENTEN QR-Kontakt an ("Profil lokal speichern").
  ///
  /// - Existiert bereits ein Kontakt mit dieser Partner-ID: dieser wird
  ///   zurückgegeben (kein Duplikat, kein Limit-Konsum).
  /// - Erreicht das Maximum ([maxQrContacts]): `null` - der Aufrufer bietet
  ///   dann an, erst einen zu löschen (KEIN stiller Verdrängungs-Löschen).
  Match? createQrContact(UserProfile partner) {
    final existing = getMatchByPartnerId(partner.id);
    if (existing != null) return existing;
    final qrCount = _matches.where((m) => m.isQrContact).length;
    if (qrCount >= maxQrContacts) return null;
    final match = createMatch(partner, isQrContact: true);
    unawaited(_persistQrContact(match));
    return match;
  }

  Future<void> _persistQrContact(Match match) async {
    if (!match.isQrContact) return;
    final box = await _qrContactsBoxFuture();
    if (box == null) return;
    try {
      await box.put(match.id, jsonEncode(match.partner.toJson()));
    } catch (e) {
      appLog('[ChatService] QR-Kontakt persistieren fehlgeschlagen: $e');
    }
  }

  /// Entfernt einen persistenten QR-Kontakt (Match + Verlauf + Speicher).
  void deleteQrContact(String matchId) {
    final match = getMatchById(matchId);
    if (match == null || !match.isQrContact) return;
    dissolveMatch(matchId);
    unawaited(() async {
      final box = await _qrContactsBoxFuture();
      if (box == null) return;
      await bestEffort('delete', () async {
        await box.delete(matchId);
      });
    }());
  }

  // v0.8.0: OPTIONALER lokaler Verlauf (Standard AUS, Nutzer-Entscheid).
  // Anders als die entfernte N-8-Persistenz ist diese Variante bewusst
  // OPT-IN und schreibt AES-256-verschlüsselt (SecureHive, Key im
  // Keystore) - der N-8-Fußangel (Klartext-Box) ist durch den
  // _historyEnabled-Schalter und SecureHive geschlossen.
  // Box-Name: siehe _historyBoxName-Getter oben (pro Konto namespaced).
  Box<String>? _historyBox;
  bool _historyEnabled = false;
  int? _historyLimit;

  /// Opt-in: lokalen, verschlüsselten Chat-Verlauf aktivieren/deaktivieren.
  /// Deaktivieren leert die gespeicherte Historie. Standard: AN.
  void setHistoryPersistence(bool enabled, {int? limit}) {
    _historyEnabled = enabled;
    // Speicherlimit (v0.8.0): null = kompletter Verlauf, sonst max. N
    // Nachrichten pro Chat (Nutzerwahl: nichts / 200 / alles).
    _historyLimit = limit;
    if (!enabled) {
      // Best-effort.
      bestEffortSync('clear', () {
        if (Hive.isBoxOpen(_historyBoxName)) {
          Hive.box<String>(_historyBoxName).clear();
        }
      });
    }
  }

  /// Löscht den lokalen Chat-Verlauf (Account-Löschung/Logout, DSGVO),
  /// OHNE die Opt-in-Einstellung zu ändern.
  Future<void> clearLocalHistory() async {
    // Best-effort: Ein Rest darf die Löschung nie blockieren.
    await bestEffort('clear', () async {
      _historyBox = null;
      if (Hive.isBoxOpen(_historyBoxName)) {
        await Hive.box<String>(_historyBoxName).clear();
      } else {
        final box = await SecureHive.instance.openBox<String>(_historyBoxName);
        await box.clear();
      }
    });
  }

  Future<Box<String>?> _historyBoxFuture() async {
    if (!_historyEnabled) return null;
    return _historyBox ??= await SecureHive.instance.openBox<String>(
      _historyBoxName,
    );
  }

  /// Lädt den gespeicherten Verlauf eines Matches (falls Opt-in aktiv und
  /// Speicher leer - z. B. direkt nach dem App-Start). Mergt statt zu
  /// überschreiben: Nachrichten, die exakt in der Async-Lücke eintreffen
  /// (frisches Öffnen + sofortiger Empfang), gehen nicht verloren.
  Future<void> hydrateHistory(String matchId) async {
    if (!_historyEnabled) return;
    if (_ownerId == null) return;
    try {
      final box = await _historyBoxFuture();
      if (box == null) return;
      final raw = box.get(matchId);
      if (raw == null) return;
      // ALTE ROH-ZEILEN (02.12.2026): Was der frühere globale
      // Eingang ohne Auspacken ablegte, wird beim Laden entpackt. Der
      // Fallback von parseEnvelope lässt fremden Klartext unverändert -
      // damit ist jeder Bestandsbestand sicher.
      final list = (jsonDecode(raw) as List<dynamic>)
          .map((e) => Message.fromJson(Map<String, dynamic>.from(e as Map)))
          .map((m) {
            final draht = parseEnvelope(m.text);
            return draht.text == m.text ? m : m.copyWith(text: draht.text);
          })
          .toList();
      final existing = _messages.putIfAbsent(matchId, () => []);
      if (existing.isEmpty) {
        _messages[matchId] = list;
      } else {
        final knownIds = existing.map((m) => m.id).toSet();
        existing.addAll(list.where((m) => !knownIds.contains(m.id)));
        existing.sort((a, b) => a.timestamp.compareTo(b.timestamp));
      }
    } catch (e) {
      appLog('[ChatService] Verlauf-Hydration fehlgeschlagen: $e');
    }
  }

  /// Schreibt den Verlauf eines Matches verschlüsselt weg. Respektiert
  /// das Nutzerlimit (_historyLimit: null = alles). Fire-and-forget.
  Future<void> _persistHistory(String matchId) async {
    if (!_historyEnabled) return;
    try {
      final box = await _historyBoxFuture();
      if (box == null) return;
      var msgs = _messages[matchId] ?? const <Message>[];
      if (_historyLimit != null && msgs.length > _historyLimit!) {
        msgs = msgs.sublist(msgs.length - _historyLimit!);
      }
      await box.put(matchId, jsonEncode(msgs.map((m) => m.toJson()).toList()));
    } catch (e) {
      appLog('[ChatService] Verlauf-Persistenz fehlgeschlagen: $e');
    }
  }

  /// Liefert alle aktuellen Matches.
  List<Match> getMatches() => List.unmodifiable(_matches);

  /// Liefert ein einzelnes Match anhand seiner ID oder null, falls nicht vorhanden.
  Match? getMatchById(String matchId) {
    for (final m in _matches) {
      if (m.id == matchId) return m;
    }
    return null;
  }

  /// Liefert das Match mit dem gegebenen PARTNER (z. B. QR-Scan: die
  /// Partner-ID ist bekannt, die lokale Match-ID nicht).
  Match? getMatchByPartnerId(String partnerId) {
    for (final m in _matches) {
      if (m.partner.id == partnerId) return m;
    }
    return null;
  }

  /// Ersetzt das Partner-Profil eines Matches (z. B. QR-Kontakt, der
  /// nachträglich vom Server mit echtem Namen/Vorstellung befüllt wird).
  /// Bei QR-Kontakten wird der aktualisierte Stand sofort persistiert.
  void updatePartner(String matchId, UserProfile partner) {
    final idx = _matches.indexWhere((m) => m.id == matchId);
    if (idx == -1) return;
    final updated = _matches[idx].copyWith(partner: partner);
    _matches[idx] = updated;
    if (updated.isQrContact) {
      unawaited(_persistQrContact(updated));
    }
  }

  /// Erzeugt ein neues Match (z. B. nach beidseitigem Like oder via QR-Scan).
  Match createMatch(UserProfile partner, {bool isQrContact = false}) {
    final match = Match(
      id: 'match_${AppConstants.currentUserId}_${partner.id}_${DateTime.now().millisecondsSinceEpoch}',
      partner: partner,
      matchedAt: DateTime.now(),
      photosUnlocked: true,
      isQrContact: isQrContact,
    );
    _matches.add(match);
    _messages[match.id] = [];
    return match;
  }

  /// Registriert einen importierten QR-Kontakt mit der ORIGINAL-Match-ID
  /// aus dem Export (v0.8.0 Datenimport) - so bleiben die Nachrichten
  /// den Chats zugeordnet.
  void restoreMatch(String matchId, String partnerId, String name) {
    if (getMatchById(matchId) != null) return;
    _matches.add(
      Match(
        id: matchId,
        partner: UserProfile(id: partnerId, name: name, bio: ''),
        matchedAt: DateTime.now(),
        photosUnlocked: true,
        isQrContact: true,
      ),
    );
    _messages[matchId] = [];
  }

  /// Legt ein lokales Match mit der SERVER-Match-ID an (v0.9.0-Fix):
  /// Matches aus dem Funken-Tab (Find-your-Match/QR-Annahme) existieren
  /// bisher nur serverseitig - der Chat-Screen suchte sie lokal und zeigte
  /// "Dieser Chat existiert nicht mehr". Der Partner kommt aus
  /// list_my_matches_with_state.
  Match? restoreServerMatch(
    String matchId,
    UserProfile partner,
    DateTime matchedAt,
  ) {
    final existing = getMatchById(matchId);
    if (existing != null) return existing;
    final match = Match(
      id: matchId,
      partner: partner,
      matchedAt: matchedAt,
      photosUnlocked: true,
    );
    _matches.add(match);
    _messages[match.id] = _messages[match.id] ?? [];
    return match;
  }

  /// Liefert alle Nachrichten eines Matches (chronologisch).
  List<Message> getMessages(String matchId) =>
      List.unmodifiable(_messages[matchId] ?? const []);

  /// Hängt eine bereits lokal vorliegende Nachricht an (genutzt für echte
  /// P2P-Nachrichten: gesendet wie empfangen). Löst KEINEN Mock-Auto-Reply aus.
  ///
  /// Dedup nach Nachrichten-ID: Relay-Redelivery (Ack-Fehler, Ping+Poll-
  /// Rennen, Neustart-Retry) darf keine Doppel-Bubbles erzeugen.
  void addMessage(String matchId, Message msg) {
    final list = _messages.putIfAbsent(matchId, () => []);
    if (list.any((m) => m.id == msg.id)) return;
    list.add(msg);
    unawaited(_persistHistory(matchId));
  }

  /// Erhöht den ungelesen-Zähler eines Matches um 1.
  ///
  /// BEFUND (09.11.2026, Betreiber): "Zudem sollen Chats mit
  /// ungelesenen Nachrichten hervorgehoben und oben in der Liste sein."
  ///
  /// DER GRUND (live geprüft): Der Zähler wurde NIE erhöht - die
  /// einzige Fundstelle war [markRead] (das Zurücksetzen auf 0). Damit
  /// konnten Badge, Hervorhebung und Sortierung nie greifen.
  ///
  /// Der Aufrufer entscheidet, OB gezählt wird (offener Chat zählt
  /// nicht - dort ist die Nachricht ja sichtbar).
  void incrementUnread(String matchId) {
    final idx = _matches.indexWhere((m) => m.id == matchId);
    if (idx == -1) return;
    _matches[idx] = _matches[idx].copyWith(
      unreadCount: _matches[idx].unreadCount + 1,
    );
  }

  /// Ersetzt eine Nachricht durch einen Hinweis („Diese Nachricht wurde
  /// gelöscht").
  ///
  /// BEFUND (11.11.2026): "Nachricht für alle löschen, aber ein Hinweis
  /// steht dann da" - wie bei Whatsapp. Der Server speichert nur die
  /// Tatsache; hier wird die NACHRICHT im lokalen Verlauf ersetzt.
  ///
  /// Gibt true zurück, wenn sich etwas geändert hat.
  bool applyDeletion(
    String matchId,
    String messageId, {
    required String noticeText,
    required DateTime timestamp,
  }) {
    final liste = _messages[matchId];
    if (liste == null) return false;
    final idx = liste.indexWhere((m) => m.id == messageId);
    if (idx == -1) return false;
    // Schon ersetzt? Dann nichts tun (der Hinweis ist idempotent).
    if (liste[idx].type == MessageType.notice) return false;
    liste[idx] = Message(
      id: messageId,
      senderId: liste[idx].senderId,
      receiverId: liste[idx].receiverId,
      text: noticeText,
      timestamp: timestamp,
      type: MessageType.notice,
    );
    unawaited(_persistHistory(matchId));
    return true;
  }

  /// Setzt den ungelesen-Zähler eines Matches zurück.
  void markRead(String matchId) {
    final idx = _matches.indexWhere((m) => m.id == matchId);
    if (idx != -1) {
      _matches[idx] = _matches[idx].copyWith(unreadCount: 0);
    }
  }

  /// Löst ein Match auf (entfernt Match und zugehörige Nachrichten).
  ///
  /// Gibt `true` zurück, wenn das Match existiert und gelöscht wurde.
  bool dissolveMatch(String matchId) {
    final idx = _matches.indexWhere((m) => m.id == matchId);
    if (idx == -1) return false;
    _matches.removeAt(idx);
    _messages.remove(matchId);
    unawaited(_deleteHistory(matchId));
    return true;
  }

  Future<void> _deleteHistory(String matchId) async {
    if (!_historyEnabled) return;
    // Best-effort.
    await bestEffort('delete', () async {
      final box = await _historyBoxFuture();
      await box?.delete(matchId);
    });
  }

  /// Setzt ein bestehendes Match vollständig zurück (alte Nachrichten und
  /// ggf. veraltetes Match-Objekt werden verworfen) und legt - sofern ein
  /// [partner] übergeben wird - ein frisches, leeres Match an.
  ///
  /// Wird für den Zufallschat genutzt, damit beim Start eines NEUEN Chats
  /// niemals der bereits beendete/alte Chat weiter angezeigt wird (L).
  void resetMatch(String matchId, {UserProfile? partner}) {
    _matches.removeWhere((m) => m.id == matchId);
    _messages.remove(matchId);
    if (partner != null) {
      createMatch(partner);
    }
  }

  /// Exportiert alle bekannten Chats (v0.8.0): In-Memory-Nachrichten
  /// gemerged mit dem verschlüsselten Verlauf-Box-Inhalt (Opt-in).
  /// Format: {matchId: [Message.toJson()...]}.
  Future<Map<String, dynamic>> exportHistory() async {
    final result = <String, dynamic>{};
    _messages.forEach((matchId, msgs) {
      result[matchId] = msgs.map((m) => m.toJson()).toList();
    });
    try {
      final box = await _historyBoxFuture();
      box?.keys.forEach((key) {
        if (result.containsKey(key)) return; // In-Memory gewinnt.
        final raw = box.get(key);
        if (raw == null) return;
        result[key] = jsonDecode(raw);
      });
    } catch (e) {
      appLog('[ChatService] Export: Verlauf-Box nicht lesbar: $e');
    }
    return result;
  }

  /// QR-Kontakte aus dem Speicher (für den Datenexport): enthält die
  /// ORIGINAL-Match-IDs, damit importierte Verläufe wieder zuordnenbar
  /// sind.
  List<Map<String, String>> exportQrContacts() {
    return _matches
        .where((m) => m.isQrContact)
        .map(
          (m) => {
            'matchId': m.id,
            'partnerId': m.partner.id,
            'name': m.partner.name,
          },
        )
        .toList();
  }

  /// Spielt importierten Chat-Verlauf zurück (v0.8.0): schreibt alles in
  /// die verschlüsselte Box und in den Speicher. Aktiviert die Persistenz
  /// implizit - importierte Verläufe ohne Opt-in würden sonst beim
  /// nächsten Start wieder fehlen.
  ///
  /// BEFUND (20.12.2026): Ohne verschlüsselte Box (Web, Tests) wurde hier
  /// WEGGEWORFEN, was reinkam (`if (box == null) return 0`) - der Rest
  /// des Chats arbeitet in diesem Fall aber fail-open im Speicher (siehe
  /// [exportHistory]). Jetzt bleiben die Nachrichten auch ohne Box im
  /// Speicher erhalten.
  Future<int> importHistory(Map<String, List<Message>> data) async {
    _historyEnabled = true;
    var count = 0;
    // Fail-open wie in [exportHistory]: ohne verschlüsselte Box (Web,
    // Tests) bleiben die Nachrichten im Speicher erhalten.
    Box<String>? box;
    try {
      box = await _historyBoxFuture();
    } catch (e) {
      appLog('[ChatService] Import: Verlauf-Box nicht lesbar: $e');
    }
    data.forEach((matchId, msgs) {
      box?.put(matchId, jsonEncode(msgs.map((m) => m.toJson()).toList()));
      _messages[matchId] = msgs;
      count += msgs.length;
    });
    return count;
  }

  /// Spielt importierte QR-Kontakte aus dem Datenexport zurück
  /// (Datenimport, v0.10.0).
  ///
  /// DER GRUND (20.12.2026): Der Export schreibt zu jedem Kontakt die
  /// ORIGINAL-Match-ID, die Partner-ID und den Namen in die Datei -
  /// ausdrücklich "damit importierte Verläufe wieder zuordnenbar sind".
  /// Der Import legte diese Kontakte aber nie an: die Match-IDs der
  /// wiederhergestellten Verläufe zeigten ins Leere, und die
  /// gespeicherten Profile waren nach dem Gerätewechsel weg.
  ///
  /// - Die Kontakte entstehen mit ihren ORIGINAL-Match-IDs: importierte
  ///   Verläufe ([importHistory]) hängen wieder am richtigen Kontakt.
  /// - Bestehende Kontakte (gleiche Match- ODER Partner-ID) werden
  ///   übersprungen - ein zweiter Import darf nichts doppelt anlegen.
  /// - Wie [createQrContact] gilt das Maximum [maxQrContacts]; was
  ///   darüber hinausgeht, wird bewusst nicht angelegt (der Nutzer soll
  ///   es merken, statt dass Kontakte still verdrängt werden).
  /// - Das Partner-Profil ist auf die Angaben der Export-Datei beschränkt
  ///   (Name) - mehr steckt dort nicht. Wie beim QR-Scan wird der Rest
  ///   nachgeladen, sobald der Kontakt online ist.
  ///
  /// Liefert die Zahl der angelegten Kontakte.
  Future<int> importQrContacts(List<Map<String, String>> kontakte) async {
    var angelegt = 0;
    for (final kontakt in kontakte) {
      final matchId = (kontakt['matchId'] ?? '').trim();
      final partnerId = (kontakt['partnerId'] ?? '').trim();
      if (matchId.isEmpty || partnerId.isEmpty) continue;
      if (getMatchById(matchId) != null) continue;
      if (getMatchByPartnerId(partnerId) != null) continue;
      final qrCount = _matches.where((m) => m.isQrContact).length;
      if (qrCount >= maxQrContacts) break;
      final name = (kontakt['name'] ?? '').trim();
      final match = Match(
        id: matchId,
        partner: UserProfile(
          id: partnerId,
          name: name.isEmpty ? 'Unbekannt' : name,
          bio: '',
        ),
        matchedAt: DateTime.now(),
        photosUnlocked: true,
        isQrContact: true,
      );
      _matches.add(match);
      _messages[matchId] = _messages[matchId] ?? [];
      await _persistQrContact(match);
      angelegt++;
    }
    return angelegt;
  }
}
