import 'package:hive_ce/hive_ce.dart';
import 'package:path_provider/path_provider.dart';

Future<Box<Map>> openLocalFieldDatabase() async {
  final directory = await getApplicationSupportDirectory();
  await directory.create(recursive: true);
  return Hive.openBox<Map>('mangrove_field_data', path: directory.path);
}
