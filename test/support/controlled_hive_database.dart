import 'dart:async';

import 'package:hive_ce/hive.dart';

class DatabaseWriteControl {
  bool rejectWrites = false;
  int writeAttempts = 0;
  Completer<void>? nextTestsWriteStarted;
  Future<void>? nextTestsWriteGate;
}

class ControlledDatabase implements Box<Map> {
  ControlledDatabase(this.database, this.control);

  final Box<Map> database;
  final DatabaseWriteControl control;

  @override
  Map? get(dynamic key, {Map? defaultValue}) =>
      database.get(key, defaultValue: defaultValue);

  @override
  Future<void> put(dynamic key, Map value) async {
    control.writeAttempts++;
    final gate = control.nextTestsWriteGate;
    if (gate != null) {
      control.nextTestsWriteGate = null;
      control.nextTestsWriteStarted?.complete();
      control.nextTestsWriteStarted = null;
      await gate;
    }
    if (control.rejectWrites) throw StateError('Device storage unavailable.');
    await database.put(key, value);
  }

  @override
  Future<void> close() => database.close();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
