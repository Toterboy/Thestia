// Die Methoden '_EinrichtungSpeichern'.
//
// DER WEG: Die Klasse war zu lang (> 1000 Zeilen). Die Methoden
// liegen in einer EXTENSION auf dieselbe Klasse - so haben sie
// weiterhin Zugriff auf die privaten Felder, und der Aufrufer
// bleibt unverändert (`_methode(...)` ist derselbe Name).
//
// Der Test `code_datei_groessen_test` verhindert, dass die
// Hauptdatei wieder zu lang wird.

part of '../settings_privacy_once_screen.dart';

extension _EinrichtungSpeichern on _SettingsPrivacyOnceScreenState {
  /// Richtet einen Passkey ein (Seite "Sicherheit").
  ///
  /// KURZ-SETUP (11.12.2026): Die Profil-Seiten der Einrichtung sind
  /// entfallen - Bio, Interessen, Vorstellung, Musik, Gewohnheiten und
  /// Geburtstags-Stil werden im Profil-Edit gepflegt. Hier bleibt nur
  /// der Sicherheitsteil, der direkt am Abschluss steht.
  /// Richtet einen Passkey ein (überspringbarer Schritt). Fehler werden
  /// angezeigt, blockieren aber nicht – "Weiter" geht immer.
  Future<void> _setupPasskey() async {
    if (_passkeyBusy || _passkeyCreated) return;
    _setzeState(() => _passkeyBusy = true);
    try {
      // v0.10.0: Vorher ungeprüft registrieren. Bei einem Gerätewechsel
      // oder einem zweiten Durchlauf der Einrichtung lag schon ein
      // Passkey auf dem Konto - der native Dialog kam dann ein zweites
      // Mal und endete in einer Fehlermeldung, die nichts kaputtgemacht
      // hat. Der Schritt ist damit abgeschlossen, nicht gescheitert.
      if (await PasskeyAuth.hasRegisteredPasskey()) {
        if (!mounted) return;
        _setzeState(() => _passkeyCreated = true);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(L10n.t(context, 'setup.passkeyAlreadyThere')),
            behavior: SnackBarBehavior.floating,
          ),
        );
        return;
      }

      // ERST OHNE Captcha-Token versuchen (NUTZERWUNSCH 31.10.2026:
      // "hat jetzt aber eine extra Captcha Abfrage"). GoTrue verlangt das
      // Token nur, wenn der Bot-Schutz wirklich greift.
      //
      // Lehnt der Server ohne Token ab (die Challenge-Antwort kommt, BEVOR
      // der native Dialog erscheint), wird der Sicherheitscheck gezeigt
      // und der Versuch mit Token wiederholt.
      if (!mounted) return;
      try {
        await PasskeyAuth.register();
      } catch (e) {
        if (!PasskeyAuth.requiresCaptcha(e)) rethrow;
        if (!mounted) return;
        final captchaToken = await showCaptchaChallenge(context);
        if (captchaToken == null) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(L10n.t(context, 'auth.captchaRegister')),
                behavior: SnackBarBehavior.floating,
              ),
            );
          }
          return;
        }
        await PasskeyAuth.register(captchaToken: captchaToken);
      }
      if (!mounted) return;
      _setzeState(() => _passkeyCreated = true);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(L10n.t(context, 'setup.passkeyDone')),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } catch (e) {
      debugPrint('[SettingsPrivacyOnce] Passkey-Setup fehlgeschlagen: $e');
      // Konkrete Meldung statt der generischen - auch bei unerwarteten
      // Fehlern (NUTZERWUNSCH 31.10.2026).
      final msg = L10n.exc(context, PasskeyAuth.explainForUi(e, login: false));
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(msg), behavior: SnackBarBehavior.floating),
        );
      }
    } finally {
      if (mounted) _setzeState(() => _passkeyBusy = false);
    }
  }
}
