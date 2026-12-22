import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/utils/common/app_log.dart';
import 'package:thestia/utils/common/app_restart.dart';

/// Der generische Fehlerbildschirm für unerwartete Fehler.
///
/// WARUM ES DAS GIBT (Sicherheits-Check): Das rote Flutter-Fehlerbild
/// zeigt im Release technische Einzelheiten (Exception-Text, Stack) -
/// sichtbar für jeden, der das Gerät in die Hand bekommt. Dieser
/// Bildschirm ist bewusst generisch: freundliche Meldung, ein
/// Rückweg und ein Neu-Laden-Knopf. Die technischen Details bleiben
/// im internen Log und im Crash-Journal.
///
/// [zeigeDetails] ist nur für Tests und den Debug-Betrieb da: im
/// Debug-Build zeigt der Fehlerbildschirm die Details weiter (sonst
/// wäre die Fehlersuche unmöglich), im Release nie.
class AppFehlerWidget extends StatelessWidget {
  const AppFehlerWidget({
    super.key,
    this.details,
    this.onRetry,
    bool? zeigeDetails,
  }) : _zeigeDetails = zeigeDetails ?? kDebugMode;

  /// Technische Details (Exception/Stack) - nie im Release sichtbar.
  final String? details;

  /// Eigener Neu-Laden-Weg (Standard: App-Neustart).
  final VoidCallback? onRetry;

  /// Ob die Details angezeigt werden (Standard: nur im Debug-Betrieb).
  final bool _zeigeDetails;

  @override
  Widget build(BuildContext context) {
    return Material(
      child: Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.error_outline, size: 48, color: Colors.red),
                const SizedBox(height: 16),
                Text(
                  L10n.t(context, 'common.errorRetry'),
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 16,
                  ),
                ),
                if (_zeigeDetails && details != null) ...[
                  const SizedBox(height: 12),
                  // Nur im Debug-Betrieb: die technischen Einzelheiten.
                  Text(
                    details!,
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 11),
                  ),
                ],
                const SizedBox(height: 24),
                FilledButton.icon(
                  onPressed:
                      onRetry ?? () => unawaited(AppRestart.neuStarten()),
                  icon: const Icon(Icons.refresh),
                  label: Text(L10n.t(context, 'error.reload')),
                ),
                const SizedBox(height: 8),
                TextButton.icon(
                  onPressed: () {
                    final navigator = Navigator.maybeOf(
                      context,
                      rootNavigator: true,
                    );
                    navigator?.maybePop();
                  },
                  icon: const Icon(Icons.arrow_back),
                  label: Text(L10n.t(context, 'common.undo')),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Setzt [AppFehlerWidget] als globales Fehlerbild ein.
///
/// Die technischen Details gehen VORHER ins interne Log und ins
/// Crash-Journal - sie werden also nicht verschluckt, nur versteckt.
Widget baueFehlerWidget(FlutterErrorDetails details) {
  appLog('[ERROR_WIDGET] ${details.exception}\n${details.stack}');
  return AppFehlerWidget(details: details.exception.toString());
}
