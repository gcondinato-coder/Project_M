import 'package:hive_ce/hive_ce.dart';

Future<Box<Map>> openLocalFieldDatabase() =>
    Hive.openBox<Map>('mangrove_field_data');
