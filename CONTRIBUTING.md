# Beitragen zu Thestia

Danke für dein Interesse! Thestia ist Open Source (AGPLv3) und lebt von
Beiträgen – Code, Design, Übersetzungen, Dokumentation und Bug-Reports.

> **Du möchtest Thestia unterstützen?**
> Du kannst unter folgendem Link spenden: <https://liberapay.com/Thestia/>
> Die App bleibt kostenlos – für immer, ohne Abos, ohne Premium und ohne
> Werbung. Eine Spende deckt Server, Backups und die Domain ab.
> **Spenden sind freiwillig und geben keine Gegenleistung**: keine
> Belohnungen, keine Zusatzfunktionen, keine Vorteile für Geberinnen und
> Geber – der Quellcode bleibt AGPLv3 und offen. Beiträge, Übersetzungen
> und Bug-Reports sind genauso willkommen – und genauso viel wert.

## Setup

```bash
git clone <repo-url>
cd blind_date_app
cp .env.example .env        # Werte vom Projektbetreuer erfragen
flutter pub get
flutter run                  # oder: flutter build apk --debug
```

- **Supabase-Zugang**: Für eigene Tests reicht ein kostenloses Supabase-Projekt;
  die Migrationen liegen unter `supabase/migrations/` und werden mit
  `supabase db push` eingespielt.
- **Code-Generierung** ist nur nach Änderungen an Hive-Modellen nötig:
  `dart run build_runner build --delete-conflicting-outputs`

## Qualität vor dem Pushen

Bitte stelle sicher:

1. `flutter analyze` läuft **fehlerfrei**
2. `flutter test` ist **grün**
3. Neue Features haben sinnvolle Tests
4. Keine Secrets im Code (Tokens/Keys gehören in `.env`, Admin-Geheimnisse
   in `.env.secrets` - die liest nur Tests/Werkzeuge, nie die App; Edge
   Functions lesen ausschließlich `Deno.env.get(...)`)

Die CI (`.github/workflows/ci.yml`) prüft 1 + 2 automatisch bei jedem PR.

## Pull Requests

- Kleine, thematisch fokussierte PRs schlagen große Misch-PRs
- Beschreibe *Was* und *Warum*; Screenshots bei UI-Änderungen
- Rebase auf den aktuellen `main` statt Merge-Commits

## Sicherheitsprobleme

Bitte **nicht** als öffentliches Issue melden – siehe [SECURITY.md](SECURITY.md).

## Verhaltenskodex

Mitwirkende verpflichten sich zum [CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md).
