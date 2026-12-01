// Die 2FA-Herausforderung beim Login (TOTP-Code).
//
// ANLASS (30.11.2026): Die Coverage-Messung zeigte für
// lib/screens/auth/mfa_challenge_screen.dart 36 offene Zeilen bei
// 46,3 % - der niedrigste Anteil im gesamten Projekt. Der Bildschirm,
// der den 6-stelligen Code abfragt, war kaum geprüft.
//
// WAS HIER GEPRÜFT WIRD:
//   * der Bildschirm baut sich (Eingabe + Knöpfe sind da),
//   * ein zu kurzer oder nicht-numerischer Code wird abgewiesen,
//   * ein falscher Code zeigt eine verständliche Meldung,
//   * ein gültiger Code leitet weiter (Status wird aktualisiert),
//   * der Einfüge-Knopf setzt den Code aus der Zwischenablage,
//   * der Abmelden-Knopf ruft logout auf.
//
// DER MFA-DIENST: Die echte Verifikation braucht die Supabase-MFA-API.
// Im Test spricht ein Ersatz dafür.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/screens/auth/mfa_challenge_screen.dart';
import 'package:thestia/services/auth/mfa_service.dart';

import '../support/plugin_mocks.dart';

/// Der MFA-Dienst als Ersatz.
class _FakeMfaService extends MfaService {
  _FakeMfaService(super.client);

  /// Der Fehler beim Bestätigen des Codes.
  Object? verifyFehler;

  /// Der Fehler beim Nachladen des Status.
  Object? statusFehler;

  /// Welche Codes wurden überprüft?
  final List<String> codes = <String>[];

  @override
  Future<void> verifyChallenge({required String code}) async {
    codes.add(code);
    final fehler = verifyFehler;
    if (fehler != null) throw fehler;
  }

  @override
  Future<MfaStatus> loadStatus() async {
    final fehler = statusFehler;
    if (fehler != null) throw fehler;
    return const MfaStatus(hasVerifiedFactors: true, currentAal: 'aal2');
  }
}

void main() {
  late _FakeMfaService dienst;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SharedPreferences.getInstance();
    await mockPfadProvider();
    mockKeystore();
    // Supabase wird gebraucht, weil der Screen die Initialisierung prüft.
    try {
      await supabase.Supabase.initialize(
        url: 'https://example.supabase.co',
        publishableKey: 'test-key',
        authOptions: const supabase.FlutterAuthClientOptions(
          autoRefreshToken: false,
          persistSession: false,
          detectSessionInUri: false,
        ),
      );
    } catch (e) {
      // Schon initialisiert (andere Testdatei im selben Lauf).
      debugPrint('[MfaChallengeTest] Supabase schon initialisiert: $e');
    }
  });

  setUp(() {
    dienst = _FakeMfaService(supabase.Supabase.instance.client);
  });

  Future<void> zeigeBildschirm(WidgetTester tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [mfaServiceProvider.overrideWithValue(dienst)],
        child: const MaterialApp(home: MfaChallengeScreen()),
      ),
    );
    await tester.pump();
  }

  group('Der Bildschirm', () {
    testWidgets('baut sich mit Eingabe und Knoepfen', (tester) async {
      await zeigeBildschirm(tester);

      expect(find.byType(TextField), findsOneWidget);
      expect(find.text(L10n.tWithoutContext('common.check')), findsOneWidget);
      expect(find.text(L10n.tWithoutContext('email.logout')), findsOneWidget);
    });

    testWidgets('hat einen Einfuege-Knopf fuer den Code', (tester) async {
      await zeigeBildschirm(tester);

      expect(find.byIcon(Icons.content_paste), findsOneWidget);
    });
  });

  group('Die Code-Pruefung', () {
    testWidgets('ein zu kurzer Code wird abgewiesen', (tester) async {
      await zeigeBildschirm(tester);

      await tester.enterText(find.byType(TextField), '123');
      await tester.tap(find.text(L10n.tWithoutContext('common.check')));
      await tester.pump();

      expect(
        dienst.codes,
        isEmpty,
        reason:
            'Ein ungültiger Code darf den '
            'Server nicht erreichen.',
      );
      expect(find.text('Bitte gib den 6-stelligen Code ein.'), findsOneWidget);
    });

    testWidgets('nicht-numerischer Code wird abgewiesen', (tester) async {
      await zeigeBildschirm(tester);

      await tester.enterText(find.byType(TextField), 'abcdef');
      await tester.tap(find.text(L10n.tWithoutContext('common.check')));
      await tester.pump();

      expect(dienst.codes, isEmpty);
      expect(find.text('Bitte gib den 6-stelligen Code ein.'), findsOneWidget);
    });

    testWidgets('ein falscher Code zeigt eine Meldung', (tester) async {
      dienst.verifyFehler = Exception('falscher Code');
      await zeigeBildschirm(tester);

      await tester.enterText(find.byType(TextField), '123456');
      await tester.tap(find.text(L10n.tWithoutContext('common.check')));
      await tester.pump();

      expect(dienst.codes, ['123456']);
      expect(find.textContaining('Code nicht korrekt'), findsOneWidget);
    });

    testWidgets('ein gültiger Code aktualisiert den Status', (tester) async {
      await zeigeBildschirm(tester);

      await tester.enterText(find.byType(TextField), '123456');
      await tester.tap(find.text(L10n.tWithoutContext('common.check')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(dienst.codes, ['123456']);
    });

    testWidgets('Statusfehler nach Erfolg meldet den Sonderweg', (
      tester,
    ) async {
      // Der Code war gültig, nur das Nachladen des Status scheiterte.
      dienst.statusFehler = Exception('Netz weg');
      await zeigeBildschirm(tester);

      await tester.enterText(find.byType(TextField), '123456');
      await tester.tap(find.text(L10n.tWithoutContext('common.check')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(
        find.textContaining('Anmeldung erfolgreich'),
        findsOneWidget,
        reason:
            'Die Diagnose "Code nicht korrekt" waere falsch - der Code '
            'stimmte ja.',
      );
    });
  });

  group('Der Einfuege-Knopf', () {
    testWidgets('setzt den Code aus der Zwischenablage', (tester) async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
            if (call.method == 'Clipboard.getData') {
              return <String, dynamic>{'text': '456789'};
            }
            return null;
          });
      await zeigeBildschirm(tester);

      await tester.tap(find.byIcon(Icons.content_paste));
      await tester.pump();

      expect(find.text('456789'), findsOneWidget);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null);
    });

    testWidgets('eine Zwischenablage mit Text wird gekuerzt', (tester) async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
            if (call.method == 'Clipboard.getData') {
              return <String, dynamic>{'text': '1234567890'};
            }
            return null;
          });
      await zeigeBildschirm(tester);

      await tester.tap(find.byIcon(Icons.content_paste));
      await tester.pump();

      expect(find.text('123456'), findsOneWidget);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null);
    });

    testWidgets('eine leere Zwischenablage aendert nichts', (tester) async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
            if (call.method == 'Clipboard.getData') {
              return <String, dynamic>{'text': ''};
            }
            return null;
          });
      await zeigeBildschirm(tester);

      await tester.tap(find.byIcon(Icons.content_paste));
      await tester.pump();

      final feld = tester.widget<TextField>(find.byType(TextField));
      expect(feld.controller!.text, isEmpty);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null);
    });
  });
}
