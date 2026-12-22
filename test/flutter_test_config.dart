import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:projectm/services/field_data_store.dart';

Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  setUp(() async {
    // Open lazily so each test can seed legacy preferences before migration.
    await FieldDataStore.configureForTesting(
      openDatabase: () =>
          Hive.openBox<Map>('field_data_test', bytes: Uint8List(0)),
    );
  });
  tearDown(FieldDataStore.close);
  await testMain();
}
