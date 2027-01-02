import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../core/fleet.dart';
import '../core/pairing.dart';
import 'host_screen.dart';
import 'theme.dart';

/// Replaced in widget tests, which have no camera.
Widget Function(ValueChanged<String> onCode) scannerBuilder = _Camera.new;

/// The name that the Mac shows before authorizing this phone.
Future<String> _phoneName() async {
  try {
    final info = DeviceInfoPlugin();
    return defaultTargetPlatform == TargetPlatform.iOS
        ? (await info.iosInfo).name
        : (await info.androidInfo.then((info) => info.name.isEmpty ? info.model : info.name));
  } catch (_) {
    return 'Móvil';
  }
}

class ScanScreen extends StatefulWidget {
  const ScanScreen({super.key, required this.fleet});
  final Fleet fleet;

  @override
  State<ScanScreen> createState() => _ScanScreenState();
}

enum _Step { scan, connect, confirm, save }

class _ScanScreenState extends State<ScanScreen> {
  _Step _step = _Step.scan;
  String? _problem;
  Pairing? _pairing;

  @override
  void dispose() {
    _pairing?.close();
    super.dispose();
  }

  Future<void> _found(String text) async {
    if (_step != _Step.scan || _problem != null) return;
    final invitation = Invitation.parse(text);
    if (invitation == null) {
      setState(() => _problem = 'Ese código no es de FleetBar. Ábrelo en el Mac desde Equipos, Añadir móvil.');
      return;
    }
    HapticFeedback.mediumImpact().ignore();
    final navigator = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final pairing = _pairing = Pairing(invitation);
    setState(() => _step = _Step.connect);
    try {
      final result = await pairing.run(
        name: await _phoneName(),
        publicKey: widget.fleet.key.publicKey,
        onWaiting: () => mounted ? setState(() => _step = _Step.confirm) : null,
      );
      // The Mac has already authorized the key, so keep the hosts even if the
      // person has left this screen.
      if (mounted) setState(() => _step = _Step.save);
      await widget.fleet.adopt(result.hosts, fingerprintReader);
      if (!mounted) return;
      if (result.hosts.isEmpty) {
        setState(() {
          _step = _Step.scan;
          _problem = 'El Mac no pudo autorizar ningún equipo. Allí verás el motivo.';
        });
        return;
      }
      navigator.pop();
      final count = result.hosts.length;
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            [
              count == 1 ? 'Equipo añadido.' : '$count equipos añadidos.',
              if (result.failed.isNotEmpty) 'No se pudo con ${result.failed.join(', ')}.',
            ].join(' '),
          ),
        ),
      );
    } on PairingError catch (error) {
      if (!mounted) return;
      setState(() {
        _step = _Step.scan;
        _problem = error.message;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final problem = _problem;
    final secondary = TextStyle(color: Palette.of(context).secondary, height: 1.4);
    return Scaffold(
      appBar: AppBar(title: const Text('Escanear desde el Mac')),
      body: SafeArea(
        child: problem == null && _step == _Step.scan
            ? Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
                    child: Text(
                      'En el Mac, abre FleetBar, pulsa Equipos y después Añadir móvil.',
                      textAlign: TextAlign.center,
                      style: secondary,
                    ),
                  ),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                      child: ClipRRect(borderRadius: BorderRadius.circular(20), child: scannerBuilder(_found)),
                    ),
                  ),
                ],
              )
            : Center(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(32),
                  child: Column(
                    children: [
                      if (problem != null) ...[
                        Icon(Icons.qr_code_2, size: 48, color: Palette.of(context).secondary),
                        const SizedBox(height: 16),
                        Text(problem, textAlign: TextAlign.center, style: const TextStyle(height: 1.4)),
                        const SizedBox(height: 20),
                        FilledButton(
                          onPressed: () => setState(() => _problem = null),
                          child: const Text('Escanear otra vez'),
                        ),
                      ] else ...[
                        const CircularProgressIndicator(),
                        const SizedBox(height: 20),
                        Text(switch (_step) {
                          _Step.confirm => 'Confirma en el Mac',
                          _Step.save => 'Añadiendo equipos…',
                          _ => 'Conectando con el Mac…',
                        }, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
                        if (_step == _Step.confirm) ...[
                          const SizedBox(height: 6),
                          Text(
                            'Elige allí los equipos que quieres ver y pulsa Autorizar.',
                            textAlign: TextAlign.center,
                            style: secondary,
                          ),
                        ],
                      ],
                    ],
                  ),
                ),
              ),
      ),
    );
  }
}

class _Camera extends StatefulWidget {
  const _Camera(this.onCode);
  final ValueChanged<String> onCode;

  @override
  State<_Camera> createState() => _CameraState();
}

class _CameraState extends State<_Camera> {
  final _controller = MobileScannerController(formats: const [BarcodeFormat.qrCode]);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MobileScanner(
    controller: _controller,
    onDetect: (capture) {
      final text = capture.barcodes.firstOrNull?.rawValue;
      if (text != null) widget.onCode(text);
    },
    placeholderBuilder: (_) => ColoredBox(color: Palette.of(context).surface),
    errorBuilder: (context, error) => ColoredBox(
      color: Palette.of(context).surface,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Text(
            error.errorCode == MobileScannerErrorCode.permissionDenied
                ? 'FleetBar necesita la cámara para leer el código. Actívala en los ajustes del móvil o añade el equipo a mano.'
                : 'No se puede usar la cámara. Añade el equipo a mano.',
            textAlign: TextAlign.center,
            style: const TextStyle(height: 1.4),
          ),
        ),
      ),
    ),
  );
}
