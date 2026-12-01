// Die Erinnerungsliste: der Stillstand-Hinweis und die Eingabe.
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/screens/chat/bucket_list_sheet.dart offene Zeilen - der
// Stillstand-Hinweis (die Liste ist alt und der Chat ruhig) und die
// Eingabe über die Tastatur.
//
// DER GRUND: Die Erinnerungsliste sammelt Pläne zu zweit. Liegt sie
// wochenlang still, ist das oft kein "vergessen", sondern "nicht
// mehr im Kopf" - ein sanfter Hinweis bringt sie zurück, ohne zu
// mahnen. Und wer eine Idee tippt und Enter drückt, erwartet, dass
// sie ankommt (ohne Umweg über den Knopf).
//
// WAS HIER GEPRÜFT WIRD:
//   * bei einer alten Liste und ruhigem Chat steht der Hinweis da
//     (mit der Zahl der Tage),
//   * ein Eintrag geht auch über die Tastatur raus (Enter).
//
// OHNE SERVER: Der Dienst ist ein Hand-Fake - es geht KEINE Anfrage
// raus. Das Alter der Einträge kommt aus ihrem Anlegedatum.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/models/chat/find_match_models.dart';
import 'package:thestia/providers/chat/chat_provider.dart';
import 'package:thestia/screens/chat/bucket_list_sheet.dart';
import 'package:thestia/services/chat/chat_service.dart';
import 'package:thestia/services/dating_hour/find_your_match_service.dart';

/// Hand-Fake des Dienstes für die Erinnerungsliste.
class _FakeBucketService extends FindYourMatchService {
  _FakeBucketService(super.client);

  /// Die Einträge, die der Server liefert.
  List<BucketItem> eintraege = const [];

  /// Die Texte, die hinzugefügt wurden.
  final List<String> hinzugefuegt = [];

  @override
  Future<List<BucketItem>> bucketItems(int matchId) async => eintraege;

  @override
  Future<int?> bucketAdd(int matchId, String text) async {
    hinzugefuegt.add(text);
    return 1;
  }

  @override
  Future<bool> bucketToggle(int itemId) async => true;

  @override
  Future<bool> bucketDelete(int itemId) async => true;
}

void main() {
  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  /// Baut das Blatt mit dem Fake.
  Future<_FakeBucketService> zeigeBlatt(
    WidgetTester tester, {
    List<BucketItem> eintraege = const [],
  }) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final service = _FakeBucketService(
      // DER CLIENT: Der Fake beantwortet alles selbst - der Client wird
      // nie benutzt. `autoRefreshToken: false`, weil der Client sonst
      // einen periodischen Timer startet.
      supabase.SupabaseClient(
        'https://example.supabase.co',
        'test-key',
        authOptions: const supabase.AuthClientOptions(autoRefreshToken: false),
      ),
    );
    service.eintraege = eintraege;

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          findYourMatchServiceProvider.overrideWithValue(service),
          chatProvider.overrideWith((ref) => ChatNotifier(ChatService())),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: BucketListSheet(
              matchId: 42,
              partnerName: 'Mira',
              myId: 'ich',
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return service;
  }

  group('Der Stillstand-Hinweis', () {
    testWidgets('steht bei alter Liste und ruhigem Chat', (tester) async {
      await zeigeBlatt(
        tester,
        eintraege: [
          BucketItem(
            id: 1,
            text: 'Sonnenaufgang auf dem Deich',
            createdBy: 'ich',
            done: false,
            createdAt: DateTime.now().subtract(const Duration(days: 20)),
          ),
        ],
      );

      expect(tester.takeException(), isNull);
      final kontext = tester.element(find.byType(BucketListSheet));
      expect(
        find.textContaining(
          L10n.tf(kontext, 'bucket.staleNote', {'days': '20'}),
        ),
        findsOneWidget,
        reason:
            'Der Hinweis nennt die Zahl der Tage - sonst ist "alt" '
            'nicht einschätzbar.',
      );
    });

    testWidgets('bei frischer Liste steht er nicht', (tester) async {
      await zeigeBlatt(
        tester,
        eintraege: [
          BucketItem(
            id: 1,
            text: 'Heute Abend kochen',
            createdBy: 'ich',
            done: false,
            createdAt: DateTime.now(),
          ),
        ],
      );

      expect(
        find.byIcon(Icons.wb_twilight_outlined),
        findsNothing,
        reason: 'Eine frische Liste braucht keinen Rückhol-Hinweis.',
      );
    });
  });

  group('Die Eingabe', () {
    testWidgets('ein Eintrag geht auch über die Tastatur raus', (tester) async {
      final service = await zeigeBlatt(tester);

      await tester.enterText(find.byType(TextField), 'Fahrrad fahren');
      await tester.pump();
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(tester.takeException(), isNull);
      expect(
        service.hinzugefuegt,
        contains('Fahrrad fahren'),
        reason:
            'Enter muss denselben Weg gehen wie der Knopf - sonst '
            'denkt der Nutzer, die Idee sei angekommen.',
      );
    });
  });
}
