import 'package:hive_ce/hive_ce.dart';

import 'local_field_database_io.dart'
    if (dart.library.js_interop) 'local_field_database_web.dart'
    as platform;

/// Opens persistent on-device storage; no network connection is involved.
Future<Box<Map>> openLocalFieldDatabase() => platform.openLocalFieldDatabase();
