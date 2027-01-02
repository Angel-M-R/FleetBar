import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

import '../core/host.dart';
import '../core/ssh.dart';
import 'theme.dart';
import 'widgets.dart';

/// iPad anchors the share sheet to a view.
Rect? shareOrigin(BuildContext context) {
  final box = context.findRenderObject() as RenderBox?;
  return box == null ? null : box.localToGlobal(Offset.zero) & box.size;
}

class KeyScreen extends StatelessWidget {
  const KeyScreen({super.key, required this.phoneKey, this.host});
  final PhoneKey phoneKey;
  final Host? host;

  @override
  Widget build(BuildContext context) {
    final command = phoneKey.installCommand;
    final account = host == null ? 'el usuario que tiene el agente' : 'el usuario ${host!.user}';
    return Scaffold(
      appBar: AppBar(title: const Text('Autorizar este móvil')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(
              'Ejecuta este comando en ${host?.name ?? 'cada equipo'} con $account. '
              'Puedes enviarlo a tu ordenador y pegarlo en una sesión SSH.',
              style: const TextStyle(fontSize: 15, height: 1.4),
            ),
            const SizedBox(height: 14),
            Panel(
              children: [
                Padding(
                  padding: const EdgeInsets.all(14),
                  child: SelectableText(command, style: code),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    icon: const Icon(Icons.copy, size: 18),
                    label: const Text('Copiar'),
                    onPressed: () async {
                      final messenger = ScaffoldMessenger.of(context);
                      await Clipboard.setData(ClipboardData(text: command));
                      messenger.showSnackBar(const SnackBar(content: Text('Comando copiado')));
                    },
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Builder(
                    builder: (context) => FilledButton.tonalIcon(
                      icon: const Icon(Icons.ios_share, size: 18),
                      label: const Text('Enviar'),
                      onPressed: () => SharePlus.instance.share(
                        ShareParams(text: command, sharePositionOrigin: shareOrigin(context)),
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 20),
            Text(
              'La clave privada se guarda en este móvil y no aparece en el comando. '
              'En el equipo solo permite usar el agente de FleetBar: leer las métricas y cerrar procesos de ese usuario, '
              'sin abrir una terminal. '
              'Para retirar el acceso, borra de ~/.ssh/authorized_keys la línea que termina en FleetBar.',
              style: TextStyle(fontSize: 13, height: 1.4, color: Palette.of(context).secondary),
            ),
          ],
        ),
      ),
    );
  }
}
