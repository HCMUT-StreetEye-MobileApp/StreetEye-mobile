import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

export 'package:sqflite_common_ffi/sqflite_ffi.dart' show databaseFactoryFfi;

/// Path of a new SQLite file in a temp folder that is deleted when the test
/// ends. Tests run on the desktop, so open it with [databaseFactoryFfi].
///
/// Call it in setUp, then register the store's close with addTearDown:
/// tear-downs run last-in first-out, so the store closes before its folder
/// is deleted.
String tempDatabasePath() {
  sqfliteFfiInit();
  final dir = Directory.systemTemp.createTempSync('streeteye_test');
  addTearDown(() => dir.deleteSync(recursive: true));
  return '${dir.path}/test.db';
}
