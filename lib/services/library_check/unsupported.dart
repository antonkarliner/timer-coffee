import '../../database/account_database_scope.dart';
import 'result.dart';

Future<List<LibraryResult>> inspectLibraries(String current, String query) =>
    throw UnsupportedError('Available on Android');

Future<RecoveryPreview> previewAccountRecovery(
  AccountDatabaseScope scope,
  bool guest,
  String query, {
  String? restoreToken,
}) => throw UnsupportedError('Available on Android');
