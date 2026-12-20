// Der Verlauf-Schalter: EIN Default für alle Stellen (Zettel-Punkt 11).
//
// DER FEHLER (BEFUND 20.12.2026): `chatHistoryLocalEnabledProvider`
// (das Gate für den Datenexport) las `?? false`, während der Chat-Dienst
// (chat_provider.dart) UND die Einstellungs-Kachel
// (chathistorytilestate.dart) den lokalen Verlauf ohne Berühren als AN
// sehen (`?? true`). Die UI zeigte "An", der Export ließ die Chats weg.
//
// WAS HIER GEPRÜFT WIRD:
//   * ohne Berühren antwortet der Provider wie Chat-Dienst und UI: AN,
//   * ein ausdrückliches "aus" gilt überall als AUS,
//   * ein ausdrückliches "an" gilt überall als AN,
//   * die Einstellungs-Kachel liest mit demselben Default.
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:thestia/providers/chat/chat_provider.dart';
import 'package:thestia/services/storage/local_storage.dart';

/// Der Speicher im RAM.
class _Speicher implements LocalStorage {
  final Map<String, String> _daten = <String, String>{};

  @override
  Future<void> saveString(String key, String value) async =>
      _daten[key] = value;

  @override
  Future<String?> getString(String key) async => _daten[key];

  @override
  Future<void> saveBool(String key, bool value) async =>
      _daten[key] = value.toString();

  @override
  Future<bool?> getBool(String key) async =>
      _daten[key] == null ? null : _daten[key] == 'true';

  @override
  Future<void> remove(String key) async => _daten.remove(key);

  @override
  Future<void> saveInt(String key, int value) async =>
      _daten[key] = value.toString();

  @override
  Future<int?> getInt(String key) async =>
      _daten[key] == null ? null : int.tryParse(_daten[key]!);
}

void main() {
  /// Liest den Schalter so, wie es Chat-Dienst und UI tun.
  ///
  /// (chat_provider.dart und chathistorytilestate.dart lesen beide
  /// `getBool('chat_history_local') ?? true`.)
  Future<bool> wieDienstUndUi(_Speicher speicher) async =>
      await speicher.getBool('chat_history_local') ?? true;

  group('Der Verlauf-Schalter', () {
    test('ohne Berühren antwortet der Export wie Dienst und UI', () async {
      final speicher = _Speicher();
      final container = ProviderContainer(
        overrides: [localStorageProvider.overrideWithValue(speicher)],
      );
      addTearDown(container.dispose);

      final exportWert = await container.read(
        chatHistoryLocalEnabledProvider.future,
      );
      final dienstWert = await wieDienstUndUi(speicher);

      expect(
        exportWert,
        dienstWert,
        reason:
            'Zettel-Punkt 11: alle Stellen müssen dieselbe Antwort geben - '
            'die UI zeigt "An", dann muss auch der Export "An" annehmen.',
      );
      expect(
        exportWert,
        isTrue,
        reason: 'Der Standard des lokalen Verlaufs ist AN.',
      );
    });

    test('ein ausdrückliches "aus" gilt überall als aus', () async {
      final speicher = _Speicher();
      await speicher.saveBool('chat_history_local', false);
      final container = ProviderContainer(
        overrides: [localStorageProvider.overrideWithValue(speicher)],
      );
      addTearDown(container.dispose);

      expect(
        await container.read(chatHistoryLocalEnabledProvider.future),
        await wieDienstUndUi(speicher),
      );
      expect(
        await container.read(chatHistoryLocalEnabledProvider.future),
        isFalse,
      );
    });

    test('ein ausdrückliches "an" gilt überall als an', () async {
      final speicher = _Speicher();
      await speicher.saveBool('chat_history_local', true);
      final container = ProviderContainer(
        overrides: [localStorageProvider.overrideWithValue(speicher)],
      );
      addTearDown(container.dispose);

      expect(
        await container.read(chatHistoryLocalEnabledProvider.future),
        await wieDienstUndUi(speicher),
      );
      expect(
        await container.read(chatHistoryLocalEnabledProvider.future),
        isTrue,
      );
    });

    test('die Einstellungs-Kachel liest mit demselben Default', () {
      // Der Schalter ohne Berühren: die Kachel liest `?? true` - das
      // ist die sichtbare UI-Vorgabe, an die sich der Export hält.
      final quelle = File(
        'lib/screens/settings/parts/chathistorytilestate.dart',
      ).readAsStringSync();
      expect(
        quelle,
        contains("getBool('chat_history_local') ?? true"),
        reason:
            'Die Kachel darf ihren Default nicht ändern, ohne dass der '
            'Export mitzieht - beide lesen denselben Speicher.',
      );
    });
  });
}
