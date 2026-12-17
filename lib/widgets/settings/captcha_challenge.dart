import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/utils/chat/captcha_token.dart';
import 'package:thestia/utils/common/constants.dart';
import 'package:thestia/utils/common/web_adressen.dart';

/// CAPTCHA-Challenge für Registrierung & Login (Bot-Schutz).
///
/// Lädt die statische Turnstile-Seite `index.html` (gehostet auf
/// `https://auth.thestia.de/`, Ordner `passkey-assets/`) in einem WebView
/// und liefert das Token an die aufrufende Stelle. Das Token wird an
/// `supabase.auth.signUp(...)` bzw. `signInWithPassword(...)` als
/// `captchaToken` übergeben; Supabase validiert es serverseitig gegen das
/// im Dashboard konfigurierte Secret.
///
/// Konfiguration (Operator):
///   1. `passkey-assets/index.html` deployen; dort den Platzhalter
///      `<TURNSTILE_SITE_KEY>` durch den öffentlichen Sitekey ersetzen.
///   2. Cloudflare-Dashboard: Widget-Hostname `auth.thestia.de`
///      registrieren – die Seite wird exakt unter
///      `https://auth.thestia.de/` ausgeliefert (das Webhost liefert
///      `index.html` automatisch als Startseite aus).
///   3. Supabase Dashboard → Authentication → CAPTCHA: Turnstile aktivieren
///      + Secret eintragen (Secret liegt NUR dort, nie im Client).
///   4. Beim App-Build:
///      --dart-define=CAPTCHA_PROVIDER=turnstile
///      --dart-define=CAPTCHA_SITEKEY=<öffentlicher Sitekey>
///
/// Ohne beide dart-defines ist das CAPTCHA im Client deaktiviert
/// (AppConstants.captchaEnabled = false) und die Flows laufen wie bisher
/// ohne Token (der Server akzeptiert das nur, solange die Dashboard-Option
/// ebenfalls aus ist).
///
/// Hinweis Web: WebView-basiertes CAPTCHA ist nur für Mobile geeignet;
/// für eine Web-Version müsste später eine HtmlElementView-Anbindung
/// ergänzt werden.
Future<String?> showCaptchaChallenge(BuildContext context) async {
  if (!AppConstants.captchaEnabled) return null;

  if (kIsWeb) {
    if (kDebugMode) {
      debugPrint(
        '[CAPTCHA] Web-Build: WebView-CAPTCHA nicht unterstützt, '
        'Flows laufen ohne Token. Für Web später HtmlElementView nutzen.',
      );
    }
    return null;
  }

  return showDialog<String>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => _CaptchaChallengeDialog(
      // Die Sprache der App entscheidet über die Fassung der Seite
      // (Nutzerwunsch 12.12.2026): englische App -> /en/.
      sprachcode: L10n.localeOf(ctx).languageCode,
    ),
  );
}

class _CaptchaChallengeDialog extends StatefulWidget {
  const _CaptchaChallengeDialog({required this.sprachcode});

  /// Der Sprachcode der App ("de", "en") - wählt die Seitenfassung.
  final String sprachcode;

  @override
  State<_CaptchaChallengeDialog> createState() =>
      _CaptchaChallengeDialogState();
}

class _CaptchaChallengeDialogState extends State<_CaptchaChallengeDialog> {
  late final WebViewController _controller;

  /// Lädt die statische Turnstile-Seite von der RP-Domain.
  ///
  /// Wichtig: Turnstile validiert den Hostnamen der aufrufenden Seite gegen
  /// die Widget-Konfiguration. `loadHtmlString` hätte die Origin
  /// `about:blank` und würde abgelehnt – deshalb wird die Seite exakt unter
  /// `https://auth.thestia.de/` ausgeliefert (Webhost, Ordner
  /// `passkey-assets/`, `index.html` als Startseite). Im Cloudflare-
  /// Dashboard muss der Hostname `auth.thestia.de` registriert sein.
  /// Die Seite passend zur App-Sprache (Nutzerwunsch 12.12.2026):
  /// englische App -> `https://auth.thestia.de/en/`. Der Host bleibt
  /// derselbe - Turnstile validiert ihn gegen die Widget-Konfiguration.
  String get _captchaPageUrl =>
      'https://auth.thestia.de${thestiaSeite('/', widget.sprachcode)}';

  /// Fehlerursache: Der Nutzer hat abgebrochen.
  String? _error;

  void _handleMessage(String message) {
    if (!mounted) return;
    final text = message.trim();
    if (text.isEmpty) return;
    if (text.startsWith('ERROR:')) {
      // Fehler von onError/onExpired/fehlendem Script: Dialog offen lassen,
      // Nutzer kann erneut versuchen oder abbrechen.
      //
      // Der Text enthält jetzt den Turnstile-Code (24.10.2026), z. B.
      // "CAPTCHA_ERROR:invalid-domain" oder "CAPTCHA_ERROR:network-error".
      // Ohne diesen Code lässt sich der Fehler in der WebView nicht
      // zuordnen - der Browser zeigt nur ein leeres Feld.
      debugPrint('[CAPTCHA] Fehler aus der WebView: $text');
      setState(() => _error = text.substring('ERROR:'.length));
      return;
    }
    // Turnstile-Token - Challenge erfolgreich.
    //
    // SICHERHEIT (03.11.2026): Der Bridge-Aufruf kommt aus JEDER im
    // WebView geladenen Seite - auch aus einem Iframe. Ohne
    // Formatprüfung kännte eine manipulierte Seite einen beliebigen
    // String als "Token" einspielen. Der Server würde ihn ablehnen,
    // aber die App meldete dennoch "Sicherheitscheck bestanden".
    //
    // Die Formatprüfung steht in lib/utils/chat/captcha_token.dart, damit
    // sie testbar ist - sie hat hier als private Methode gestanden und
    // ist deshalb 04.11.2026 zu streng geworden: sie verlangte das
    // Präfix "0.", Cloudflare liefert inzwischen "1." (live gemessen).
    if (!isTurnstileToken(text)) {
      debugPrint('[CAPTCHA] Unplausibles Token-Format - verworfen.');
      setState(() => _error = 'CAPTCHA_ERROR:invalid-token');
      return;
    }
    Navigator.of(context).pop(text);
  }

  void _retry() {
    setState(() => _error = null);
    _controller.reload();
  }

  @override
  void initState() {
    super.initState();
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..addJavaScriptChannel(
        'Captcha',
        onMessageReceived: (message) => _handleMessage(message.message),
      )
      ..setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: (request) {
            // Nur CAPTCHA-/Anbieter-bezogene Navigation erlauben
            // (Startseite, Turnstile-Assets). Host-exakter Vergleich statt
            // startsWith - sonst matchen auch Suffix-Domains wie
            // auth.thestia.de.evil.com.
            final host = Uri.tryParse(request.url)?.host.toLowerCase();
            if (host == 'auth.thestia.de' ||
                host == 'challenges.cloudflare.com' ||
                (host?.endsWith('.challenges.cloudflare.com') ?? false)) {
              return NavigationDecision.navigate;
            }
            return NavigationDecision.prevent;
          },
        ),
      )
      ..loadRequest(Uri.parse(_captchaPageUrl));
  }

  /// Übersetzt den Turnstile-Fehlercode in eine verständliche Meldung.
  ///
  /// Die Codes stammen aus Cloudflare (dokumentiert unter
  /// "Client-side errors"): die ersten drei Ziffern nennen die Familie
  /// (100 = Start, 110 = Konfiguration, 200 = Netz/Cache, 300/600 =
  /// Challenge abgewiesen).
  ///
  /// BEISPIEL (28.10.2026, live gemessen): 110200 = "Domain not
  /// authorized" - der Turnstile-Sitekey kennt nur auth.thestia.de.
  /// Auf der Wurzel-Domain thestia.de kam genau dieser Code. Deshalb
  /// bekommt die Wurzel-Domain jetzt eine eigene Seite und der
  /// Sicherheitscheck läuft nur noch unter auth.thestia.de.
  String _errorText(BuildContext context) {
    final roh = _error ?? '';
    final code = roh.contains(':') ? roh.split(':').last.trim() : '';

    String? hinweis;
    if (code == '110200') {
      hinweis = L10n.t(context, 'captcha.err.domainNotAuthorized');
    } else if (code == '110100' || code == '110110' || code == '400020') {
      hinweis = L10n.t(context, 'captcha.err.badSitekey');
    } else if (code == '200500') {
      hinweis = L10n.t(context, 'captcha.err.blocked');
    } else if (code.startsWith('300') || code.startsWith('600')) {
      hinweis = L10n.t(context, 'captcha.err.botDetected');
    } else if (code == '200100') {
      hinweis = L10n.t(context, 'captcha.err.clock');
    } else if (code.startsWith('1106')) {
      hinweis = L10n.t(context, 'captcha.err.timeout');
    }

    // Der Code bleibt IMMER sichtbar - nur mit Erklärung, nicht
    // versteckt. Ohne ihn lässt sich der Fehler nicht zuordnen.
    if (hinweis == null) return roh;
    return '$roh\n\n$hinweis';
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      child: AlertDialog(
        title: Text(L10n.t(context, 'auth.captcha')),
        content: SizedBox(
          // NUTZERWUNSCH (17.12.2026): "das Fenster ist nicht auf die
          // Seite angepasst" - die festen 300x200 waren für die
          // interaktive Turnstile-Challenge zu klein (sie wurde
          // abgeschnitten) und auf breiten Geräten unnötig gedrängt.
          // Jetzt fensterfüllend mit Höhe nach Bildschirm, gedeckelt
          // auf brauchbare Grenzen.
          width: double.maxFinite,
          height: (MediaQuery.sizeOf(context).height * 0.55).clamp(
            260.0,
            420.0,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_error != null) ...[
                // DER FEHLERTEXT (Befund 23.11.2026, gefunden von einem
                // Test): Das Fenster hat eine feste Höhe (200 Pixel).
                // Bei großer Systemschrift (die App erlaubt bis 3,2x)
                // passte der Fehlertext nicht hinein - er lief über und
                // der Dialog wurde unbrauchbar (der Nutzer konnte weder
                // die Meldung lesen noch auf "Erneut versuchen" tippen).
                //
                // Die Lösung: Der Text bekommt seinen eigenen Bereich
                // mit einer Obergrenze und wird darin scrollbar. So
                // bleibt der Dialog benutzbar, und die Meldung ist
                // vollständig lesbar (nur bei Bedarf gescrollt).
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 96),
                  child: SingleChildScrollView(
                    child: Text(
                      _errorText(context),
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                TextButton.icon(
                  onPressed: _retry,
                  icon: const Icon(Icons.refresh),
                  label: Text(L10n.t(context, 'captcha.retry')),
                ),
                const SizedBox(height: 8),
              ],
              Expanded(child: WebViewWidget(controller: _controller)),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(null),
            child: Text(L10n.t(context, 'common.cancel')),
          ),
        ],
      ),
    );
  }
}
