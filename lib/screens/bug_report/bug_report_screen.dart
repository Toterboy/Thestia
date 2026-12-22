import 'dart:io';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:image/image.dart' as img;
import 'package:url_launcher/url_launcher.dart';

import 'package:thestia/services/profile/brevo_bug_report_service.dart';
import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/utils/common/app_log.dart';

/// Grenzen eines Bugreports (auch serverseitig in der Edge Function
/// `send-bug-report` erzwungen).
class BugReportLimits {
  BugReportLimits._();

  static const int maxDescriptionLength = 5000;
  static const int maxImages = 5;
}

class BugReportScreen extends ConsumerStatefulWidget {
  const BugReportScreen({super.key});

  @override
  ConsumerState<BugReportScreen> createState() => _BugReportScreenState();
}

class _BugReportScreenState extends ConsumerState<BugReportScreen> {
  final _formKey = GlobalKey<FormState>();
  final _descriptionCtrl = TextEditingController();
  final ImagePicker _picker = ImagePicker();
  final List<Uint8List> _images = [];
  bool _isSubmitting = false;

  /// EINVERSTÄHNIS für den Protokoll-Ausschnitt (22.12.2026,
  /// Sparsamkeits-Prüfung Punkt A4).
  ///
  /// DATENSCHUTZ-REGEL DES PROJEKTS: Der Nutzer muss wissen, was geht.
  /// Deshalb ist das eine bewusste Abfrage BEIM SENDEN, und sie ist
  /// STANDARDMÄSSIG AUS - ohne den Haken verlässt kein Ausschnitt des
  /// internen Protokolls das Gerät.
  bool _diagnoseErlaubt = false;

  @override
  void initState() {
    super.initState();
    // Reaktives Dirty (Punkt 10): jede Eingabe löst einen Rebuild aus,
    // damit der PopScope beim Zurücktippen den echten Stand kennt.
    _descriptionCtrl.addListener(_meldeEingabe);
  }

  @override
  void dispose() {
    _descriptionCtrl.dispose();
    super.dispose();
  }

  /// PUNKT 10 der Betreiber-Liste (03.12.2026): "Generell"-Popup wie
  /// im Profil-Editor - auch für den Bug-Report. Eingetippter Text und
  /// angehängte Bilder sind Arbeit, die sonst still verloren geht.
  ///
  /// Der Listener meldet jede Eingabe an den State: [PopScope.canPop]
  /// wird beim Bauen gelesen, ohne Rebuild wäre der Zurück-Pfeil beim
  /// Tippen veraltet (dasselbe Problem wie in "Mit anderen verbinden").
  void _meldeEingabe() {
    if (mounted) setState(() {});
  }

  bool _istDreckig() =>
      _descriptionCtrl.text.trim().isNotEmpty || _images.isNotEmpty;

  /// Fragt, was mit dem ungesendeten Report passieren soll - dieselben
  /// drei Wege wie im Profil-Editor. "Absenden" sendet los (und
  /// schließt erst bei Erfolg).
  Future<String?> _frageUngespeichert() {
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(L10n.t(ctx, 'profile.edit.unsavedTitle')),
        content: Text(L10n.t(ctx, 'bug.unsavedBody')),
        // NUTZERWUNSCH (14.12.2026): Buttons mittig statt rechts.
        actionsAlignment: MainAxisAlignment.center,
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop('cancel'),
            child: Text(L10n.t(ctx, 'common.cancel')),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop('discard'),
            child: Text(L10n.t(ctx, 'profile.edit.unsavedDiscard')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop('save'),
            child: Text(L10n.t(ctx, 'bug.send')),
          ),
        ],
      ),
    );
  }

  Future<void> _pickImage(ImageSource source) async {
    if (_images.length >= BugReportLimits.maxImages) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            L10n.tf(context, 'bugreport.maxImages', {
              'n': '${BugReportLimits.maxImages}',
            }),
          ),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    final XFile? picked = await _picker.pickImage(
      source: source,
      maxWidth: 1200,
      maxHeight: 1200,
      imageQuality: 85,
    );

    if (picked == null) return;

    final file = File(picked.path);
    final bytes = await file.readAsBytes();

    final valid = _isValidImage(bytes, picked.name);
    if (!valid) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(L10n.t(context, 'bugreport.badFormat'))),
      );
      return;
    }

    final compressed = await _compressImage(bytes);
    if (compressed == null) {
      // Audit M-21: Fail-closed - ohne erfolgreiches Re-Encoding (und damit
      // EXIF-Entfernung) wird der Screenshot NICHT angehängt.
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(L10n.t(context, 'bugreport.prepareFailed'))),
      );
      return;
    }
    if (!mounted) return;
    setState(() {
      _images.add(compressed);
    });
  }

  bool _isValidImage(Uint8List bytes, String filename) {
    final lower = filename.toLowerCase();
    final hasValidExtension =
        lower.endsWith('.jpg') ||
        lower.endsWith('.jpeg') ||
        lower.endsWith('.png');

    if (!hasValidExtension) return false;

    final mime = _detectMimeType(bytes);
    return mime == 'image/jpeg' || mime == 'image/png';
  }

  String _detectMimeType(Uint8List bytes) {
    // BEFUND (Security-Audit Teil 3): die Endung .png umging die Prüfung
    // und der PNG-Check suchte "PNG" irgendwo in 12 Bytes. Jetzt zählen
    // nur die Magic Bytes - die Endung ist Beiwerk.
    if (bytes.length >= 4 &&
        bytes[0] == 0xFF &&
        bytes[1] == 0xD8 &&
        bytes[2] == 0xFF) {
      return 'image/jpeg';
    }
    if (bytes.length >= 8 &&
        bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47 &&
        bytes[4] == 0x0D &&
        bytes[5] == 0x0A &&
        bytes[6] == 0x1A &&
        bytes[7] == 0x0A) {
      return 'image/png';
    }
    return 'application/octet-stream';
  }

  /// Audit M-21: Dekodieren + Neu-Encodieren entfernt ALLE Metadaten
  /// (EXIF/GPS). Rückgabe `null` bei Fehlschlag - die Originalbytes mit
  /// potenziellen GPS-/Gerätedaten werden NIE durchgereicht.
  Future<Uint8List?> _compressImage(Uint8List bytes) async {
    // AKKU (03.11.2026): Die Bildverarbeitung läuft im Hintergrund-
    // Isolate (compute). Das `image`-Paket ist reines Dart - ohne
    // compute() blockiert das Dekodieren und Neu-Encodieren den
    // UI-Thread; bei einem großen Foto ist der Bildschirm dann weder
    // bedienbar noch flüssig.
    try {
      final compressed = await compute(_compressImageTask, bytes);
      // Ein nicht dekodierbares Bild liefert null - der Aufrufer meldet
      // dann einen Fehlschlag statt eines leeren Anhangs.
      return compressed == null ? null : Uint8List.fromList(compressed);
    } catch (_) {
      return null;
    }
  }

  /// Die eigentliche Bildarbeit - läuft im Isolate.
  ///
  /// Top-Level-Funktion: compute() braucht eine Funktion, die nicht auf
  /// den Zustand der Klasse zugreift.
  static Uint8List? _compressImageTask(Uint8List bytes) {
    final image = img.decodeImage(bytes);
    // BEFUND (Security-Audit Teil 3): vorher lieferte ein
    // nicht dekodierbares Bild eine LEERE Liste - daraus wurde ein leerer
    // Anhang statt ein Fehlschlag.
    if (image == null) return null;

    final resized = img.copyResize(
      image,
      width: 1024,
      height: (image.height * 1024 / image.width).round(),
    );

    return Uint8List.fromList(img.encodeJpg(resized, quality: 75));
  }

  List<String> _base64Images() {
    return _images
        .map((image) {
          try {
            return base64Encode(image);
          } catch (_) {
            return '';
          }
        })
        .where((value) => value.isNotEmpty)
        .toList();
  }

  Future<void> _submitBrevo() async {
    if (!_formKey.currentState!.validate()) return;
    if (_isSubmitting) return;

    setState(() => _isSubmitting = true);

    try {
      final service = ref.read(brevoBugReportServiceProvider);
      final images = _base64Images();
      final ok = await service.submitBugReport(
        summary: L10n.t(context, 'bugreport.defaultSummary'),
        description: _descriptionCtrl.text,
        base64Images: images.isEmpty ? null : images,
        mitDiagnose: _diagnoseErlaubt,
      );

      if (!mounted) return;
      Navigator.of(context).pop();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            ok
                ? L10n.t(context, 'bugreport.sent')
                : L10n.t(context, 'bugreport.notSent'),
          ),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } catch (e) {
      appLog('[BUG_REPORT] Fehler: $e');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(L10n.t(context, 'bugreport.sendFailed')),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _isSubmitting = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      // SYSTEM-ZURÜCK UND PFEIL: bei ungesendetem Inhalt wird
      // nachgefragt, sonst geht es direkt raus (Vorbild Profil-Editor).
      canPop: !_istDreckig(),
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        // WIE IM VORBILD: den GoRouter VOR dem Dialog sichern, danach
        // über ihn poppen (Navigator.maybePop() nähme nach dem Dialog
        // dessen eigene Route als oberste - Befund 03.12.2026).
        final router = GoRouter.of(context);
        final wahl = await _frageUngespeichert();
        if (!context.mounted) return;
        if (wahl == 'save') {
          // Absenden schließt den Bildschirm selbst - aber erst, wenn
          // der Report wirklich raus ist (prüft die Eingaben selbst).
          await _submitBrevo();
        } else if (wahl == 'discard') {
          router.pop();
        }
      },
      child: Scaffold(
        appBar: AppBar(title: Text(L10n.t(context, 'bug.title'))),
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Form(
            key: _formKey,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                FilledButton.icon(
                  onPressed: () async {
                    await _launchUrl(
                      Uri.parse('https://github.com/Toterboy/Thestia/issues'),
                    );
                  },
                  icon: const Icon(Icons.open_in_browser),
                  label: Text(L10n.t(context, 'bug.github')),
                ),
                const SizedBox(height: 8),
                Text(
                  L10n.t(context, 'bug.githubBody'),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: 24),
                const Divider(),
                const SizedBox(height: 16),
                Text(
                  L10n.t(context, 'bug.privateBody'),
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
                const SizedBox(height: 16),
                TextFormField(
                  enableIMEPersonalizedLearning: false,
                  autocorrect: false,
                  enableSuggestions: false,
                  controller: _descriptionCtrl,
                  keyboardType: TextInputType.multiline,
                  maxLength: BugReportLimits.maxDescriptionLength,
                  decoration: InputDecoration(
                    labelText: L10n.t(context, 'bug.descLabel'),
                    hintText: L10n.t(context, 'common.whatHappened'),
                  ),
                  maxLines: 5,
                  validator: (value) {
                    if (value == null || value.trim().isEmpty) {
                      return L10n.t(context, 'bug.descMissing');
                    }
                    if (value.trim().length < 5) {
                      return L10n.t(context, 'bug.descShort');
                    }
                    if (value.length > BugReportLimits.maxDescriptionLength) {
                      return L10n.tf(context, 'bug.descLong', {
                        'n': '${BugReportLimits.maxDescriptionLength}',
                      });
                    }
                    return null;
                  },
                ),
                const SizedBox(height: 12),
                if (_images.isNotEmpty) ...[
                  Text(L10n.t(context, 'bug.preview')),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (var i = 0; i < _images.length; i++)
                        Stack(
                          children: [
                            ClipRRect(
                              borderRadius: BorderRadius.circular(12),
                              child: Image.memory(
                                _images[i],
                                height: 120,
                                width: 120,
                                fit: BoxFit.cover,
                              ),
                            ),
                            Positioned(
                              top: 4,
                              right: 4,
                              child: InkWell(
                                onTap: () => setState(() {
                                  _images.removeAt(i);
                                }),
                                child: Container(
                                  padding: const EdgeInsets.all(4),
                                  decoration: BoxDecoration(
                                    color: Colors.black.withValues(alpha: 0.6),
                                    shape: BoxShape.circle,
                                  ),
                                  child: const Icon(
                                    Icons.close,
                                    size: 16,
                                    color: Colors.white,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                ],
                if (_images.length < BugReportLimits.maxImages)
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () => _pickImage(ImageSource.gallery),
                          icon: const Icon(Icons.photo_library),
                          label: Text(L10n.t(context, 'bug.gallery')),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () => _pickImage(ImageSource.camera),
                          icon: const Icon(Icons.camera_alt),
                          label: Text(L10n.t(context, 'bug.camera')),
                        ),
                      ),
                    ],
                  ),
                const SizedBox(height: 12),
                Text(
                  L10n.tf(context, 'bug.limits', {
                    'images': '${BugReportLimits.maxImages}',
                    'text': '${BugReportLimits.maxDescriptionLength}',
                  }),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: 8),
                // EINVERSTÄHNIS-ABFRAGE (22.12.2026): klar benannt,
                // STANDARD AUS. Der Ausschnitt des internen Protokolls
                // ist für die Fehlersuche gedacht - er geht nur raus,
                // wenn der Nutzer das hier beim Senden bestätigt.
                CheckboxListTile(
                  value: _diagnoseErlaubt,
                  onChanged: (wert) {
                    setState(() => _diagnoseErlaubt = wert ?? false);
                  },
                  title: Text(L10n.t(context, 'bug.diagnoseTitle')),
                  subtitle: Text(L10n.t(context, 'bug.diagnoseBody')),
                  controlAffinity: ListTileControlAffinity.leading,
                  contentPadding: EdgeInsets.zero,
                ),
                const SizedBox(height: 16),
                FilledButton(
                  onPressed: _isSubmitting ? null : _submitBrevo,
                  child: _isSubmitting
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Text(L10n.t(context, 'bug.send')),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

Future<void> _launchUrl(Uri uri) async {
  try {
    final launched = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!launched) {
      appLog('[URL_LAUNCHER] Konnte $uri nicht öffnen.');
    }
  } catch (e) {
    appLog('[URL_LAUNCHER] Fehler: $e');
  }
}
