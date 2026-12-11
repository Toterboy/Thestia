// Die Methoden '_EinrichtungNavigation'.
//
// DER WEG: Die Klasse war zu lang (> 1000 Zeilen). Die Methoden
// liegen in einer EXTENSION auf dieselbe Klasse - so haben sie
// weiterhin Zugriff auf die privaten Felder, und der Aufrufer
// bleibt unverändert (`_methode(...)` ist derselbe Name).
//
// Der Test `code_datei_groessen_test` verhindert, dass die
// Hauptdatei wieder zu lang wird.

part of '../settings_privacy_once_screen.dart';

extension _EinrichtungNavigation on _SettingsPrivacyOnceScreenState {
  void _nextPage() {
    // KURZ-SETUP (11.12.2026): nur noch drei Seiten (Filter,
    // Sicherheit, Richtlinien). Was das Profil ausmacht (Vorstellung,
    // Interessen, Musik, Gewohnheiten, Geburtstags-Stil), lebt im
    // Profil-Edit und wird kontextbezogen nachgezogen - hier gibt es
    // pro Seite nichts mehr zu speichern.
    if (_currentPage < _SettingsPrivacyOnceScreenState._pageCount - 1) {
      _pageController.nextPage(
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeInOut,
      );
    }
  }

  Future<bool> _onWillPop() async {
    final leave =
        await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text(L10n.t(ctx, 'setup.abortTitle')),
            content: Text(L10n.t(ctx, 'setup.abortBody')),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: Text(L10n.t(ctx, 'setup.abortContinue')),
              ),
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(true),
                child: Text(L10n.t(ctx, 'setup.abortLater')),
              ),
            ],
          ),
        ) ??
        false;
    if (leave) {
      // UX-BEFUND (08.12.2026): "Abbrechen" war eine Sackgasse - der
      // Router zwang zurück in die Einrichtung. Jetzt: echter Ausstieg
      // ("später fortsetzen"); die Einrichtung bleibt über die
      // Einstellungen erreichbar (dort wird das Flag zurückgesetzt).
      await ref.read(settingsProvider.notifier).setupAufspaeter();
    }
    return leave;
  }

  void _prevPage() {
    if (_currentPage > 0) {
      _pageController.previousPage(
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeInOut,
      );
    }
  }
}
