// Der Backup-Code wird nur noch auf Knopfdruck vorgelesen
// (NUTZERWUNSCH 20.12.2026).
//
// DER NUTZERWUNSCH: "Der Nutzer möchte, dass der Backup-Code NICHT
// automatisch komplett vorgelesen wird - nur noch auf KNOPFDRUCK
// ('Laut vorlesen'). Umsetzung: der Geheimnis-Bereich bekommt
// excludeFromSemantics (oder equivalent) + einen deutlichen Knopf
// 'Laut vorlesen' (der dann vorliest), plus kurzer Hinweis, dass der
// Code sonst nicht vorgelesen wird."
//
// WAS HIER GEPRÜFT WIRD:
//   * der Code steht im Dialog, aber NICHT im Vorlese-Baum des
//     Screenreaders (ExcludeSemantics),
//   * der Hinweis sagt, dass der Code nicht automatisch vorgelesen
//     wird,
//   * der Knopf "Laut vorlesen" liest den Code WIRKLICH vor (die
//     Ankündigung geht an die Barrierefreiheits-Schnittstelle).
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/screens/privacy/privacy_screen.dart';
import 'package:thestia/services/chat/encryption_service.dart';
import 'package:thestia/services/chat/prekey_service.dart';
import 'package:thestia/services/storage/local_storage.dart';
import 'package:thestia/services/storage/secure_storage.dart';

import '../support/plugin_mocks.dart';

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

/// Der Keystore ohne Plugin.
class _Keystore implements SecureProfileStore {
  @override
  Future<String?> read() async => null;

  @override
  Future<void> write(String value) async {}

  @override
  Future<void> delete() async {}
}

/// Der Verschlüsselungs-Dienst: liefert einen festen Code.
class _Verschluesselung extends EncryptionService {
  @override
  Future<String?> createEncryptedBackup(String password) async =>
      'TEST_BACKUP_CODE_1234';

  @override
  Future<void> restoreFromBackup(String backupBase64, String password) async {}
}

/// Der PreKey-Dienst für den Test.
class _PreKeys extends PreKeyService {
  _PreKeys() : super(EncryptionService());

  @override
  Future<void> publishOwnPreKeysFromStore() async {}
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SharedPreferences.getInstance();
    await mockPfadProvider();
    await supabase.Supabase.initialize(
      url: 'https://example.supabase.co',
      publishableKey: 'test-key',
      authOptions: const supabase.FlutterAuthClientOptions(
        autoRefreshToken: false,
        persistSession: false,
        detectSessionInUri: false,
      ),
    );
  });

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    mockKeystore();
  });

  /// Zeigt den Datenschutz-Screen mit dem Backup-Ablauf.
  Future<void> zeige(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 3000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          localStorageProvider.overrideWithValue(_Speicher()),
          secureProfileStoreProvider.overrideWithValue(_Keystore()),
          encryptionServiceProvider.overrideWithValue(_Verschluesselung()),
          preKeyServiceProvider.overrideWithValue(_PreKeys()),
        ],
        child: const MaterialApp(home: PrivacyScreen()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  /// Scrollt bis zum Ziel.
  Future<void> scrolleZu(WidgetTester tester, Finder ziel) async {
    for (var i = 0; i < 60 && ziel.evaluate().isEmpty; i++) {
      await tester.timedDrag(
        find.byType(Scrollable).first,
        const Offset(0, -300),
        const Duration(milliseconds: 300),
      );
      await tester.pump(const Duration(milliseconds: 120));
    }
  }

  /// Pumpt eine feste Zahl von Frames (Dialoge brauchen etwas).
  Future<void> pumpFrames(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 120));
    }
  }

  /// Erstellt das Backup und öffnet den Code-Dialog.
  Future<void> codeDialog(WidgetTester tester) async {
    await scrolleZu(tester, find.byIcon(Icons.download_outlined));
    await tester.ensureVisible(find.byIcon(Icons.download_outlined));
    await tester.pump();
    await tester.tap(find.byIcon(Icons.download_outlined));
    await pumpFrames(tester);

    await tester.enterText(
      find.byType(TextFormField).first,
      'ein-sehr-langes-passwort',
    );
    await tester.enterText(
      find.byType(TextFormField).last,
      'ein-sehr-langes-passwort',
    );
    await pumpFrames(tester);
    await tester.tap(
      find.widgetWithText(
        FilledButton,
        L10n.tWithoutContext('privacy.backupCreateBtn'),
      ),
    );
    await pumpFrames(tester);
    expect(find.text('TEST_BACKUP_CODE_1234'), findsOneWidget);
  }

  group('Der Backup-Code und das Vorlesen', () {
    testWidgets('der Code steht nicht im Vorlese-Baum des Screenreaders', (
      tester,
    ) async {
      await zeige(tester);
      await codeDialog(tester);

      expect(tester.takeException(), isNull);
      // NUTZERWUNSCH 20.12.2026: excludeFromSemantics - der Code wird
      // beim Wischen nicht mehr automatisch vorgelesen.
      final schutz = find.ancestor(
        of: find.text('TEST_BACKUP_CODE_1234'),
        matching: find.byType(ExcludeSemantics),
      );
      expect(
        schutz,
        findsWidgets,
        reason:
            'Der Geheimnis-Bereich muss hinter ExcludeSemantics stehen '
            '(Flutter selbst baut solche Schirme auch sonst - zählt ist '
            'der mit dem Code).',
      );
      expect(
        find.bySemanticsLabel('TEST_BACKUP_CODE_1234'),
        findsNothing,
        reason:
            'Der Code darf NICHT im Vorlese-Baum stehen - sonst liest '
            'der Screenreader ihn beim Wischen vor.',
      );
    });

    testWidgets('der Hinweis sagt, dass der Code nicht vorgelesen wird', (
      tester,
    ) async {
      await zeige(tester);
      await codeDialog(tester);

      expect(
        find.text(L10n.tWithoutContext('privacy.backupNoAutoRead')),
        findsOneWidget,
        reason: 'Der Nutzer muss wissen, warum er nichts hört.',
      );
      expect(
        find.text(L10n.tWithoutContext('privacy.backupSpeakBtn')),
        findsOneWidget,
        reason: 'Der Knopf "Laut vorlesen" muss deutlich da sein.',
      );
    });

    testWidgets('"Laut vorlesen" liest den Code vor', (tester) async {
      await zeige(tester);

      // Die Ankündigungen der Barrierefreiheits-Schnittstelle
      // aufzeichnen - darunter muss der Code sein.
      final meldungen = <Map<Object?, Object?>>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMessageHandler('flutter/accessibility', (message) async {
            if (message != null) {
              // Der Kanal spricht StandardMessageCodec (siehe
              // SystemChannels.accessibility).
              final decoded = const StandardMessageCodec().decodeMessage(
                message,
              );
              if (decoded is Map) meldungen.add(decoded);
            }
            return null;
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMessageHandler('flutter/accessibility', null);
      });

      await codeDialog(tester);
      await tester.tap(
        find.text(L10n.tWithoutContext('privacy.backupSpeakBtn')),
      );
      await pumpFrames(tester);

      expect(tester.takeException(), isNull);
      final ansagen = meldungen
          .where((m) => m['type'] == 'announce')
          .map((m) => (m['data'] as Map)['message'] as String? ?? '')
          .toList();
      expect(
        ansagen.any((a) => a.contains('TEST_BACKUP_CODE_1234')),
        isTrue,
        reason:
            'Der Knopf muss den Code WIRKLICH vorlesen - nur auf '
            'Knopfdruck, aber dann vollständig.',
      );
    });
  });
}
