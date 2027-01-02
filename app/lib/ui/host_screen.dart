import 'package:flutter/material.dart';

import '../core/fleet.dart';
import '../core/host.dart';
import '../core/session.dart';
import '../core/ssh.dart';
import 'machine_screen.dart';
import 'theme.dart';

/// Replaced in widget tests, which have no network.
Future<String> Function(Host) fingerprintReader = readFingerprint;

/// Asks the user to compare the identity before it is trusted. Returns the
/// saved machine, or null if the host did not answer or was not confirmed.
Future<Machine?> verifyAndSave(BuildContext context, Fleet fleet, Host host, {bool changed = false}) async {
  final messenger = ScaffoldMessenger.of(context);
  final String fingerprint;
  try {
    fingerprint = await fingerprintReader(host);
  } on AgentError catch (error) {
    if (context.mounted) messenger.showSnackBar(SnackBar(content: Text(error.message)));
    return null;
  }
  if (!context.mounted) return null;
  final trusted = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      scrollable: true,
      title: Text(changed ? 'La identidad ha cambiado' : '¿Es tu equipo?'),
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            changed
                ? 'Puede deberse a una reinstalación o a que otro equipo esté respondiendo en su lugar. '
                      'Acepta solo si sabes por qué ha cambiado.'
                : '${host.address} se identifica con esta huella. Compárala antes de continuar.',
          ),
          const SizedBox(height: 12),
          SelectableText(fingerprint, style: code.copyWith(fontSize: 14, fontWeight: FontWeight.w600)),
          const SizedBox(height: 12),
          Text('Para verla en ese equipo:', style: TextStyle(color: Palette.of(context).secondary)),
          const SelectableText('for f in /etc/ssh/ssh_host_*_key.pub; do ssh-keygen -lf "\$f"; done', style: code),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancelar')),
        FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Coincide')),
      ],
    ),
  );
  return trusted == true ? fleet.save(host.trusting(fingerprint)) : null;
}

class HostScreen extends StatefulWidget {
  const HostScreen({super.key, required this.fleet, this.host});
  final Fleet fleet;

  /// Null when adding a new one.
  final Host? host;

  @override
  State<HostScreen> createState() => _HostScreenState();
}

class _HostScreenState extends State<HostScreen> {
  final _form = GlobalKey<FormState>();
  late final _address = TextEditingController(text: widget.host?.address);
  late final _user = TextEditingController(text: widget.host?.user);
  late final _port = TextEditingController(text: '${widget.host?.port ?? 22}');
  late final _name = TextEditingController(text: widget.host?.name);
  bool _busy = false;

  @override
  void dispose() {
    for (final field in [_address, _user, _port, _name]) {
      field.dispose();
    }
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy || !_form.currentState!.validate()) return;
    final navigator = Navigator.of(context);
    final address = _address.text.trim();
    final name = _name.text.trim();
    final previous = widget.host;
    final host = Host(
      id: previous?.id,
      name: name.isEmpty ? address : name,
      address: address,
      port: int.parse(_port.text),
      user: _user.text.trim(),
    );
    setState(() => _busy = true);
    final trusted = previous?.fingerprint;
    // Another address or port is another identity.
    final machine = trusted != null && previous!.sameDestination(host)
        ? await widget.fleet.save(host.trusting(trusted))
        : await verifyAndSave(context, widget.fleet, host);
    if (!mounted) return;
    setState(() => _busy = false);
    if (machine == null) return;
    if (previous != null) return navigator.pop();
    await navigator.pushReplacement(
      MaterialPageRoute<void>(
        builder: (_) => MachineScreen(fleet: widget.fleet, machine: machine),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(widget.host == null ? 'Añadir equipo' : 'Editar equipo')),
    body: SafeArea(
      child: Form(
        key: _form,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            _field(
              _address,
              'Dirección',
              hint: 'nas.local, 192.168.1.20 o un nombre de Tailscale',
              keyboard: TextInputType.url,
              validator: (text) =>
                  Host.validAddress(text) ? null : 'Escribe una dirección IP o un nombre, sin usuario.',
            ),
            _field(
              _user,
              'Usuario SSH',
              validator: (text) => Host.validUser(text) ? null : 'Escribe el usuario que tiene el agente instalado.',
            ),
            _field(
              _port,
              'Puerto',
              keyboard: TextInputType.number,
              validator: (text) {
                final port = int.tryParse(text);
                return port != null && port > 0 && port < 65536 ? null : 'Entre 1 y 65535.';
              },
            ),
            _field(_name, 'Nombre en FleetBar (opcional)', validator: (_) => null, maxLength: 64),
            const SizedBox(height: 8),
            FilledButton(
              onPressed: _busy ? null : _submit,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(_busy ? 'Conectando…' : 'Continuar'),
              ),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _field(
    TextEditingController controller,
    String label, {
    String? hint,
    int? maxLength,
    TextInputType? keyboard,
    required String? Function(String) validator,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 14),
    child: TextFormField(
      controller: controller,
      decoration: InputDecoration(labelText: label, hintText: hint, errorMaxLines: 3, counterText: ''),
      maxLength: maxLength,
      keyboardType: keyboard,
      autocorrect: false,
      enableSuggestions: false,
      textInputAction: TextInputAction.next,
      validator: (text) => validator((text ?? '').trim()),
    ),
  );
}
