import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:thestia/models/profile/habitude_level.dart';
import 'package:thestia/models/profile/user_profile.dart';
import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/services/storage/local_storage.dart';
import 'package:thestia/services/server/notification_service.dart';
import 'package:thestia/services/storage/secure_storage.dart';
import 'package:thestia/services/auth/supabase_service.dart';
import 'package:thestia/utils/common/constants.dart';
import 'package:thestia/utils/common/app_log.dart';

/// Verwaltet das eigene Nutzerprofil und persistiert es lokal.
///
/// Sicherheit: Das Profil enthält PII (Geburtsdatum, GPS-Koordinaten,
/// Bio, Persönlichkeitsergebnis) und wird ausschließlich im
/// verschlüsselten Keystore/Keychain ([SecureProfileStore]) abgelegt.
/// Der frühere Klartext-Eintrag in SharedPreferences wird einmalig
/// migriert und gelöscht.
class ProfileNotifier extends StateNotifier<UserProfile> {
  ProfileNotifier(this._storage, this._secure)
    : super(
        UserProfile(
          id: AppConstants.currentUserId,
          name: '',
          birthDate: null,
          bio: '',
        ),
      ) {
    ladeFertig = _load();
  }

  final LocalStorage _storage;
  final SecureProfileStore _secure;

  /// Der Abschluss des Ladens aus dem Speicher.
  ///
  /// NUTZERBEFUND (18.12.2026): "die Vervollständigung des Profils ist
  /// beim App-Start ganz kurz zu sehen" - die Fortschritts-Karte
  /// rechnete im ERSTEN Frame mit dem leeren Platzhalter-Profil. Dieser
  /// Wert sagt, wann das Laden fertig ist (siehe
  /// [profileGeladenProvider]).
  late final Future<void> ladeFertig;

  Future<void> _load() async {
    var raw = await _secure.read();

    // Migration: Alten Klartext-Eintrag aus SharedPreferences übernehmen
    // und entfernen (einmalig nach dem Update).
    if (raw == null) {
      final legacy = await _storage.getString(AppConstants.prefsProfileKey);
      if (legacy != null) {
        await _secure.write(legacy);
        await _storage.remove(AppConstants.prefsProfileKey);
        raw = legacy;
      }
    }

    if (raw != null) {
      try {
        final loaded = UserProfile.fromJson(
          jsonDecode(raw) as Map<String, dynamic>,
        );
        // birthdayToday hängt vom Tagesdatum ab - gespeicherter Wert
        // (ggf. von gestern) wird beim Laden neu berechnet.
        state = loaded.copyWith(
          birthdayToday: UserProfile.isBirthdayToday(loaded.birthDate),
        );
      } catch (e) {
        appLog('[ProfileNotifier] Korrupte Profil-Daten erkannt: $e');
        // Korrupte Daten verwerfen – Nutzer muss Profil neu einrichten.
        await _secure.delete();
        await _storage.remove(AppConstants.prefsProfileKey);
        state = UserProfile(id: AppConstants.currentUserId, name: '', bio: '');
      }
    }

    // DER LADE-ABSCHLUSS wird NICHT über einen neuen Profil-Zustand
    // gemeldet (NUTZERBEFUND 18.12.2026): ein zweiter Zustand würde
    // alle Provider wieder aufbauen, die am Profil hängen - live
    // gesehen wurde der Kategorie-Browser von Find your Spark mitten
    // im Laden neu erzeugt und verlor seine Daten. Der Lade-Zustand
    // hat deshalb seinen eigenen Wert ([profileGeladenProvider], siehe
    // die Provider unten).

    // Serververwaltete Felder nachziehen.
    //
    // BUG (Nutzerbefund): Nach der Admin-Freigabe blieb das eigene
    // Profil auf "nicht verifiziert". Ursache: Das Profil kommt
    // ausschließlich aus dem LOKALEN Secure-Store. `is_verified` wird
    // aber serverseitig gesetzt (Admin-Freigabe), und nichts holte
    // diesen Wert nach. Die lokale Kopie blieb für immer auf false.
    //
    // Betroffen ist nicht nur das Badge: auch die Modus-Sperren und
    // die Anzeige "wird überprüft" lesen dieses Feld.
    unawaited(_refreshServerManagedFields());
  }

  /// Meldet die Freigabe der Verifizierung lokal.
  ///
  /// Bewusst als lokale Meldung und nicht als Push: die Freigabe
  /// entsteht, wenn der Admin sie im Backend setzt, und der Nutzer
  /// bekommt den Wechsel beim nächsten Abgleich mit. Eine
  /// Push-Benachrichtigung würde einen Server-Push-Kanal voraussetzen,
  /// den es hier nicht gibt.
  Future<void> _notifyVerified() async {
    try {
      await NotificationService.instance.showSystemNotice(
        // Feste ID: Es gibt nur eine Verifizierungs-Meldung, und eine
        // zweite würde die erste ersetzen statt daneben zu stehen.
        id: 90001,
        title: L10n.tWithoutContext('verify.autoTitle'),
        body: L10n.tWithoutContext('verify.autoBody'),
      );
    } catch (e) {
      appLog(
        '[ProfileNotifier] Verifizierungs-Meldung fehlgeschlagen: '
        '$e',
      );
    }
  }

  /// Holt die Felder, die der Server verwaltet, und schreibt sie in den
  /// lokalen Stand.
  ///
  /// Abgefragt werden `is_verified` und `verification_status`.
  ///
  /// BUG (Security-Audit 22.10.2026): es wurde nur `is_verified`
  /// gelesen. Der Dreifachzustand (unverified / under_review / verified)
  /// blieb dadurch lokal stehen - wer eine Einreichung gemacht hatte,
  /// sah weiterhin "nicht verifiziert" und die Modus-Sperren blieben
  /// ohne erkennbaren Grund bestehen.
  ///
  /// Der Rest des Profils ist nutzereigen und kommt aus dem Secure-Store;
  /// der Server ist für ihn nicht die Quelle.
  ///
  /// Fehler werden verschluckt: ohne Server bleibt der lokale Stand
  /// stehen, und die App ist offline benutzbar.
  /// Meldet die Zeitzone des Geräts dem Server.
  ///
  /// WARUM (Befund 07.11.2026, Betreiber: "Geburtstagsvorschau"): Der
  /// Server rechnet den Geburtstag in der Zeitzone des BETRACHTENDEN
  /// (Migration 195). Zwischen 22:00 UTC und Mitternacht sah der
  /// Nutzer seinen eigenen Geburtstag, die andere Person aber nicht -
  /// der Server rechnete noch den Vortag.
  ///
  /// Das Setzen der Zone ist harmlos: der Server prüft sie selbst
  /// (pg_timezone_names) und verwirft einen unbekannten Namen
  /// stillschweigend. Schlägt der Aufruf fehl, rechnet der Server in
  /// UTC - das ist der bisherige Zustand, kein Fehler.
  Future<void> _meldeZeitzone() async {
    try {
      final tz = await FlutterTimezone.getLocalTimezone();
      final name = tz.identifier;
      if (name.isEmpty) return;
      await SupabaseService.client
          .rpc('report_my_timezone', params: {'p_timezone': name})
          .timeout(const Duration(seconds: 5));
    } catch (e) {
      if (kDebugMode) {
        appLog('[Profile] Zeitzone nicht meldbar: $e');
      }
    }
  }

  Future<void> _refreshServerManagedFields() async {
    try {
      if (!SupabaseService.isInitialized) return;
      final userId = SupabaseService.currentUser?.id;
      if (userId == null || userId.isEmpty) return;

      // BEFUND (07.11.2026, Betreiber): "Geburtstagsvorschau."
      //
      // Der Server rechnet den Geburtstag in der Zeitzone des
      // BETRACHTENDEN (Migration 195). Damit das stimmt, muss die App
      // ihre Zeitzone kennen - bisher meldete sie nur der
      // Elternbereich seine.
      //
      // Deshalb wird sie bei jedem Start gemeldet: sie ändert sich,
      // wenn jemand reist.
      unawaited(_meldeZeitzone());

      final res = await SupabaseService.client
          .from('profiles')
          .select(
            'is_verified, verification_status, intro_text, intro_audio_path, '
            'favorite_song, favorite_band, birthday_style, mood',
          )
          .eq('user_id', userId)
          .maybeSingle();
      if (res == null) return;

      final serverVerified = res['is_verified'] as bool? ?? false;
      final serverStatus = res['verification_status'] as String?;
      final serverState = VerificationState.fromServerStatus(
        serverStatus,
        isVerified: serverVerified,
      );

      // BEFUND (07.11.2026, Betreiber): "Meine Vorstellung stimmt auch
      // nicht, da beide Nutzer eine Vorstellung gemacht haben aber hier
      // steht, dass keine hinterlegt wurde (also bei Profil und dann
      // meine Vorstellung)."
      //
      // DER GRUND: Das eigene Profil kam ausschließlich aus dem
      // Secure-Store. Vom Server holte die App nur den
      // Verifikationsstatus. Die Vorstellung wurde also nur angezeigt,
      // wenn sie IM CACHE stand - auf dem zweiten Gerät war sie weg,
      // und nach einem Neustart war sie es auch (siehe
      // user_profile.dart: der Cache-Parser las eine andere
      // Schreibweise).
      //
      // Jetzt kommt die Vorstellung (und der Lieblingssong, das
      // Lieblingsband, der Geburtstagsstil, die Stimmung) vom Server.
      // Das ist genau das, was ANDERE sehen - damit stimmt die
      // Profilvorschau.
      //
      // Wichtig: Ein leerer Serverwert ÜBERSCHREIBT den lokalen Wert
      // nicht. Sonst würde ein fehlgeschlagener Server-Schreibvorgang
      // (z. B. kein Netz beim Speichern) die Vorstellung löschen, die
      // lokal noch da ist. Der Server darf nur vorhandene Werte
      // liefern.
      final serverIntroText = (res['intro_text'] as String?)?.trim();
      final serverIntroAudio = (res['intro_audio_path'] as String?)?.trim();
      final serverSong = (res['favorite_song'] as String?)?.trim();
      final serverBand = (res['favorite_band'] as String?)?.trim();
      final serverGeburtstag = (res['birthday_style'] as String?)?.trim();
      final serverMood = (res['mood'] as String?)?.trim();

      final hatNeueVorstellung =
          (serverIntroText != null && serverIntroText.isNotEmpty) ||
          (serverIntroAudio != null && serverIntroAudio.isNotEmpty);
      final aenderung = state.copyWith(
        isVerified: serverVerified,
        verificationState: serverState,
        introText: (serverIntroText != null && serverIntroText.isNotEmpty)
            ? serverIntroText
            : null,
        introAudioPath:
            (serverIntroAudio != null && serverIntroAudio.isNotEmpty)
            ? serverIntroAudio
            : null,
        favoriteSong: (serverSong != null && serverSong.isNotEmpty)
            ? serverSong
            : null,
        favoriteBand: (serverBand != null && serverBand.isNotEmpty)
            ? serverBand
            : null,
        birthdayStyle: (serverGeburtstag != null && serverGeburtstag.isNotEmpty)
            ? serverGeburtstag
            : null,
        mood: (serverMood != null && serverMood.isNotEmpty) ? serverMood : null,
      );

      if (serverVerified == state.isVerified &&
          serverState == state.verificationState &&
          aenderung.introText == state.introText &&
          aenderung.introAudioPath == state.introAudioPath &&
          aenderung.favoriteSong == state.favoriteSong &&
          aenderung.favoriteBand == state.favoriteBand &&
          aenderung.birthdayStyle == state.birthdayStyle &&
          aenderung.mood == state.mood) {
        return;
      }

      appLog(
        '[ProfileNotifier] Verifikation vom Server: '
        'is_verified ${state.isVerified} -> $serverVerified, '
        'status ${state.verificationState.name} -> ${serverState.name}',
      );
      if (hatNeueVorstellung) {
        appLog(
          '[ProfileNotifier] Vorstellung vom Server uebernommen '
          '(Text: ${serverIntroText?.isNotEmpty == true}, '
          'Audio: ${serverIntroAudio?.isNotEmpty == true}).',
        );
      }
      final warVerifiziert = state.isVerified;
      state = aenderung;
      await _persist();

      // Benachrichtigung über die Freigabe (v0.10.0).
      //
      // Die Freigabe passiert serverseitig durch einen Admin. Der
      // Nutzer sitzt derweil in der App und bekommt sonst nichts mit -
      // das Profil bleibt lokal auf "nicht verifiziert", bis die App
      // neu startet. Der Übergang unverändert -> verifiziert ist
      // deshalb das Signal für eine Meldung.
      if (!warVerifiziert && serverVerified) {
        unawaited(_notifyVerified());
      }
    } catch (e) {
      appLog('[ProfileNotifier] Serverstatus nicht abrufbar: $e');
    }
  }

  Future<void> _persist() async {
    await _secure.write(jsonEncode(state.toJson()));
  }

  /// überschreibt das Profil (z. B. nach Registrierung).
  Future<void> setProfile(UserProfile profile) async {
    state = profile;
    await _persist();
  }

  /// Aktualisiert einzelne Felder.
  Future<void> update({
    String? name,
    DateTime? birthDate,
    String? bio,
    List<String>? interests,
    List<String>? photos,
    String? stateStr,
    String? country,
    String? gender,
    String? personalityResult,
    String? personalityType,
    double? locationLat,
    double? locationLng,
    String? introText,
    String? introAudioPath,
    HabitudeLevel? smoking,
    HabitudeLevel? alcohol,
    HabitudeLevel? drugs,
    List<String>? musicLiked,
    List<String>? musicDisliked,
    String? favoriteSong,
    String? favoriteBand,
    String? birthdayStyle,
    bool clearIntroAudio = false,
  }) async {
    state = state.copyWith(
      name: name,
      birthDate: birthDate,
      bio: bio,
      interests: interests,
      photos: photos,
      state: stateStr,
      country: country,
      gender: gender,
      personalityResult: personalityResult,
      personalityType: personalityType,
      locationLat: locationLat,
      locationLng: locationLng,
      introText: introText,
      introAudioPath: introAudioPath,
      smoking: smoking,
      alcohol: alcohol,
      drugs: drugs,
      musicLiked: musicLiked,
      musicDisliked: musicDisliked,
      favoriteSong: favoriteSong,
      favoriteBand: favoriteBand,
      birthdayStyle: birthdayStyle,
      // birthdayToday für das eigene Profil immer lokal neu berechnen
      // (Stichtag hängt vom Tagesdatum ab, nicht vom State).
      birthdayToday: UserProfile.isBirthdayToday(birthDate ?? state.birthDate),
      clearIntroAudio: clearIntroAudio,
    );
    await _persist();
  }

  /// Fügt ein Interesse hinzu/entfernt es (Toggle).
  Future<void> toggleInterest(String interest) async {
    final set = {...state.interests};
    if (set.contains(interest)) {
      set.remove(interest);
    } else {
      set.add(interest);
    }
    state = state.copyWith(interests: set.toList());
    await _persist();
  }

  /// Fügt ein Foto (Pfad/URL) hinzu.
  Future<void> addPhoto(String path) async {
    state = state.copyWith(photos: [...state.photos, path]);
    await _persist();
  }

  /// Entfernt ein Foto an Index.
  Future<void> removePhotoAt(int index) async {
    final list = [...state.photos]..removeAt(index);
    state = state.copyWith(photos: list);
    await _persist();
  }

  /// Setzt das Profil auf einen leeren Zustand zurück
  /// (z. B. nach Account-Löschung – keine Alt-Daten im neuen Account).
  Future<void> resetToDefaults() async {
    state = UserProfile(id: AppConstants.currentUserId, name: '', bio: '');
    await _secure.delete();
    // Legacy-Aufräumen (ältere App-Versionen).
    await _storage.remove(AppConstants.prefsProfileKey);
  }
}

/// Provider für das eigene Profil.
/// Wurde das Profil schon aus dem Speicher geladen?
///
/// NUTZERBEFUND (18.12.2026): "die Vervollständigung des Profils ist
/// beim App-Start ganz kurz zu sehen" - die Fortschritts-Karte
/// (ProfilFortschrittKarte) rechnete im ERSTEN Frame mit dem leeren
/// Platzhalter-Profil (alles fehlt, 0 %) und blitzte auf. Bis dieser
/// Wert gesetzt ist, zeigt sie einen Lade-Zustand.
///
/// WARUM EIN EIGENER WERT: der Lade-Abschluss darf KEIN neuer
/// Profil-Zustand sein - ein zweiter Zustand baut alle Provider neu
/// auf, die am Profil hängen (live gesehen: der Kategorie-Browser von
/// Find your Spark wurde mitten im Laden neu erzeugt und verlor seine
/// Daten).
final profileGeladenProvider = StateProvider<bool>((ref) => false);

final profileProvider = StateNotifierProvider<ProfileNotifier, UserProfile>((
  ref,
) {
  final storage = ref.watch(localStorageProvider);
  final secure = ref.watch(secureProfileStoreProvider);
  final notifier = ProfileNotifier(storage, secure);
  // DER LADE-ABSCHLUSS (NUTZERBEFUND 18.12.2026) geht in den eigenen
  // Lade-Wert - nicht in einen neuen Profil-Zustand (siehe
  // [profileGeladenProvider]).
  unawaited(
    notifier.ladeFertig.then((_) {
      try {
        ref.read(profileGeladenProvider.notifier).state = true;
      } catch (e) {
        // Der Container kann schon weg sein (App-Ende) - dann braucht
        // niemand mehr den Lade-Hinweis.
        appLog('[ProfileNotifier] Lade-Abschluss nicht gemeldet: $e');
      }
    }),
  );
  return notifier;
});
