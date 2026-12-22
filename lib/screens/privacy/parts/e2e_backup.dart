// Die E2E-Identität: verschlüsseltes Key-Backup (Migration Roadmap
// 0.6) - seit 19.12.2026 unter Datenschutz & Account.
//
// DER UMZUG (NUTZERWUNSCH 19.12.2026): "Vielleicht sollte das mit E2E
// Identität auch zu Datenschutz und Account unter/oberhalb von Deine
// Daten irgendwie da." Die Funktion stand vorher in den Einstellungen
// (settings_screen.dart) - sie ist jetzt komplett hier, in den
// Einstellungen bleibt nichts davon.
//
// DER WEG: Die Hauptdatei war zu lang (> 1000 Zeilen). Die beiden
// Abläufe stehen deshalb hier als Teil der Hauptdatei (part of) - so
// bleiben die privaten Namen unverändert.
//
// WAS DAS BACKUP IST (einfach gesagt): Es sichert die Schlüssel der
// Chats, die E2E-Identität. Es ist für DASSELBE Konto gedacht, zum
// Beispiel nach einer Neuinstallation. Es sichert KEINE Profildaten
// und keine Einstellungen - dafür gibt es "Meine Daten exportieren".

part of '../privacy_screen.dart';

/// Erstellt ein passwortverschlüsseltes Backup der Signal-Identität und
/// zeigt es zum Kopieren an. Der Nutzer bewahrt den Code selbst auf
/// (Passwortmanager/Papier) - kein Cloud-Zwang.
Future<void> _e2eBackupErstellen(BuildContext context, WidgetRef ref) async {
  final pwCtrl = TextEditingController();
  final pw2Ctrl = TextEditingController();
  final formKey = GlobalKey<FormState>();

  final confirmed = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(L10n.t(context, 'privacy.backupChoosePw')),
      content: Form(
        key: formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextFormField(
              enableIMEPersonalizedLearning: false,
              controller: pwCtrl,
              obscureText: true,
              autofocus: true,
              decoration: InputDecoration(
                labelText: L10n.t(ctx, 'privacy.backupPw'),
              ),
              validator: (v) => v != null && v.length >= 8
                  ? null
                  : L10n.t(ctx, 'privacy.backupPwShort'),
            ),
            const SizedBox(height: 12),
            TextFormField(
              enableIMEPersonalizedLearning: false,
              controller: pw2Ctrl,
              obscureText: true,
              decoration: InputDecoration(
                labelText: L10n.t(ctx, 'privacy.backupPwRepeat'),
              ),
              validator: (v) => v == pwCtrl.text
                  ? null
                  : L10n.t(ctx, 'privacy.backupPwMismatch'),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(false),
          child: Text(L10n.t(ctx, 'common.cancel')),
        ),
        FilledButton(
          // BEFUND (15.11.2026, gefunden von einem Test): Vorher
          // schloss der Dialog IMMER - auch bei einem zu kurzen oder
          // verschiedenen Passwort (`pop(validate())` schließt, auch
          // wenn `validate()` false ergibt). Der Nutzer tippte auf
          // "Backup erstellen", der Dialog war weg, der Fehlerhinweis
          // (den die Prüfung zwar zeigt) verschwand mit ihm - und es
          // passierte gar nichts.
          //
          // JETZT: Der Dialog bleibt offen, solange die Angaben nicht
          // stimmen. Der Fehlerhinweis bleibt sichtbar.
          onPressed: () {
            if (formKey.currentState!.validate()) {
              Navigator.of(ctx).pop(true);
            }
          },
          child: Text(L10n.t(ctx, 'privacy.backupCreateBtn')),
        ),
      ],
    ),
  );
  if (confirmed != true || !context.mounted) return;

  final blob = await ref
      .read(encryptionServiceProvider)
      .createEncryptedBackup(pwCtrl.text);
  if (!context.mounted) return;
  if (blob == null) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(L10n.t(context, 'privacy.backupCreateFailed'))),
    );
    return;
  }

  await showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(L10n.t(ctx, 'privacy.backupCodeTitle')),
      content: SizedBox(
        width: double.maxFinite,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // DER CODE IST EIN GEHEIMNIS (NUTZERWUNSCH 20.12.2026):
              // "der Backup-Code [soll] nicht automatisch komplett
              // vorgelesen werden - nur noch auf KNOPFDRUCK". Deshalb
              // steht der Code AUSSERHALB des Vorlese-Baums
              // (excludeFromSemantics): der Screenreader liest ihn beim
              // Wischen nicht mehr vor. Vorlesen kann man ihn weiter -
              // bewusst, über den Knopf darunter.
              ExcludeSemantics(
                child: SelectableText(
                  blob,
                  style: const TextStyle(fontSize: 11, fontFamily: 'monospace'),
                ),
              ),
              const SizedBox(height: 12),
              Text(
                L10n.t(ctx, 'privacy.backupNoAutoRead'),
                style: Theme.of(ctx).textTheme.bodySmall,
              ),
              const SizedBox(height: 8),
              FilledButton.tonalIcon(
                onPressed: () => SemanticsService.sendAnnouncement(
                  View.of(ctx),
                  blob,
                  TextDirection.ltr,
                ),
                icon: const Icon(Icons.volume_up),
                label: Text(L10n.t(ctx, 'privacy.backupSpeakBtn')),
              ),
              const SizedBox(height: 12),
              Text(
                L10n.t(ctx, 'privacy.backupKeepSafe'),
                style: Theme.of(ctx).textTheme.bodySmall,
              ),
              const SizedBox(height: 8),
              // SELBSTREINIGUNG DER ZWISCHENABLAGE (Sicherheits-Check):
              // der kopierte Code ist ein Geheimnis - er soll nicht in
              // der Zwischenablage verweilen. Siehe
              // lib/utils/common/zwischenablage.dart.
              Text(
                L10n.t(ctx, 'privacy.backupClipboardHint'),
                style: Theme.of(ctx).textTheme.bodySmall,
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton.icon(
          onPressed: () {
            // Der Backup-Code ist ein Geheimnis: die Zwischenablage wird
            // nach kurzer Zeit automatisch geleert (Zwischenablage.kopieren).
            unawaited(Zwischenablage.kopieren(blob));
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text(L10n.t(context, 'privacy.backupCopied'))),
            );
          },
          icon: const Icon(Icons.copy),
          label: Text(L10n.t(ctx, 'common.copy')),
        ),
        FilledButton(
          onPressed: () => Navigator.of(ctx).pop(),
          child: Text(L10n.t(ctx, 'common.done')),
        ),
      ],
    ),
  );
}

/// Stellt die E2E-Identität aus einem Backup-Code wieder her und
/// veröffentlicht anschließend frische PreKeys auf dem Server, damit
/// Partner wieder verschlüsselte Sessions aufbauen können.
Future<void> _e2eBackupWiederherstellen(
  BuildContext context,
  WidgetRef ref,
) async {
  final proceed = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(L10n.t(context, 'privacy.restoreConfirmTitle')),
      content: Text(L10n.t(context, 'privacy.restoreOverwrite')),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(false),
          child: Text(L10n.t(ctx, 'common.cancel')),
        ),
        FilledButton(
          onPressed: () => Navigator.of(ctx).pop(true),
          child: Text(L10n.t(ctx, 'common.continue')),
        ),
      ],
    ),
  );
  if (proceed != true || !context.mounted) return;

  final blobCtrl = TextEditingController();
  final pwCtrl = TextEditingController();
  final restored = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(L10n.t(ctx, 'privacy.restoreEnterTitle')),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            enableIMEPersonalizedLearning: false,
            controller: blobCtrl,
            maxLines: 5,
            decoration: InputDecoration(
              labelText: L10n.t(context, 'privacy.backupPasteCode'),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            enableIMEPersonalizedLearning: false,
            controller: pwCtrl,
            obscureText: true,
            decoration: InputDecoration(
              labelText: L10n.t(ctx, 'privacy.restorePw'),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(false),
          child: Text(L10n.t(ctx, 'common.cancel')),
        ),
        FilledButton(
          onPressed: () => Navigator.of(ctx).pop(true),
          child: Text(L10n.t(ctx, 'privacy.restoreBtn')),
        ),
      ],
    ),
  );
  if (restored != true || !context.mounted) return;

  try {
    await ref
        .read(encryptionServiceProvider)
        .restoreFromBackup(blobCtrl.text.trim(), pwCtrl.text);
    // Frische PreKeys veröffentlichen, damit Partner wieder Sessions
    // aufbauen können (das Backup enthält keine One-Time-PreKeys).
    await ref.read(preKeyServiceProvider).publishOwnPreKeysFromStore();
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(L10n.t(context, 'privacy.restored'))),
    );
  } catch (_) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(L10n.t(context, 'privacy.restoreFailed'))),
    );
  }
}
