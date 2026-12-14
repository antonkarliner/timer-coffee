import 'dart:async';

import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../../services/analytics_service.dart';
import '../../services/notification_ask_service.dart';
import '../../theme/design_tokens.dart';
import '../../utils/app_logger.dart';
import '../base_buttons.dart';

/// The optional reminder lives inside the first-brew celebration. It never
/// occupies another Finish slot or interrupts rating the cup.
class FirstBrewReminder extends StatefulWidget {
  const FirstBrewReminder({
    super.key,
    required this.permissions,
    required this.brewCount,
    required this.schedule,
  });

  final NotificationAskService permissions;
  final int brewCount;
  final Future<bool> Function() schedule;

  @override
  State<FirstBrewReminder> createState() => _FirstBrewReminderState();
}

enum _Stage { offered, requesting, scheduled, denied, failed, dismissed }

class _FirstBrewReminderState extends State<FirstBrewReminder> {
  _Stage _stage = _Stage.offered;

  static const _source = {
    'source': 'finish_screen',
    'copy': 'inline_tomorrow',
    'ask_index': 1,
  };

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(widget.permissions.markFirstBrewReminderShown());
      AnalyticsService.maybeInstance?.track(
        'notification_permission_shown',
        properties: {..._source, 'brew_count': widget.brewCount},
      );
    });
  }

  static void _trackResult(String result) {
    AnalyticsService.maybeInstance?.track(
      'notification_permission_result',
      properties: {..._source, 'result': result},
    );
  }

  void _dismiss() {
    if (_stage != _Stage.offered) return;
    _trackResult('skipped');
    setState(() => _stage = _Stage.dismissed);
  }

  Future<void> _request() async {
    if (_stage != _Stage.offered) return;
    if (widget.permissions.hasNotificationChoice) {
      _trackResult('skipped');
      setState(() => _stage = _Stage.failed);
      return;
    }
    setState(() => _stage = _Stage.requesting);
    final schedule = widget.schedule;
    bool? permission;
    var result = _Stage.failed;
    try {
      final enabled = await widget.permissions.requestSystemPermissionAndEnable(
        onOsResult: (granted) => permission = granted,
      );
      _trackResult(switch (permission) {
        true => 'granted',
        false => 'denied',
        null => 'error',
      });
      if (permission == false) {
        result = _Stage.denied;
      } else if (enabled && await schedule()) {
        result = _Stage.scheduled;
      }
    } catch (e) {
      AppLogger.error('Could not set first brew reminder', errorObject: e);
    }
    if (mounted) setState(() => _stage = result);
  }

  @override
  Widget build(BuildContext context) {
    final loc = AppLocalizations.of(context)!;
    if (_stage == _Stage.dismissed) return const SizedBox.shrink();
    final message = switch (_stage) {
      _Stage.scheduled => loc.firstBrewReminderScheduled,
      _Stage.denied => loc.brewLaterDenied,
      _Stage.failed => loc.firstBrewReminderFailed,
      _ => null,
    };
    if (message != null) {
      return Semantics(
        identifier: _stage == _Stage.scheduled
            ? 'firstBrewReminderScheduled'
            : 'firstBrewReminderFailed',
        liveRegion: true,
        child: Text(
          message,
          textAlign: TextAlign.center,
          style: AppTextStyles.body,
        ),
      );
    }

    final busy = _stage == _Stage.requesting;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Divider(),
        Row(
          children: [
            Expanded(
              child: Semantics(
                identifier: 'firstBrewReminderAction',
                child: AppTextButton(
                  icon: Icons.notifications_outlined,
                  label: loc.firstBrewRemindTomorrow,
                  isLoading: busy,
                  onPressed: busy ? null : _request,
                ),
              ),
            ),
            Semantics(
              identifier: 'firstBrewReminderDismiss',
              child: IconButton(
                tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
                icon: const Icon(Icons.close, size: AppIconSize.small),
                onPressed: busy ? null : _dismiss,
              ),
            ),
          ],
        ),
        Text(
          loc.firstBrewReminderDisclosure,
          textAlign: TextAlign.center,
          style: AppTextStyles.caption,
        ),
      ],
    );
  }
}
