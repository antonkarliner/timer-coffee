import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../database/database.dart';
import '../../l10n/app_localizations.dart';
import '../../providers/database_provider.dart';
import '../../services/analytics_service.dart';
import '../../services/library_check/result.dart';
import '../../services/library_check/unsupported.dart'
    if (dart.library.io) '../../services/library_check/native.dart';
import '../../theme/design_tokens.dart';
import '../../widgets/base_buttons.dart';
import '../../widgets/fields/labeled_field.dart';
import '../../widgets/settings/settings_list.dart';

class LibraryCheckHeading extends StatefulWidget {
  const LibraryCheckHeading({super.key, required this.title});
  final String title;
  @override
  State<LibraryCheckHeading> createState() => _LibraryCheckHeadingState();
}

class _LibraryCheckHeadingState extends State<LibraryCheckHeading> {
  final List<Duration> _taps = [];
  final Stopwatch _clock = Stopwatch()..start();

  void _tap() {
    final now = _clock.elapsed;
    _taps.removeWhere((time) => now - time > const Duration(seconds: 3));
    _taps.add(now);
    if (_taps.length < 7) return;
    _taps.clear();
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const SupportReportScreen()),
    );
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    onTap: _tap,
    child: SettingsSectionHeader(title: widget.title),
  );
}

class SupportReportScreen extends StatefulWidget {
  const SupportReportScreen({super.key});
  @override
  State<SupportReportScreen> createState() => _SupportReportScreenState();
}

class _SupportReportScreenState extends State<SupportReportScreen> {
  String _name = '';
  String _query = '';
  String _description = '';
  bool _checking = false;
  String? _details;
  String? _restoreToken;
  String? _reviewedGuest;

  Future<void> _check() async {
    FocusScope.of(context).unfocus();
    final db = context.read<AppDatabase>();
    final scope = db.accountScope;
    final user = scope?.currentUser;
    final sync = context.read<DatabaseProvider>();
    final analytics = context.read<AnalyticsService>();
    final locale = Localizations.localeOf(context).toLanguageTag();
    final isIOS = defaultTargetPlatform == TargetPlatform.iOS;
    final lines = [
      'Timer.Coffee ${isIOS ? 'iOS' : 'Android'} support report',
      'Locale: $locale',
      'Session: ${user == null
          ? "offline / signed out"
          : user.isAnonymous
          ? "guest"
          : "signed in"}',
      'Analytics settings: general=${analytics.generalEnabled}, brews=${analytics.brewsEnabled}, beans=${analytics.beansEnabled}',
    ];
    setState(() {
      _checking = true;
      _restoreToken = null;
      _details = null;
    });
    try {
      final app = await PackageInfo.fromPlatform();
      lines.add('App: ${app.version} (build ${app.buildNumber})');
    } catch (_) {
      lines.add('App version: unavailable');
    }
    try {
      final info = DeviceInfoPlugin();
      if (isIOS) {
        final device = await info.iosInfo;
        lines.add(
          'Device: ${device.utsname.machine}, iOS ${device.systemVersion}',
        );
      } else {
        final device = await info.androidInfo;
        lines.add(
          'Device: ${device.manufacturer} ${device.model}, Android ${device.version.release} (API ${device.version.sdkInt})',
        );
      }
    } catch (_) {
      lines.add('Device information: unavailable');
    }
    try {
      final last = await sync.getLastRecipeSyncTimestamp();
      lines.add(
        'Private recipe sync (UTC): ${last?.toUtc().toIso8601String() ?? "none recorded"}',
      );
    } catch (_) {
      lines.add('Private recipe sync: unavailable');
    }
    try {
      if (scope != null && user?.isAnonymous == true) {
        final preview = await previewGuestRecovery(scope.databaseName, _query);
        if (!mounted) return;
        if (!scope.isActive) {
          setState(() => _checking = false);
          return;
        }
        _restoreToken = preview.token;
        _reviewedGuest = scope.databaseName;
        lines.addAll(['', preview.text]);
      } else {
        final results = await inspectLibraries(
          scope?.databaseName ?? 'db.sqlite',
          _query,
        );
        for (final item in results) {
          final title = switch (item.kind) {
            LibraryKind.current => 'Current library',
            LibraryKind.legacy => 'Legacy library',
          };
          final c = item.counts;
          lines.add('');
          if (!item.exists) {
            lines.add('$title: file absent');
            continue;
          }
          if (c == null) {
            lines.add('$title: could not read');
            continue;
          }
          lines.add('$title (schema ${c.schema})');
          lines.add(
            'Custom recipes: ${c.personal}, built-in: ${c.catalog} (V60: ${c.v60})',
          );
          lines.add(
            'Bags: ${c.bags ?? "unavailable"}, brews: ${c.brews ?? "unavailable"}',
          );
          if (_query.trim().isNotEmpty) {
            lines.add('Matching recipes: ${c.matches ?? "unavailable"}');
          }
        }
      }
    } catch (_) {
      lines.add('Local libraries: unavailable');
    }
    if (mounted) {
      setState(() {
        _details = lines.join('\n');
        _checking = false;
      });
    }
  }

  Future<void> _restore() async {
    final token = _restoreToken;
    final db = context.read<AppDatabase>();
    final scope = db.accountScope;
    if (_checking ||
        token == null ||
        scope == null ||
        scope.currentUser?.isAnonymous != true ||
        scope.databaseName != _reviewedGuest) {
      return;
    }
    setState(() {
      _checking = true;
      _restoreToken = null;
    });
    String message;
    try {
      final result = await previewGuestRecovery(
        scope.databaseName,
        _query,
        restoreToken: token,
      );
      if (result.applied && scope.isActive) {
        db.markTablesUpdated([
          db.brewingMethods,
          db.supportedLocales,
          db.recipes,
          db.recipeLocalizations,
          db.steps,
          db.coffeeBeans,
          db.userStats,
          db.userRecipePreferences,
        ]);
      }
      message = result.text;
    } catch (_) {
      message =
          'Could not verify the merge. Prepare a new preview to check the library.';
    }
    if (mounted) {
      setState(() {
        _checking = false;
        _details = scope.isActive ? message : null;
      });
    }
  }

  void _feedback(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  Future<void> _email(String report) async {
    final loc = AppLocalizations.of(context)!;
    final uri = Uri(
      scheme: 'mailto',
      path: 'support@timer.coffee',
      query:
          'subject=${Uri.encodeComponent(loc.supportReportTitle)}&body=${Uri.encodeComponent(report)}',
    );
    try {
      if (await launchUrl(uri, mode: LaunchMode.externalApplication)) return;
    } catch (_) {
      // The report remains available when the device has no mail handler.
    }
    if (mounted) _feedback(loc.supportReportMailError);
  }

  @override
  Widget build(BuildContext context) {
    final loc = AppLocalizations.of(context)!;
    final report = _details == null
        ? null
        : [
            if (_name.trim().isNotEmpty) '${loc.name}: ${_name.trim()}',
            if (_description.trim().isNotEmpty) _description.trim(),
            if (_query.trim().isNotEmpty)
              '${loc.recipeCreationScreenRecipeNameLabel}: ${_query.trim()}',
            _details!,
          ].join('\n\n');
    return SettingsPageScaffold(
      title: loc.supportReportTitle,
      titleIcon: Icons.bug_report_outlined,
      children: [
        Padding(
          padding: const EdgeInsets.all(AppSpacing.base),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(loc.supportReportIntro),
              const SizedBox(height: AppSpacing.base),
              LabeledField(
                label: '${loc.name} (${loc.optional})',
                maxLength: 80,
                onChanged: (value) => setState(() => _name = value),
              ),
              LabeledField(
                label: loc.supportReportIssue,
                isMultiline: true,
                maxLines: 3,
                maxLength: 500,
                onChanged: (value) => setState(() => _description = value),
              ),
              LabeledField(
                label:
                    '${loc.recipeCreationScreenRecipeNameLabel} (${loc.optional})',
                maxLength: 120,
                enabled: !_checking,
                onChanged: (value) => setState(() {
                  _query = value;
                  _details = null;
                }),
              ),
              AppElevatedButton(
                label:
                    context
                            .read<AppDatabase>()
                            .accountScope
                            ?.currentUser
                            ?.isAnonymous ==
                        true
                    ? loc.supportRecoveryPreview
                    : loc.supportReportRun,
                isLoading: _checking,
                onPressed: _checking ? null : _check,
              ),
              if (report != null) ...[
                const SizedBox(height: AppSpacing.base),
                SelectableText(report),
                if (_restoreToken != null) ...[
                  const SizedBox(height: AppSpacing.base),
                  Text(loc.supportRecoveryConsent),
                  AppElevatedButton(
                    label: loc.supportRecoveryMerge,
                    onPressed: _restore,
                  ),
                ],
                AppTextButton(
                  label: loc.supportReportCopy,
                  onPressed: () async {
                    await Clipboard.setData(ClipboardData(text: report));
                    if (mounted) _feedback(loc.supportReportCopied);
                  },
                ),
                AppElevatedButton(
                  label: loc.accountIdentityContactSupport,
                  icon: Icons.email_outlined,
                  onPressed: () => _email(report),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}
