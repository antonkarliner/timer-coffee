import 'dart:async';

import 'package:auto_route/auto_route.dart';
import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';

import '../app_router.gr.dart';
import '../database/database.dart';
import 'home_tab_shortcuts.dart';

enum BeansSection { inventory, explore }

/// Kept above the Home tabs so a lazy Beans tab can consume the request
/// after it mounts. The request belongs only to the initiating library.
class BeansExploreLink extends ChangeNotifier {
  (AppDatabase, BeansSection)? _pending;

  void request(AppDatabase db, {BeansSection section = BeansSection.explore}) {
    _pending = (db, section);
    notifyListeners();
  }

  BeansSection? take(AppDatabase db) {
    final pending = _pending;
    if (pending == null || pending.$1 != db) return null;
    _pending = null;
    return pending.$2;
  }
}

Future<void> openBeansExplore(BuildContext context, AppDatabase db) =>
    openBeansSection(context.router.root, db, BeansSection.explore);

/// A warm launch can find Beans already open on the other section.
/// Send the nested selection only after Home is safe to show.
Future<void> openBeansSection(
  StackRouter router,
  AppDatabase db,
  BeansSection section, {
  bool Function()? isCurrent,
}) async {
  bool current() =>
      (db.accountScope?.isLocalLibraryActive ?? true) &&
      (isCurrent?.call() ?? true);
  final handled = await showHomeTabForShortcut(
    router,
    '/beans',
    isCurrent: current,
  );
  if (!current() || router.hasPagelessTopRoute) return;
  if (handled && router.stackData.lastOrNull?.name != HomeRoute.name) return;
  final context = router.navigatorKey.currentContext;
  if (context == null || !context.mounted) return;
  context.read<BeansExploreLink>().request(db, section: section);
  if (!handled) {
    unawaited(
      router.push<void>(const HomeRoute(children: [CoffeeBeansRoute()])),
    );
  }
}
