import 'dart:io';

import 'package:coffee_timer/database/database.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

class _InterruptedUpgrade extends AppDatabase {
  _InterruptedUpgrade(super.executor, this.column);

  final String column;
  final interruption = StateError('Interrupted after adding a column');

  @override
  Future<void> customStatement(String statement, [List<dynamic>? args]) async {
    await super.customStatement(statement, args);
    if (statement.startsWith('ALTER TABLE') && statement.contains(column)) {
      throw interruption;
    }
  }
}

void main() {
  for (final column in ['cloud_revision', 'pin_edit']) {
    test('42 to 43 resumes after adding $column', () async {
      final dir = Directory.systemTemp.createTempSync('recap-migration-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File('${dir.path}/library.sqlite');
      // Let the real 41 → 42 step create the album before interrupting 43.
      final first = _InterruptedUpgrade(
        NativeDatabase(file, setup: (raw) => raw.userVersion = 41),
        column,
      );
      try {
        await expectLater(
          first.select(first.recapPrints).get(),
          throwsA(same(first.interruption)),
        );
      } finally {
        await first.close();
      }

      final db = AppDatabase(
        NativeDatabase(
          file,
          setup: (raw) {
            expect(raw.userVersion, 42);
            final columns = raw
                .select("PRAGMA table_info('recap_prints')")
                .map((row) => row['name']);
            expect(columns, [
              'edition_key',
              'snapshot',
              'pinned',
              'cloud_revision',
              if (column == 'pin_edit') 'pin_edit',
            ]);
            raw.execute(
              "INSERT INTO recap_prints (edition_key, snapshot, pinned, cloud_revision) "
              "VALUES ('2026:wb.110', 'original', 1, 7)",
            );
            if (column == 'pin_edit') {
              raw.execute("UPDATE recap_prints SET pin_edit = 'pending'");
            }
          },
        ),
      );
      addTearDown(db.close);
      final row = await db.select(db.recapPrints).getSingle();
      expect(row.snapshot, 'original');
      expect(row.pinned, isTrue);
      expect(row.cloudRevision, 7);
      expect(row.pinEdit, column == 'pin_edit' ? 'pending' : null);
      final version = await db.customSelect('PRAGMA user_version').getSingle();
      expect(version.read<int>('user_version'), 43);
    });
  }
}
