import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/widgets.dart' show WidgetsBinding, AppLifecycleState;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:thestia/models/chat/match.dart';
import 'package:thestia/models/chat/message.dart';
import 'package:thestia/models/profile/user_profile.dart';
import 'package:thestia/services/chat/chat_service.dart';
import 'package:thestia/services/storage/local_storage.dart';
import 'package:thestia/services/server/notification_service.dart';
import 'package:thestia/services/auth/supabase_service.dart';
import 'package:thestia/utils/common/constants.dart';
import 'package:thestia/utils/common/best_effort.dart';

/// Match-ID des aktuell im VORDERGRUND geöffneten Chats (sonst null).
///
/// Die Chat-Screens setzen den Wert beim Einstieg und löschen ihn im
/// dispose. [ChatNotifier] nutzt ihn, um die Lokal-Benachrichtigung für
/// eingehende Nachrichten zu UNTERDRÜCKEN, wenn die Nachricht gerade
/// sichtbar ist (Nutzerwunsch: "keine Benachrichtigung, wenn ich die
/// Nachricht schon sehe").
final activeChatIdProvider = StateProvider<String?>((ref) => null);

/// Partner-ID des aktuell geöffneten Chats (paralleler Zustand zu
/// [activeChatIdProvider]): Der FCM-Foreground-Handler kennt nur die
/// Absender-UUID aus den Push-Metadaten, nicht die lokale Match-ID -
/// die Unterdrückung für Server-Pushes läuft deshalb über diese ID.
final activeChatPeerIdProvider = StateProvider<String?>((ref) => null);

/// True, wenn die App gerade im Vordergrund ist.
bool appInForeground() =>
    WidgetsBinding.instance.lifecycleState == null ||
    WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;

/// SHA-256-Kurzform einer Nutzer-ID (Audit 4, L-4/L-6).
///
/// Die Push-Transport-Metadaten (FCM-Datenpaket, UnifiedPush-Body)
/// tragen nur noch diese Kurzform (`from_hash`) - die rohe UUID ging
/// sonst an Google bzw. an den (ggf. öffentlichen) UnifiedPush-
/// Betreiber: "wer schreibt mit wem" war trotz E2E-Chat sichtbar.
/// Die Unterdrückung "Chat ist offen" rechnet dieselbe Kurzform lokal
/// nach (Muss zum Server-Code in notify-user/index.ts passen).
String shortIdHash(String id) {
  return sha256.convert(utf8.encode(id)).toString().substring(0, 32);
}

/// True, wenn für einen Push mit Absender-Kurzform [fromHash] gerade
/// die Benachrichtigung unterdrückt werden soll (Chat mit dem Absender
/// offen + Vordergrund).
bool shouldSuppressNotificationForPeer(WidgetRef? ref, String fromHash) {
  if (ref == null || fromHash.isEmpty) return false;
  final openPeer = ref.read(activeChatPeerIdProvider);
  return openPeer != null &&
      shortIdHash(openPeer) == fromHash &&
      appInForeground();
}

/// Verwaltet Matches und Chats. Reagiert auf Likes aus dem Swipe.
class ChatNotifier extends StateNotifier<List<Match>> {
  ChatNotifier(this._chat) : super(_chat.getMatches());

  final ChatService _chat;

  /// Opt-in (v0.8.0): verschlüsselter lokaler Chat-Verlauf.
  /// [limit]: null = kompletter Verlauf, sonst max. N Nachrichten.
  void setHistoryPersistence(bool enabled, {int? limit}) =>
      _chat.setHistoryPersistence(enabled, limit: limit);

  /// Besitzerwechsel (Login/Logout, Audit Kontowechsel): Trennt Verlauf,
  /// Kontakte und State pro Konto. Bei Login werden die eigenen
  /// QR-Kontakte wiederhergestellt, bei Logout (null) wird nur geleert.
  Future<void> setOwner(String? userId) async {
    await _chat.setOwner(userId);
    if (!mounted) return;
    if (userId == null) {
      state = [];
    } else {
      await _chat.restoreQrContacts();
      if (mounted) state = _chat.getMatches();
    }
  }

  /// Löscht alle eigenen Chat-Boxen vom Gerät (Account-Löschung).
  Future<void> deleteOwnedData(String userId) async {
    await _chat.deleteOwnedData(userId);
    if (mounted) state = [];
  }

  /// Lädt den gespeicherten Verlauf eines Matches (Opt-in aktiv).
  /// Aktualisiert nach dem Hydrate den State, damit die UI SOFORT neu
  /// zeichnet (Fix "Verlauf lädt nicht direkt": Das Hydrate füllte nur
  /// die interne Map, ohne den Provider-State zu berühren - der Chat
  /// blieb leer, bis ein anderes Event ein Rebuild auslöste).
  Future<void> hydrateHistory(String matchId) async {
    await _chat.hydrateHistory(matchId);
    if (mounted) state = _chat.getMatches();
  }

  /// Erzeugt ein Match aus einem gelikten Profil.
  void addMatch(UserProfile partner, {WidgetRef? ref}) {
    _chat.createMatch(partner);
    state = _chat.getMatches();
    if (ref != null) {
      _notifyMatch(partner, ref);
    }
  }

  /// Findet oder erstellt einen Chat mit einem Nutzer (via QR-Scan).
  ///
  /// QR-Kontakte sind PERSISTENT ("gespeicherte Profile", max.
  /// [ChatService.maxQrContacts]) - sie überleben den App-Neustart, damit
  /// man offline gescannte Personen später anschreiben kann.
  ///
  /// Prüft zuerst, ob bereits ein Match/Chat mit diesem Nutzer existiert
  /// (per Partner-ID - die Match-ID ist lokal generiert und beim Scan noch
  /// unbekannt). Gibt das MATCH zurück (nicht das Partner-Profil): Die
  /// Chat-Route braucht die Match-ID. Vorher wurde die Partner-ID
  /// navigiert, wodurch der Chat-Detail-Screen "Dieser Chat existiert
  /// nicht mehr" zeigte.
  ///
  /// Liefert `null`, wenn das Maximum erreicht ist - der Aufrufer bietet
  /// dann an, zuerst einen gespeicherten Kontakt zu löschen.
  Match? findOrCreateMatch(String peerId) {
    // Prüfe, ob bereits ein Chat existiert.
    final existing = _chat.getMatchByPartnerId(peerId);
    if (existing != null) return existing;

    // Neuen QR-Kontakt anlegen (Name/Profil lädt der Screen asynchron
    // vom Server nach; offline bleibt der Platzhalter "Unbekannt").
    final profile = UserProfile(id: peerId, name: 'Unbekannt', bio: '');
    final match = _chat.createQrContact(profile);
    if (match != null) {
      state = _chat.getMatches();
    }
    return match;
  }

  /// Aktualisiert das Partner-Profil eines Matches (z. B. QR-Kontakt, der
  /// nachträglich vom Server mit echtem Namen/Vorstellung befüllt wird).
  void updatePartner(String matchId, UserProfile partner) {
    _chat.updatePartner(matchId, partner);
    state = _chat.getMatches();
  }

  /// Entfernt einen persistenten QR-Kontakt ("Gespeichertes Profil
  /// löschen"): Match, Verlauf und lokale Speicherung.
  void deleteQrContact(String matchId) {
    _chat.deleteQrContact(matchId);
    state = _chat.getMatches();
  }

  /// Legt ein lokales Match mit der SERVER-Match-ID an (für Chats aus dem
  /// Funken-Tab, die nur serverseitig existieren). Existiert bereits eines,
  /// wird es zurückgegeben.
  Match? restoreServerMatch(
    String matchId,
    UserProfile partner,
    DateTime matchedAt,
  ) {
    final match = _chat.restoreServerMatch(matchId, partner, matchedAt);
    if (match != null) {
      state = _chat.getMatches();
    }
    return match;
  }

  /// Stellt persistierte QR-Kontakte nach dem App-Start wieder her
  /// ("gespeicherte Profile" überleben den Neustart).
  Future<void> restorePersistedQrContacts() async {
    await _chat.restoreQrContacts();
    // Wird im Provider-Builder unawaited gestartet: Ist der Container in
    //zwischen invalidiert (Logout, Container-Wechsel), wäre die Zuweisung
    // ein "Bad state: ... after dispose"-Crash.
    if (mounted) state = _chat.getMatches();
  }

  /// QR-Kontakte aus dem Speicher (für den Datenexport): enthält die
  /// ORIGINAL-Match-IDs, damit importierte Verläufe wieder zuordnenbar
  /// sind.
  List<Map<String, String>> exportQrContacts() => _chat.exportQrContacts();

  /// Spielt importierte Chat-Verläufe aus dem Datenexport zurück
  /// (Datenschutz -> "Daten importieren").
  ///
  /// Liefert die Zahl der wiederhergestellten Nachrichten.
  Future<int> importHistory(Map<String, List<Message>> data) async {
    final count = await _chat.importHistory(data);
    if (mounted) state = _chat.getMatches();
    return count;
  }

  /// Spielt importierte QR-Kontakte aus dem Datenexport zurück
  /// (Datenschutz -> "Daten importieren") - mit ihren Original-Match-IDs,
  /// damit die importierten Verläufe wieder am richtigen Kontakt hängen.
  ///
  /// Liefert die Zahl der angelegten Kontakte.
  Future<int> importQrContacts(List<Map<String, String>> kontakte) async {
    final count = await _chat.importQrContacts(kontakte);
    if (mounted) state = _chat.getMatches();
    return count;
  }

  /// Liefert Nachrichten eines Matches.
  List<Message> messagesFor(String matchId) => _chat.getMessages(matchId);

  /// Hängt eine (echte P2P-)Nachricht an, ohne Mock-Auto-Reply auszulösen.
  /// Wird für gesendete UND empfangene Nachrichten des E2E-Chats genutzt.
  ///
  /// BEFUND (09.11.2026, Betreiber): "Zudem sollen Chats mit
  /// ungelesenen Nachrichten hervorgehoben und oben in der Liste sein."
  /// Dafür muss der Zähler geführt werden - er wurde vorher NIE erhöht
  /// (nur auf 0 zurückgesetzt), damit konnte nichts angezeigt werden.
  ///
  /// Gezählt wird nur, wenn
  ///  - die Nachricht vom PARTNER kommt (nicht von mir selbst), und
  ///  - der Chat gerade NICHT offen ist (sonst ist die Nachricht
  ///    sichtbar - ein Zählerstand wäre eine Falschmeldung).
  void addMessage(String matchId, Message msg, {WidgetRef? ref}) {
    _chat.addMessage(matchId, msg);
    _countUnread(matchId, msg, ref);
    state = _chat.getMatches();
    if (ref != null) {
      _maybeNotifyMessage(matchId, msg, ref);
    }
  }

  /// Zählt eine eingehende Nachricht als ungelesen (BEFUND 09.11.2026).
  void _countUnread(String matchId, Message msg, WidgetRef? ref) {
    // BEFUND (09.11.2026, Testlauf): `SupabaseService.currentUser` wirft
    // eine Assertion, wenn Supabase NICHT initialisiert ist (Limit-Modus
    // oder Test). Der Zähler darf daran nicht scheitern - deshalb wird
    // die ID über einen sicheren Zugriff geholt.
    final myId = _eigeneUserId();
    if (myId.isEmpty) return;
    // Eigene Nachricht: nie zählen.
    if (msg.isFrom(myId)) return;
    // Offener Chat: die Nachricht ist sichtbar - nicht zählen.
    final open = ref?.read(activeChatIdProvider);
    if (open != null && open == matchId) return;
    _chat.incrementUnread(matchId);
  }

  /// Liefert ein einzelnes Match anhand seiner ID.
  Match? getMatchById(String matchId) => _chat.getMatchById(matchId);

  /// Ersetzt eine gelöschte Nachricht durch einen Hinweis.
  ///
  /// BEFUND (11.11.2026): "Nachricht für alle löschen" - der Empfänger
  /// ersetzt die Nachricht durch den Hinweis "Diese Nachricht wurde
  /// gelöscht".
  bool applyDeletion(
    String matchId,
    String messageId, {
    required String noticeText,
    DateTime? timestamp,
  }) {
    final geaendert = _chat.applyDeletion(
      matchId,
      messageId,
      noticeText: noticeText,
      timestamp: timestamp ?? DateTime.now(),
    );
    if (geaendert) state = _chat.getMatches();
    return geaendert;
  }

  /// Markiert Nachrichten eines Matches als gelesen.
  void markRead(String matchId) {
    _chat.markRead(matchId);
    state = _chat.getMatches();
  }

  /// Löst ein Match auf (entfernt Match und zugehörige Nachrichten).
  ///
  /// Gibt `true` zurück, wenn das Match erfolgreich gelöst wurde.
  /// Die eigene User-ID - ohne zu werfen.
  ///
  /// BEFUND (09.11.2026): `SupabaseService.currentUser` wirft, wenn
  /// Supabase nicht initialisiert ist (Limit-Modus, Tests). Für den
  /// Ungelesen-Zähler darf das nicht zu einem Absturz führen.
  String _eigeneUserId() {
    try {
      if (!SupabaseService.isInitialized) return '';
      return SupabaseService.currentUser?.id ?? '';
    } on Object {
      // Absichtlich verschluckt: ohne eigene ID lässt sich nicht
      // unterscheiden, ob eine Nachricht von mir oder vom Partner kommt.
      return '';
    }
  }

  bool dissolveMatch(String matchId) {
    final success = _chat.dissolveMatch(matchId);
    if (success) {
      state = _chat.getMatches();
    }
    return success;
  }

  /// Löst alle lokalen Matches mit [personId] auf (Audit 4, H4).
  ///
  /// Blockieren und "Funke beenden" müssen auch den lokalen Chat-State
  /// kippen: solange das Match lokal stand, zogen Presence und die
  /// P2P-Wiederherstellung die Verbindung zum Blockierten immer wieder
  /// auf - die serverseitige Sperre wurde über den WebRTC-Kanal umgangen.
  void dissolveMatchesWith(String personId) {
    final betroffen = state
        .where((m) => m.partner.id == personId)
        .map((m) => m.id)
        .toList();
    var geaendert = false;
    for (final id in betroffen) {
      geaendert = _chat.dissolveMatch(id) || geaendert;
    }
    if (geaendert) {
      state = _chat.getMatches();
    }
  }

  /// Setzt ein Match vollständig zurück (L): verwirft alten Chat-State und
  /// legt ggf. ein neues, leeres Match an.
  void resetMatch(String matchId, {UserProfile? partner}) {
    _chat.resetMatch(matchId, partner: partner);
    state = _chat.getMatches();
  }

  void _maybeNotifyMessage(String matchId, Message msg, WidgetRef ref) {
    // Nur für eingehende Nachrichten (NICHT von mir selbst). Die ID kommt
    // aus der Supabase-Session; Demo-Fallback nur für den lokalen Modus
    // (Fix: AppConstants-Demo-ID kippte die Erkennung bei Session-Lücken).
    final myId = SupabaseService.currentUser?.id ?? AppConstants.currentUserId;
    if (msg.isFrom(myId)) return;
    final match = _chat.getMatchById(matchId);
    if (match == null) return;
    // NUTZERWUNSCH: Kein Notification-Ping, wenn der Chat GEÖFFNET ist und
    // die Nachricht gerade auf dem Bildschirm erscheint. Im Hintergrund
    // (App pausiert) zeigt die System-Benachrichtigung die Nachricht an.
    final open = ref.read(activeChatIdProvider);
    if (open != null && open == matchId && appInForeground()) return;
    ref
        .read(notificationServiceProvider)
        .showMessageNotification(
          id:
              matchId.hashCode ^
              (DateTime.now().millisecondsSinceEpoch & 0xFFFFFF),
          title: match.partner.name,
          body: msg.text,
          ref: ref,
        );
  }

  void _notifyMatch(UserProfile partner, WidgetRef ref) {
    ref
        .read(notificationServiceProvider)
        .showMatchNotification(
          id: partner.id.hashCode,
          title: 'Neuer Funke!',
          body: 'Du und ${partner.name} haben sich gegenseitig geliked 🎉',
          ref: ref,
        );
  }
}

/// Provider für den Chat-Service.
///
/// WICHTIG: Der lokale Chatverlauf ist **standardmäßig AN** (und dann
/// voll, "Kompletter Verlauf"). Er wird **lokal verschlüsselt** (SecureHive,
/// AES-256) gespeichert und verlässt das Gerät nicht; im
/// Einstellungs-Screen kann der Nutzer ihn auf "Aus" oder "200 Nachrichten
/// pro Chat" stellen.
///
/// BEFUND (13.11.2026): Dieser Kommentar behauptete vorher "standardmäßig
/// NICHT persistiert ... Opt-in" - der Code stellte aber auf "an" um
/// (`?? true`). Ein Kommentar, der dem Code widerspricht, ist der
/// Beginn der nächsten falschen Entscheidung.
final chatServiceProvider = Provider<ChatService>((ref) {
  return ChatService();
});

/// Provider für Matches & Nachrichten.
final chatProvider = StateNotifierProvider<ChatNotifier, List<Match>>((ref) {
  final service = ref.watch(chatServiceProvider);
  final notifier = ChatNotifier(service);
  // Opt-in-Einstellung (Geräte-lokal) beim Start anwenden - fail-safe
  // gekapselt, damit Tests/Container ohne localStorage nicht brechen.
  unawaited(() async {
    // Ohne Storage läuft der Chat einfach ohne Verlauf.
    await bestEffort('setHistoryPersistence', () async {
      final storage = ref.read(localStorageProvider);
      final enabled = await storage.getBool('chat_history_local') ?? true;
      final limitRaw = await storage.getBool('chat_history_all');
      final limit = (limitRaw ?? true) ? null : 200;
      service.setHistoryPersistence(enabled, limit: limit);
    });
    // Persistente QR-Kontakte ("gespeicherte Profile") nach dem Start
    // wiederherstellen - Maximal 5, einzeln löschbar.
    // Best-effort: Ohne Restore funktioniert der Chat trotzdem.
    await bestEffort('restorePersistedQrContacts', () async {
      await notifier.restorePersistedQrContacts();
    });
  }());
  return notifier;
});

/// Hilfsprovider, um den Notification-Service in Provider-Buildern
/// verfügbar zu machen, ohne direkte Singleton-Nutzung.
final notificationServiceProvider = Provider<NotificationService>((ref) {
  return NotificationService.instance;
});

/// Ob der verschlüsselte lokale Chat-Verlauf aktiv ist (v0.8.0) - für
/// den Datenexport: Chats landen nur im Export, wenn der Nutzer den
/// Verlauf eingeschaltet hat.
final chatHistoryLocalEnabledProvider = FutureProvider<bool>((ref) async {
  try {
    final v = await ref
        .watch(localStorageProvider)
        .getBool('chat_history_local');
    // EIN DEFAULT FÜR ALLE (BEFUND 20.12.2026, Zettel-Punkt 11): Der
    // Chat-Dienst (chat_provider.dart, "?? true") und die
    // Einstellungs-Kachel (chathistorytilestate.dart, "?? true") sehen
    // den lokalen Verlauf ohne Berühren als AN. Dieser Provider las
    // "?? false" - der Datenexport ließ damit Chats weg, obwohl die UI
    // "An" zeigte. Jetzt antworten alle Stellen gleich: Standard AN.
    return v ?? true;
  } catch (_) {
    return true;
  }
});
