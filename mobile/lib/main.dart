import 'package:flutter/material.dart';

import 'core/fleet.dart';
import 'ui/app.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(FleetBarApp(fleet: await Fleet.load()));
}
