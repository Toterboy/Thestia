import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
// v0.10.0: geocoding und geolocator sind hier nicht mehr nötig.
// Der Standort kommt aus locationVerificationService (Position) und
// describeStateFor (Bundesland) - beide ohne eigene Geokodierung im
// Screen. Vorher stand hier locationFromAddress() für die
// Ortseingabe per Freitext.
import 'package:go_router/go_router.dart';

import 'package:thestia/models/profile/gender.dart';
import 'package:thestia/providers/profile/profile_provider.dart';
import 'package:thestia/providers/settings/settings_provider.dart';
import 'package:thestia/providers/settings/user_preferences_provider.dart';
import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/routing/app_router.dart';
import 'package:thestia/services/profile/location_check_service.dart';
import 'package:thestia/services/profile/location_verification_service.dart';
import 'package:thestia/services/auth/mfa_service.dart';
import 'package:thestia/services/auth/passkey_auth.dart';
import 'package:thestia/services/server/supabase_database_service.dart';
import 'package:thestia/services/auth/supabase_service.dart';
import 'package:thestia/utils/location/age_safety_rules.dart';
import 'package:thestia/utils/common/constants.dart';
import 'package:thestia/utils/location/geo_names.dart';
import 'package:thestia/utils/location/location_privacy.dart';
import 'package:thestia/widgets/settings/age_range_sliders.dart';
import 'package:thestia/widgets/common/buttons.dart';
import 'package:thestia/widgets/settings/captcha_challenge.dart';
import 'package:thestia/widgets/settings/gender_preference_selector.dart';
import 'package:thestia/widgets/profile/interview_bubble.dart';
import 'package:thestia/widgets/settings/location_disclosure.dart';
import 'package:thestia/utils/common/best_effort.dart';
import 'package:thestia/utils/common/app_log.dart';

part 'parts/einrichtungabschluss.dart';

part 'parts/einrichtungspeichern.dart';

part 'parts/einrichtungnavigation.dart';

part 'parts/ruleitem.dart';
part 'parts/page.dart';
part 'parts/locationnotice.dart';
part 'parts/einrichtungsaufbau.dart';

/// Einmaliger Einstellungen- & Privatsphäre-Screen direkt nach der Anmeldung.
/// Danach sind diese Einstellungen jederzeit in den normalen Einstellungen änderbar.
class SettingsPrivacyOnceScreen extends ConsumerStatefulWidget {
  const SettingsPrivacyOnceScreen({super.key});

  @override
  ConsumerState<SettingsPrivacyOnceScreen> createState() =>
      _SettingsPrivacyOnceScreenState();
}

class _SettingsPrivacyOnceScreenState
    extends ConsumerState<SettingsPrivacyOnceScreen> {
  final _pageController = PageController();

  int _currentPage = 0;
  bool _isDetectingLocation = false;
  String? _locationError;

  // v0.10.0: Entfernt wurden der Orts-Textfeld-Controller (_locationCtrl),
  // der Bundesland-Freitext-Controller (_stateCtrl) und der ganze
  // Debounce-Pfad (_locationDebounce, _locationSeq, _locateTypedPlace,
  // _locationValidationError).
  //
  // Der Debounce existierte nur, weil der Nutzer einen Ort FREI tippen
  // konnte und der Plattform-Geocoder bei jedem Tastenanschlag lief.
  // Ohne Eingabefeld gibt es nichts zu entprellen: die Standortangabe
  // kommt jetzt aus der GPS-Position und liefert nur das Bundesland.
  //
  // Der Freitext für den Bundesland-Filter ist einem Dropdown gewichen
  // - damit kann kein Tippfehler mehr die Filterung stillschweigend
  // aufheben ("bayrn" traf nie auf "Bayern").

  // KURZ-SETUP (11.12.2026): drei Seiten statt zehn. Seite 1 filtert
  // das Matching ("nach dem, was man selbst eingestellt hat"), Seite 2
  // ist die Sicherheit (Passkey + Zwei-Faktor), Seite 3 die
  // Community-Richtlinien. Alles Profilhafte (Bio, Interessen,
  // Vorstellung, Geburtstags-Stil, Musik, Gewohnheiten) wird im
  // Profil-Edit gepflegt und kontextbezogen nachgezogen - es blockiert
  // hier nichts mehr.
  static const int _pageCount = 3;

  /// Das Bundesland aus der GPS-Erkennung (Filter auf Seite 1).
  String? _selectedState;

  // Seite "Sicherheit" (Passkey, überspringbar).
  bool _passkeyBusy = false;
  bool _passkeyCreated = false;

  @override
  void initState() {
    super.initState();
    // KURZ-SETUP (11.12.2026): Das Bundesland (GPS-Filter auf
    // Seite 1) wird vorbelegt - alles Profilhafte lebt im
    // Profil-Edit und wird hier nicht mehr abgefragt.
    _selectedState = ref.read(profileProvider).state;
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _baueEinrichtung(context);

  /// Setzt den Zustand - aufrufbar auch aus den Erweiterungen.
  ///
  /// DER GRUND: In einer Erweiterung darf `setState` nicht aufgerufen
  /// werden (der Analyser erlaubt es nur in Instanzmitgliedern einer
  /// State-Klasse). Diese Methode gehört zur Klasse - die Erweiterung
  /// ruft sie auf.
  void _setzeState(VoidCallback fn) => setState(fn);
}
