import 'package:flutter/foundation.dart';

import '../database/database.dart';
import 'preview_stub.dart' if (dart.library.ffi) 'preview_native.dart';

/// Native QA builds can rehearse a new season without changing a single
/// library row. Only the private album uses this executor. History is real.
const previewWildBrews = !kIsWeb && bool.fromEnvironment('WILD_BREWS_PREVIEW');

AppDatabase printsFor(AppDatabase library) =>
    previewWildBrews ? rehearsalAlbum(library) : library;
