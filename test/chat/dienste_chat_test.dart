// Der Chat-Speicher - Matches, Verlauf, QR-Kontakte, Kontowechsel.
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/services/chat/chat_service.dart 238 offene Zeilen. Getestet war
// die Grundfunktion des Verlaufs - die Kontowechsel-Trennung, die
// Legacy-Migration, die QR-Kontakte, die Löschwege und der Export
// waren offen.
//
// DER GRUND: Dieser Speicher hält alles, was lokal von Chats übrig
// bleibt. Zwei Versprechen hängen daran: Konto B sieht auf demselben
// Gerät NIE die Daten von Konto A (deswegen die Namensräume und das
// Leeren beim Wechsel), und die QR-Kontakte überleben einen Neustart.
// Beides ist Datenschutz - und beides war ungetestet.
//
// DER WEG: Hive in einem Temp-Ordner (echte Datei-Arbeit, deshalb
// normale Tests und keine Widget-Tests - Muster aus
// test/chat/chat_service_persistence_test.dart). Der Schlüssel der
// verschlüsselten Boxen liegt im Keystore-Ersatz.
//
// WAS HIER GEPRÜFT WIRD:
//   * die Box-Namen sind pro Konto getrennt,
//   * der Besitzerwechsel leert alles In-Memory,
//   * Altbestände (vor dem Namensraum) werden einmalig umgezogen -
//     auch die Fälle "leer" und "Ziel schon befüllt",
//   * QR-Kontakte: Anlegen, Limit, Wiederherstellen, Löschen,
//   * Verlauf: Opt-in, Limit, Hydration, Löschen,
//   * Matches: anlegen, wiederherstellen, Partner tauschen, auflösen,
//   * Nachrichten: Dedup, Ungelesen-Zähler, Lösch-Hinweis,
//   * Export/Import und die Account-Löschung.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

import 'package:thestia/models/chat/message.dart';
import 'package:thestia/models/profile/user_profile.dart';
import 'package:thestia/services/chat/chat_service.dart';
import 'package:thestia/services/storage/secure_hive.dart';

import '../support/plugin_mocks.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory temp;

  setUpAll(() async {
    // DER KEYSTORE: die Boxen sind AES-256-verschlüsselt.
    mockKeystore();
  });

  setUp(() async {
    // Jeder Test bekommt ein eigenes Verzeichnis (die Boxen sind sonst
    // noch offen).
    temp = await Directory.systemTemp.createTemp('thesia_chat_dienste');
    Hive.init(temp.path);
  });

  tearDown(() async {
    await Hive.close();
    // Der Ordner bleibt liegen: unter parallelen Testdateien kann ein
    // anderer Test Hive gerade noch schreiben. Das Betriebssystem räumt
    // den Temp-Ordner später auf.
  });

  /// Eine Nachricht.
  Message nachricht(String id, String text) => Message(
    id: id,
    senderId: 'partner-1',
    receiverId: 'ich',
    text: text,
    timestamp: DateTime.now(),
  );

  /// Ein Partner-Profil.
  UserProfile profil(String id, String name) =>
      UserProfile(id: id, name: name, bio: '');

  group('Die Box-Namen', () {
    test('sind pro Konto getrennt', () {
      expect(ChatService.historyBoxNameFor(null), 'chat_history');
      expect(ChatService.historyBoxNameFor('ich'), 'chat_history_ich');
      expect(ChatService.qrBoxNameFor(null), 'qr_contacts');
      expect(
        ChatService.qrBoxNameFor('ich'),
        'qr_contacts_ich',
        reason:
            'Unterschiedliche Besitzer brauchen IMMER unterschiedliche '
            'Boxen - sonst sieht Konto B die Chats von Konto A.',
      );
    });
  });

  group('Der Besitzerwechsel', () {
    test('leert Matches und Nachrichten', () async {
      final service = ChatService();
      await service.setOwner('ich');
      final match = service.createMatch(profil('partner-1', 'Mira'));
      service.addMessage(match.id, nachricht('m1', 'Hallo'));

      await service.setOwner('andi');

      expect(service.getMatches(), isEmpty);
      expect(service.getMessages(match.id), isEmpty);
    });

    test('derselbe Besitzer ändert nichts', () async {
      final service = ChatService();
      await service.setOwner('ich');
      final match = service.createMatch(profil('partner-1', 'Mira'));

      await service.setOwner('ich');

      expect(
        service.getMatches(),
        hasLength(1),
        reason: 'Ein erneutes Setzen desselben Besitzers darf nichts leeren.',
      );
      expect(match.id, isNotEmpty);
    });
  });

  group('Die Legacy-Migration', () {
    test('zieht den Altbestand in den Namensraum um', () async {
      // DER WEG: Die alte Box (ohne Suffix) existiert mit Inhalt.
      final alt = await SecureHive.instance.openBox<String>('chat_history');
      await alt.put('match_alt', '[]');
      await alt.close();

      final service = ChatService();
      await service.setOwner('ich');

      final neu = await SecureHive.instance.openBox<String>('chat_history_ich');
      expect(
        neu.get('match_alt'),
        '[]',
        reason:
            'Der Altbestand darf beim Umzug nicht verloren gehen - der '
            'Nutzer würde seinen Verlauf verlieren.',
      );
      expect(
        await Hive.boxExists('chat_history'),
        isFalse,
        reason: 'Nach dem Umzug ist die Altbox weg.',
      );
    });

    test('eine leere Altbox wird nur gelöscht', () async {
      final alt = await SecureHive.instance.openBox<String>('chat_history');
      await alt.close();

      final service = ChatService();
      await service.setOwner('ich');

      expect(await Hive.boxExists('chat_history'), isFalse);
    });

    test('ein schon umgezogener Bestand wird nur aufgeräumt', () async {
      final alt = await SecureHive.instance.openBox<String>('chat_history');
      await alt.put('match_alt', '[]');
      await alt.close();
      final ziel = await SecureHive.instance.openBox<String>(
        'chat_history_ich',
      );
      await ziel.put('match_alt', '["schon da"]');
      await ziel.close();

      final service = ChatService();
      await service.setOwner('ich');

      final neu = await SecureHive.instance.openBox<String>('chat_history_ich');
      expect(
        neu.get('match_alt'),
        '["schon da"]',
        reason: 'Der vorhandene Bestand gewinnt - nichts wird überschrieben.',
      );
      expect(await Hive.boxExists('chat_history'), isFalse);
    });
  });

  group('Die Account-Löschung', () {
    test('nimmt Boxen und Inhalt mit', () async {
      final service = ChatService();
      await service.setOwner('ich');
      service.setHistoryPersistence(true);
      final match = service.createMatch(profil('partner-1', 'Mira'));
      service.addMessage(match.id, nachricht('m1', 'Hallo'));
      await Future<void>.delayed(const Duration(milliseconds: 100));

      await service.deleteOwnedData('ich');

      expect(service.getMatches(), isEmpty);
      expect(service.getMessages(match.id), isEmpty);
      expect(
        await Hive.boxExists('chat_history_ich'),
        isFalse,
        reason: 'Die Verlaufs-Box muss weg sein (DSGVO, Account-Löschung).',
      );
    });
  });

  group('Die QR-Kontakte', () {
    test('ohne Besitzer wird nichts wiederhergestellt', () async {
      final service = ChatService();

      await service.restoreQrContacts();

      expect(
        service.getMatches(),
        isEmpty,
        reason:
            'Ohne Besitzer könnte die Legacy-Box Daten eines anderen '
            'Kontos enthalten.',
      );
    });

    test('werden angelegt und überleben einen Neustart', () async {
      final service = ChatService();
      await service.setOwner('ich');
      final match = service.createQrContact(profil('partner-1', 'Mira'));
      expect(match, isNotNull);
      expect(match!.isQrContact, isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 100));

      // Der Neustart (neuer Dienst, dieselbe Box).
      final neu = ChatService();
      await neu.setOwner('ich');
      await neu.restoreQrContacts();

      expect(neu.getMatchByPartnerId('partner-1'), isNotNull);
    });

    test('ein doppelter Kontakt wird nicht doppelt angelegt', () async {
      final service = ChatService();
      await service.setOwner('ich');
      final erst = service.createQrContact(profil('partner-1', 'Mira'));

      final zweit = service.createQrContact(profil('partner-1', 'Mira'));

      expect(
        zweit!.id,
        erst!.id,
        reason: 'Kein Duplikat - sonst wächst die Liste unmerklich.',
      );
      expect(service.getMatches(), hasLength(1));
      // Kurz ruhen, bis das Speichern (im Hintergrund) durch ist.
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });

    test('das Limit ist fünf', () async {
      final service = ChatService();
      await service.setOwner('ich');
      for (var i = 0; i < 5; i++) {
        service.createQrContact(profil('partner-$i', 'Person $i'));
      }

      expect(
        service.createQrContact(profil('partner-99', 'Neu')),
        isNull,
        reason:
            'Beim Maximum gibt es null - der Aufrufer bietet das Löschen '
            'eines Kontakts an (KEIN stiller Verdrängungs-Löschen).',
      );
      // Kurz ruhen, bis das Speichern (im Hintergrund) durch ist.
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });

    test('das Löschen nimmt Match und Speicher', () async {
      final service = ChatService();
      await service.setOwner('ich');
      service.setHistoryPersistence(true);
      final match = service.createQrContact(profil('partner-1', 'Mira'))!;
      await Future<void>.delayed(const Duration(milliseconds: 100));

      service.deleteQrContact(match.id);
      await Future<void>.delayed(const Duration(milliseconds: 100));

      expect(service.getMatchById(match.id), isNull);

      final neu = ChatService();
      await neu.setOwner('ich');
      await neu.restoreQrContacts();
      expect(
        neu.getMatchByPartnerId('partner-1'),
        isNull,
        reason:
            'Auch nach dem Neustart darf der gelöschte Kontakt nicht wieder da sein.',
      );
    });

    test('ein normaler Chat ist kein QR-Kontakt', () async {
      final service = ChatService();
      await service.setOwner('ich');
      final match = service.createMatch(profil('partner-1', 'Mira'));

      service.deleteQrContact(match.id);

      expect(
        service.getMatchById(match.id),
        isNotNull,
        reason: 'Nur echte QR-Kontakte dürfen hier gelöscht werden.',
      );
    });

    test(
      'kaputte Einträge beim Wiederherstellen werden übersprungen',
      () async {
        final box = await SecureHive.instance.openBox<String>(
          ChatService.qrBoxNameFor('ich'),
        );
        await box.put('match_kaputt', 'kein JSON');
        await box.close();

        final service = ChatService();
        await service.setOwner('ich');
        await service.restoreQrContacts();

        expect(service.getMatches(), isEmpty);
      },
    );
  });

  group('Der Verlauf', () {
    test('wird mit Limit gespeichert', () async {
      final service = ChatService();
      await service.setOwner('ich');
      service.setHistoryPersistence(true, limit: 2);
      final match = service.createMatch(profil('partner-1', 'Mira'));
      for (var i = 0; i < 4; i++) {
        service.addMessage(match.id, nachricht('m$i', 'Text $i'));
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));

      final neu = ChatService();
      await neu.setOwner('ich');
      neu.setHistoryPersistence(true, limit: 2);
      await neu.hydrateHistory(match.id);

      expect(
        neu.getMessages(match.id),
        hasLength(2),
        reason: 'Das Nutzerlimit gilt auch nach dem Neustart.',
      );
    });

    test('das Abschalten leert die gespeicherte Historie', () async {
      final service = ChatService();
      await service.setOwner('ich');
      service.setHistoryPersistence(true);
      final match = service.createMatch(profil('partner-1', 'Mira'));
      service.addMessage(match.id, nachricht('m1', 'Hallo'));
      await Future<void>.delayed(const Duration(milliseconds: 100));

      service.setHistoryPersistence(false);
      await Future<void>.delayed(const Duration(milliseconds: 100));

      final box = Hive.box<String>(ChatService.historyBoxNameFor('ich'));
      expect(
        box.get(match.id),
        isNull,
        reason: 'Wer abschaltet, bekommt einen leeren Speicher.',
      );
    });

    test('ohne Opt-in wird nichts geladen', () async {
      final service = ChatService();
      await service.setOwner('ich');

      await service.hydrateHistory('match_x');

      expect(service.getMessages('match_x'), isEmpty);
    });

    test('ohne Besitzer wird nichts geladen', () async {
      final service = ChatService();
      service.setHistoryPersistence(true);

      await service.hydrateHistory('match_x');

      expect(service.getMessages('match_x'), isEmpty);
    });

    test('die Hydration verschmilzt mit eingetroffenen Nachrichten', () async {
      final service = ChatService();
      await service.setOwner('ich');
      service.setHistoryPersistence(true);
      final match = service.createMatch(profil('partner-1', 'Mira'));
      service.addMessage(match.id, nachricht('m1', 'Frisch'));
      await Future<void>.delayed(const Duration(milliseconds: 100));

      // In der Box liegt zusätzlich ein älterer Stand (so sieht es nach
      // einem Neustart aus, wenn in der Ladelücke etwas eingeht).
      final box = Hive.box<String>(ChatService.historyBoxNameFor('ich'));
      await box.put(
        match.id,
        jsonEncode(<Object>[
          nachricht('m0', 'Alt').toJson(),
          nachricht('m1', 'Frisch').toJson(),
        ]),
      );

      await service.hydrateHistory(match.id);

      final texte = service.getMessages(match.id).map((m) => m.text).toList();
      expect(
        texte,
        containsAll(<String>['Alt', 'Frisch']),
        reason:
            'Eine Nachricht, die in der Ladelücke eingeht, darf nicht '
            'verschwinden.',
      );
      expect(
        service.getMessages(match.id),
        hasLength(2),
        reason: 'Die bereits bekannte Nachricht wird nicht doppelt geladen.',
      );
    });

    test('ein kaputter Eintrag wird übersprungen', () async {
      final box = await SecureHive.instance.openBox<String>(
        ChatService.historyBoxNameFor('ich'),
      );
      await box.put('match_kaputt', 'kein JSON');
      await box.close();

      final service = ChatService();
      await service.setOwner('ich');
      service.setHistoryPersistence(true);
      await service.hydrateHistory('match_kaputt');

      expect(service.getMessages('match_kaputt'), isEmpty);
    });

    test('clearLocalHistory leert eine offene Box', () async {
      final service = ChatService();
      await service.setOwner('ich');
      service.setHistoryPersistence(true);
      final match = service.createMatch(profil('partner-1', 'Mira'));
      service.addMessage(match.id, nachricht('m1', 'Hallo'));
      await Future<void>.delayed(const Duration(milliseconds: 100));

      await service.clearLocalHistory();

      final box = Hive.box<String>(ChatService.historyBoxNameFor('ich'));
      expect(box.get(match.id), isNull);
    });

    test('clearLocalHistory öffnet auch eine geschlossene Box', () async {
      final service = ChatService();
      await service.setOwner('ich');
      service.setHistoryPersistence(true);
      final match = service.createMatch(profil('partner-1', 'Mira'));
      service.addMessage(match.id, nachricht('m1', 'Hallo'));
      await Future<void>.delayed(const Duration(milliseconds: 100));
      await Hive.box<String>(ChatService.historyBoxNameFor('ich')).close();

      await service.clearLocalHistory();

      final box = await SecureHive.instance.openBox<String>(
        ChatService.historyBoxNameFor('ich'),
      );
      expect(
        box.get(match.id),
        isNull,
        reason:
            'Die Löschung darf nicht am Zustand der Box hängen - sie '
            'läuft auch nach dem Neustart.',
      );
    });
  });

  group('Die Matches', () {
    test('werden angelegt und gefunden', () {
      final service = ChatService();
      final match = service.createMatch(profil('partner-1', 'Mira'));

      expect(service.getMatches(), hasLength(1));
      expect(service.getMatchById(match.id), isNotNull);
      expect(service.getMatchById('gibt es nicht'), isNull);
      expect(service.getMatchByPartnerId('partner-1')!.id, match.id);
      expect(service.getMatchByPartnerId('unbekannt'), isNull);
    });

    test('ein importierter Kontakt behält seine ID', () {
      final service = ChatService();
      service.restoreMatch('match_alt', 'partner-1', 'Mira');
      service.restoreMatch('match_alt', 'partner-1', 'Mira');

      expect(service.getMatches(), hasLength(1));
      expect(service.getMatchById('match_alt')!.isQrContact, isTrue);
    });

    test('ein Server-Match wird lokal angelegt', () {
      final service = ChatService();
      final match = service.restoreServerMatch(
        'match_42',
        profil('partner-1', 'Mira'),
        DateTime.now(),
      );
      expect(match, isNotNull);

      final nochmal = service.restoreServerMatch(
        'match_42',
        profil('partner-1', 'Mira'),
        DateTime.now(),
      );
      expect(
        nochmal!.id,
        'match_42',
        reason: 'Ein vorhandenes Match wird nicht ersetzt.',
      );
    });

    test('der Partner kann getauscht werden', () {
      final service = ChatService();
      final match = service.createMatch(profil('partner-1', 'Mira'));

      service.updatePartner(match.id, profil('partner-1', 'Mira mit Namen'));
      expect(service.getMatchById(match.id)!.partner.name, 'Mira mit Namen');

      service.updatePartner('gibt es nicht', profil('x', 'X'));
      expect(service.getMatches(), hasLength(1));
    });

    test('auflösen entfernt Match und Nachrichten', () {
      final service = ChatService();
      final match = service.createMatch(profil('partner-1', 'Mira'));
      service.addMessage(match.id, nachricht('m1', 'Hallo'));

      expect(service.dissolveMatch(match.id), isTrue);
      expect(service.getMatchById(match.id), isNull);
      expect(service.getMessages(match.id), isEmpty);
      expect(
        service.dissolveMatch(match.id),
        isFalse,
        reason: 'Ein zweites Löschen meldet "war schon weg".',
      );
    });

    test('zurücksetzen legt auf Wunsch ein frisches Match an', () {
      final service = ChatService();
      final match = service.createMatch(profil('partner-1', 'Mira'));
      service.addMessage(match.id, nachricht('m1', 'Alt'));

      service.resetMatch(match.id, partner: profil('partner-1', 'Mira'));
      final neu = service.getMatchByPartnerId('partner-1')!;

      expect(
        service.getMessages(neu.id),
        isEmpty,
        reason: 'Der alte Verlauf darf den neuen Zufallschat nicht überleben.',
      );

      service.resetMatch(neu.id);
      expect(service.getMatches(), isEmpty);
    });
  });

  group('Die Nachrichten', () {
    test('werden nach ID dedupliziert', () {
      final service = ChatService();
      final match = service.createMatch(profil('partner-1', 'Mira'));
      service.addMessage(match.id, nachricht('m1', 'Hallo'));
      service.addMessage(match.id, nachricht('m1', 'Hallo'));

      expect(
        service.getMessages(match.id),
        hasLength(1),
        reason: 'Relay-Redelivery darf keine zweite Blase erzeugen.',
      );
    });

    test('der Ungelesen-Zähler zählt hoch und zurück', () {
      final service = ChatService();
      final match = service.createMatch(profil('partner-1', 'Mira'));

      service.incrementUnread(match.id);
      service.incrementUnread(match.id);
      expect(service.getMatchById(match.id)!.unreadCount, 2);

      service.markRead(match.id);
      expect(service.getMatchById(match.id)!.unreadCount, 0);

      service.incrementUnread('gibt es nicht');
      service.markRead('gibt es nicht');
      expect(service.getMatches(), hasLength(1));
    });

    test('eine gelöschte Nachricht wird zum Hinweis', () {
      final service = ChatService();
      final match = service.createMatch(profil('partner-1', 'Mira'));
      service.addMessage(match.id, nachricht('m1', 'Peinlich'));
      final stichtag = DateTime(2026, 12, 1, 12);

      expect(
        service.applyDeletion(
          match.id,
          'm1',
          noticeText: 'Diese Nachricht wurde gelöscht',
          timestamp: stichtag,
        ),
        isTrue,
      );

      final ersetzt = service.getMessages(match.id).single;
      expect(ersetzt.type, MessageType.notice);
      expect(ersetzt.text, 'Diese Nachricht wurde gelöscht');

      // Idempotent: ein zweiter Löschauftrag ändert nichts.
      expect(
        service.applyDeletion(
          match.id,
          'm1',
          noticeText: 'Nochmal',
          timestamp: stichtag,
        ),
        isFalse,
      );
    });

    test('nichts zu ersetzen meldet false', () {
      final service = ChatService();
      final match = service.createMatch(profil('partner-1', 'Mira'));

      expect(
        service.applyDeletion(
          match.id,
          'm1',
          noticeText: 'X',
          timestamp: DateTime.now(),
        ),
        isFalse,
      );
      expect(
        service.applyDeletion(
          'gibt es nicht',
          'm1',
          noticeText: 'X',
          timestamp: DateTime.now(),
        ),
        isFalse,
      );
    });
  });

  group('Export und Import', () {
    test('der Export enthält Speicher und Box', () async {
      final service = ChatService();
      await service.setOwner('ich');
      service.setHistoryPersistence(true);
      final match = service.createMatch(profil('partner-1', 'Mira'));
      service.addMessage(match.id, nachricht('m1', 'Hallo'));
      await Future<void>.delayed(const Duration(milliseconds: 100));
      // Ein Eintrag, der NUR in der Box liegt (anderer Chat).
      final box = Hive.box<String>(ChatService.historyBoxNameFor('ich'));
      await box.put('match_nur_box', '[]');

      final export = await service.exportHistory();

      expect(export[match.id], isNotNull);
      expect(
        '${export[match.id]}',
        contains('Hallo'),
        reason: 'Der Export muss die Nachrichten enthalten.',
      );
      expect(
        export.containsKey('match_nur_box'),
        isTrue,
        reason:
            'Auch Chats, die nur verschlüsselt vorliegen, gehören in '
            'den Export.',
      );
    });

    test('ein kaputter Box-Eintrag trübt den Export nicht', () async {
      final service = ChatService();
      await service.setOwner('ich');
      service.setHistoryPersistence(true);
      final box = await SecureHive.instance.openBox<String>(
        ChatService.historyBoxNameFor('ich'),
      );
      await box.put('match_kaputt', 'kein JSON');

      final export = await service.exportHistory();

      expect(export.containsKey('match_kaputt'), isFalse);
    });

    test('die QR-Kontakte gehen mit Original-IDs raus', () async {
      final service = ChatService();
      await service.setOwner('ich');
      final match = service.createQrContact(profil('partner-1', 'Mira'))!;

      final export = service.exportQrContacts();

      expect(export.single['matchId'], match.id);
      expect(export.single['partnerId'], 'partner-1');
      expect(export.single['name'], 'Mira');
      // Kurz ruhen, bis das Speichern (im Hintergrund) durch ist.
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });

    test('der Import schreibt alles in die Box', () async {
      final service = ChatService();
      await service.setOwner('ich');

      final anzahl = await service.importHistory(<String, List<Message>>{
        'match_import': [nachricht('m1', 'Importiert')],
      });

      expect(anzahl, 1);
      expect(service.getMessages('match_import').single.text, 'Importiert');
      await Future<void>.delayed(const Duration(milliseconds: 100));
      final box = Hive.box<String>(ChatService.historyBoxNameFor('ich'));
      expect(
        box.get('match_import'),
        contains('Importiert'),
        reason: 'Der Import aktiviert die Persistenz implizit.',
      );
    });
  });
}
