import 'dart:async';

import 'package:drift/native.dart';

import '../database/database.dart';

final _albums = Expando<AppDatabase>();

AppDatabase rehearsalAlbum(AppDatabase library) {
  final prior = _albums[library];
  if (prior != null) return prior;
  final memory = AppDatabase(NativeDatabase.memory());
  _albums[library] = memory;
  // Drop the scratch database with its account, even during a sign-out.
  library.tableUpdates().listen(null, onDone: () => unawaited(memory.close()));
  return memory;
}
