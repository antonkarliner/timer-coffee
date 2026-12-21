import 'dart:async';

import 'package:flutter/material.dart';

import '../services/analytics_service.dart';
import 'album.dart';
import 'fig_letter.dart';
import 'fig_mailbox.dart';
import 'recap_screen.dart';

/// Mark the surprise only when it was actually on screen. A higher-priority
/// Finish card can still win while the brew write is in flight.
class FinishLetter extends StatefulWidget {
  const FinishLetter(this.mail, this.item, {super.key});
  final FigMailbox mail;
  final FigEnvelope item;

  @override
  State<FinishLetter> createState() => _FinishLetterState();
}

class _FinishLetterState extends State<FinishLetter> {
  bool opening = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || widget.mail.letter?.key != widget.item.key) return;
      WildBrewsEvent.mailShown.track();
      unawaited(widget.mail.shown(widget.item));
    });
  }

  Future<void> open() async {
    final mail = widget.mail;
    if (opening || mail.letter?.key != widget.item.key) return;
    opening = true;
    WildBrewsEvent.mailTapped.track();
    mail.request(widget.item);
    try {
      await openRecap(context, album: true);
    } finally {
      mail.clearRequest();
      opening = false;
    }
  }

  @override
  Widget build(BuildContext context) => FigLetter(
    index: widget.item.index,
    total: widget.item.total,
    ids: widget.item.ids,
    ready: true,
    finish: true,
    onOpen: open,
  );
}
