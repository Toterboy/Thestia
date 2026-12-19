// Die Konfiguration der Benachrichtigungen - Small-Icon und FCM-Kette.
//
// ANLASS (19.12.2026, NUTZERWÜNSCHE): "Das Herzsymbol bei den
// Benachrichtigungspopups außerhalb der App sieht nicht gut aus" und
// "wenn man nicht in der App ist aber man z. B. eine Nachricht bekommt,
// [soll man] diese Benachrichtigung erhalten und sie nicht nur still
// [bekommen]".
//
// WAS HIER GEPRÜFT WIRD (soweit ohne Gerät prüfbar):
//   * das Small-Icon ist eine reine Alpha-Maske: ein Vector Drawable,
//     dessen einzige Farbe WEISS ist - alles andere rendert Android
//     als grauen Klumpen (Test a),
//   * das alte PNG-Icon liegt nicht mehr daneben (doppelter
//     Ressourcenname wäre ein Build-Fehler),
//   * die Edge Function notify-user verschickt einen
//     NOTIFICATION-Payload (Test d): nur mit ihm zeigt Android
//     Hintergrund-Meldungen von selbst an - ein reiner Data-Payload
//     würde im Hintergrund NICHT angezeigt,
//   * die Android-Nutzlast nennt den App-Kanal, den Systemton und die
//     Vibration (Kanal + Ton + Vibration = hörbar, Test b),
//   * die iOS-Nutzlast trägt den Systemton (ohne `sound` ist eine
//     iOS-Benachrichtigung still),
//   * das Manifest setzt den Ersatzkanal für FCM.
//
// NICHT PRÜFBAR OHNE GERÄT: ob das Gerät tatsächlich klingelt und
// vibriert. Das hängt an Geräte-Einstellungen (z. B. MIUI
// "Benachrichtigungen stumm"), an der vom Nutzer gewährten
// POST_NOTIFICATIONS-Berechtigung und am Zustand der Kanäle vor dem
// Update. Die Prüfung hier sichert die ZUSPIELUNG ab - den Rest
// dokumentiert der Bericht.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final kleinesIcon = File(
    'android/app/src/main/res/drawable/notification_icon.xml',
  );
  final grossesIcon = Directory('android/app/src/main/res');
  final benachrichtiger = File('supabase/functions/notify-user/index.ts');
  final manifest = File('android/app/src/main/AndroidManifest.xml');

  test('Small-Icon: Vector Drawable, nur Weiss und Transparenz', () {
    expect(kleinesIcon.existsSync(), isTrue, reason: 'Das Icon fehlt.');
    final xml = kleinesIcon.readAsStringSync();

    expect(
      xml,
      contains('<vector'),
      reason:
          'Ein Vector Drawable rendert in jeder Größe scharf - das '
          'alte PNG wurde bei 24 dp zum verwaschenen Klumpen.',
    );

    // Jede Farbangabe im Icon: nur weiß. Transparenz kommt vom
    // Alpha-Kanal der Form, nicht von einer Farbe.
    final farben = RegExp(r'android:fillColor="([^"]*)"')
        .allMatches(xml)
        .map((m) => m.group(1))
        .toSet();
    expect(
      farben,
      {'#FFFFFF'},
      reason:
          'Das Small-Icon ist eine reine ALPHA-MASKE. Jede andere '
          'Farbe wird von Android nicht eingefärbt, sondern als grauer '
          'Klumpen gerendert (NUTZERWUNSCH: "sieht nicht gut aus").',
    );

    // Keine Umfärbung, kein Verlauf, kein zweiter Pfad mit Farbe.
    expect(xml, isNot(contains('tint')));
    expect(xml, isNot(contains('strokeColor')));
    expect(
      RegExp(r'#[0-9a-fA-F]{3,8}').allMatches(xml).map((m) => m.group(0)),
      everyElement(anyOf('#FFFFFF', '#00000000')),
      reason:
          'Auch in Kommentaren darf sich keine "falsche" Farbe '
          'einschleichen - das würde jemand kopieren.',
    );
  });

  test('Small-Icon: das alte PNG ist verschwunden', () {
    expect(
      File('android/app/src/main/res/drawable/notification_icon.png')
          .existsSync(),
      isFalse,
      reason:
          'PNG und Vector Drawable mit demselben Ressourcennamen '
          'wären ein Android-Build-Fehler.',
    );
    // ... und das Large-Icon (das DARF farbig sein) liegt in allen
    // Dichten vor.
    for (final dichte in ['mdpi', 'hdpi', 'xhdpi', 'xxhdpi', 'xxxhdpi']) {
      final datei = File(
        '${grossesIcon.path}/drawable-$dichte/notification_large_icon.png',
      );
      expect(
        datei.existsSync(),
        isTrue,
        reason:
            'notification_large_icon.png fehlt in drawable-$dichte - '
            'das Logo rechts neben dem Text.',
      );
    }
  });

  test('notify-user: Notification-Payload (kein reines Data-Paket)', () {
    final quelle = benachrichtiger.readAsStringSync();

    expect(
      quelle,
      contains('notification: { title, body: text }'),
      reason:
          'TEST (d): nur ein Notification-Payload zeigt Android im '
          'Hintergrund von selbst an. Ein reines Data-Paket bliebe '
          'unsichtbar, solange die App nicht läuft.',
    );
    expect(
      quelle,
      contains('data: { kind: kind, from_hash: fromHash }'),
      reason:
          'Die Metadaten für die Vordergrund-Unterdrückung bleiben '
          'erhalten (keine Inhalte, E2E).',
    );
  });

  test('notify-user: Kanal, Ton und Vibration für Android', () {
    final quelle = benachrichtiger.readAsStringSync();

    expect(
      quelle,
      contains('channel_id:'),
      reason:
          'TEST (b): ohne channel_id landet die Meldung im '
          'FCM-Ersatzkanal "Misc" (IMPORTANCE_DEFAULT) - auf vielen '
          'Geräten ohne Popup und still.',
    );
    expect(quelle, contains('sound: "default"'));
    expect(
      quelle,
      contains('default_vibrate_timings: true'),
      reason:
          'Vibration: auch für Geräte bis Android 7, wo nicht der '
          'Kanal, sondern die Nutzlast entscheidet.',
    );
    expect(quelle, contains('notification_priority: "PRIORITY_HIGH"'));
    expect(
      quelle,
      contains('channelByKind'),
      reason:
          'Die Kanal-Zuordnung je Art (Nachricht, Like, Funke ...) '
          'muss existieren - sonst greift der Ersatzkanal.',
    );
  });

  test('notify-user: iOS bekommt den Systemton', () {
    final quelle = benachrichtiger.readAsStringSync();

    expect(quelle, contains('apns:'));
    expect(quelle, contains('"interruption-level": "active"'));
    // Der Ton steht im aps-Block - OHNE `sound` ist eine iOS-Meldung
    // still, egal was der notification-Block sagt.
    final apsStart = quelle.indexOf('aps: {');
    expect(apsStart, greaterThan(0), reason: 'aps-Block fehlt.');
    final apsBlock = quelle.substring(apsStart, apsStart + 400);
    expect(
      apsBlock,
      contains('sound: "default"'),
      reason:
          'NUTZERWUNSCH: die Meldung muss HOERBAR sein - auch auf '
          'iOS. Ohne sound im aps-Block spielt das Gerät nichts ab.',
    );
  });

  test('Manifest: Ersatzkanal für FCM-Meldungen', () {
    final quelle = manifest.readAsStringSync();

    expect(
      quelle,
      contains('com.google.firebase.messaging.default_notification_channel_id'),
      reason:
          'Ohne diesen Eintrag nutzt FCM den eigenen Ersatzkanal '
          '"Misc" - dort gibt es kein Popup und auf manchen Geräten '
          'keinen Ton.',
    );
    expect(quelle, contains('android:value="messages_v2"'));
    expect(
      quelle,
      contains('com.google.firebase.messaging.default_notification_icon'),
      reason:
          'Ohne default_notification_icon zeigt Android einen '
          'weissen Punkt.',
    );
    expect(
      quelle,
      contains('android.permission.POST_NOTIFICATIONS'),
      reason:
          'Android 13+ verlangt die Berechtigung - ohne sie kommt '
          'JEDER Kanal still.',
    );
  });
}
