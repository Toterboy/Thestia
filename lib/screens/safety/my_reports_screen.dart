import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/services/profile/report_service.dart';

/// Die eigenen Meldungen mit ihrem Bearbeitungsstand.
///
/// NUTZERWUNSCH (22.11.2026): "Blockierte Nutzer und Meldungen sollen
/// beide als einzelne Screens, damit der Safety Center Screen nicht
/// überladen wird, wenn es viele blockierungen und oder Meldungen
/// gibt."
///
/// Vorher stand diese Liste direkt im Safety Center - eine Zeile je
/// Meldung. Jetzt hat sie ihren eigenen Screen.
///
/// Es stehen bewusst nur der Status und der Typ der Meldung hier -
/// keine Details über Dritte (das ist der Grund für diese Ansicht).
class MyReportsScreen extends ConsumerStatefulWidget {
  const MyReportsScreen({super.key});

  @override
  ConsumerState<MyReportsScreen> createState() => _MyReportsScreenState();
}

class _MyReportsScreenState extends ConsumerState<MyReportsScreen> {
  List<MyReportEntry>? _reports;
  bool _fehler = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      // AUDIT 4 (H11): über den getesteten ReportService - vorher lief
      // hier ein eigener RPC-Aufruf parallel zum Service.
      final reports = await ref.read(reportServiceProvider).listMyReports();
      if (mounted) {
        setState(() {
          _reports = reports;
          _fehler = false;
        });
      }
    } catch (_) {
      // AUDIT 4 (L12): Ein Ladefehler ist NICHT "keine Meldungen".
      if (mounted) {
        setState(() {
          _reports = null;
          _fehler = true;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(L10n.t(context, 'safety.myReports'))),
      body: _reports == null
          ? (_fehler
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            L10n.t(context, 'common.error'),
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 12),
                          FilledButton(
                            onPressed: _load,
                            child: Text(L10n.t(context, 'common.retry')),
                          ),
                        ],
                      ),
                    ),
                  )
                : const Center(
                    child: SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  ))
          : _reports!.isEmpty
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  L10n.t(context, 'safety.noReports'),
                  style: const TextStyle(color: Colors.grey),
                  textAlign: TextAlign.center,
                ),
              ),
            )
          : ListView.separated(
              padding: const EdgeInsets.symmetric(vertical: 8),
              itemCount: _reports!.length,
              separatorBuilder: (_, _) => const Divider(height: 1),
              itemBuilder: (context, index) {
                final report = _reports![index];
                return ListTile(
                  leading: Icon(
                    report.status == 'pending'
                        ? Icons.hourglass_top
                        : Icons.check_circle_outline,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                  title: Text(
                    report.reportType.isEmpty
                        ? L10n.t(context, 'report.type.default')
                        : report.reportType,
                  ),
                  subtitle: Text(report.statusLabel),
                );
              },
            ),
    );
  }
}
