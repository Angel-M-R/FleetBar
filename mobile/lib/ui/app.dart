import 'package:flutter/material.dart';

import '../core/fleet.dart';
import 'fleet_screen.dart';
import 'theme.dart';

class FleetBarApp extends StatefulWidget {
  const FleetBarApp({super.key, required this.fleet});
  final Fleet fleet;

  @override
  State<FleetBarApp> createState() => _FleetBarAppState();
}

class _FleetBarAppState extends State<FleetBarApp> {
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    widget.fleet.start();
    // Hidden, not inactive: a notification shade must not drop the connections.
    _lifecycle = AppLifecycleListener(onShow: widget.fleet.start, onHide: widget.fleet.stop);
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    widget.fleet.stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'FleetBar',
    debugShowCheckedModeBanner: false,
    theme: buildTheme(Brightness.light),
    darkTheme: buildTheme(Brightness.dark),
    home: FleetScreen(fleet: widget.fleet),
  );
}
