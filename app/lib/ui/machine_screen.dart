import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';

import '../core/fleet.dart';
import '../core/format.dart';
import '../core/levels.dart';
import '../core/readings.dart';
import '../core/session.dart';
import 'fleet_screen.dart';
import 'host_screen.dart';
import 'key_screen.dart';
import 'theme.dart';
import 'trend.dart';
import 'widgets.dart';

const _guide = 'https://github.com/Angel-M-R/FleetBar/blob/main/README.es.md#añadir-otro-equipo';

class MachineScreen extends StatelessWidget {
  const MachineScreen({super.key, required this.fleet, required this.machine});
  final Fleet fleet;
  final Machine machine;

  Future<void> _remove(BuildContext context) async {
    final navigator = Navigator.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('¿Quitar ${machine.host.name}?'),
        content: const Text('Desaparece de esta lista. El agente y la clave autorizada siguen en el equipo.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancelar')),
          TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Quitar')),
        ],
      ),
    );
    if (confirmed != true) return;
    navigator.pop();
    await fleet.remove(machine);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: fleet,
    builder: (context, _) {
      final sample = machine.lastSample;
      final live = machine.condition == Condition.live;
      return DefaultTabController(
        length: 2,
        child: Scaffold(
          appBar: AppBar(
            centerTitle: false,
            titleSpacing: 0,
            title: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        machine.host.name,
                        style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(width: 8),
                    StatusMark(machine),
                  ],
                ),
                Text(
                  sample == null || live
                      ? [if (sample != null) sample.system, machine.host.address].join(' · ')
                      : 'Última lectura ${elapsed(sample.time, readClock())}',
                  style: TextStyle(fontSize: 12, color: Palette.of(context).secondary),
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
            actions: [
              PopupMenuButton<VoidCallback>(
                tooltip: 'Opciones',
                onSelected: (action) => action(),
                itemBuilder: (_) => [
                  PopupMenuItem(
                    value: () => open(context, HostScreen(fleet: fleet, host: machine.host)),
                    child: const Text('Editar'),
                  ),
                  PopupMenuItem(value: () => _remove(context), child: const Text('Quitar')),
                ],
              ),
            ],
            bottom: sample == null
                ? null
                : const TabBar(
                    tabs: [
                      Tab(text: 'Resumen'),
                      Tab(text: 'Procesos'),
                    ],
                  ),
          ),
          body: SafeArea(
            bottom: false,
            child: sample == null
                ? _Offline(fleet: fleet, machine: machine)
                : TabBarView(
                    children: [
                      _Overview(fleet: fleet, machine: machine, sample: sample),
                      // An old list could end the wrong process.
                      if (live)
                        _Processes(fleet: fleet, machine: machine, supported: sample.hasProcesses)
                      else
                        _Offline(fleet: fleet, machine: machine),
                    ],
                  ),
          ),
        ),
      );
    },
  );
}

/// What the person can do about the current error.
(String, VoidCallback)? _remedy(BuildContext context, Fleet fleet, Machine machine) {
  final error = machine.error;
  return switch (error) {
    null => null,
    AgentError.unauthorized => (
      'Autorizar este móvil',
      () => open(context, KeyScreen(phoneKey: fleet.key, host: machine.host)),
    ),
    AgentError.identityChanged || AgentError.unverified => (
      'Revisar identidad',
      () => verifyAndSave(context, fleet, machine.host, changed: error == AgentError.identityChanged),
    ),
    AgentError.setup => (
      'Enviar la guía a tu ordenador',
      () => SharePlus.instance.share(ShareParams(text: _guide, sharePositionOrigin: shareOrigin(context))),
    ),
    _ => null,
  };
}

/// Explains a failed connection above the last readings.
class _Notice extends StatelessWidget {
  const _Notice({required this.fleet, required this.machine, required this.error});
  final Fleet fleet;
  final Machine machine;
  final AgentError error;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Panel(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(machine.condition.label, style: reading(15)),
              const SizedBox(height: 4),
              Text(error.message, style: TextStyle(color: Palette.of(context).secondary, height: 1.4)),
              const SizedBox(height: 4),
              Wrap(
                spacing: 8,
                children: [
                  if (_remedy(context, fleet, machine) case (final label, final onPressed))
                    FilledButton(onPressed: onPressed, child: Text(label)),
                  TextButton(onPressed: fleet.refresh, child: const Text('Reintentar')),
                ],
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

class _Offline extends StatelessWidget {
  const _Offline({required this.fleet, required this.machine});
  final Fleet fleet;
  final Machine machine;

  @override
  Widget build(BuildContext context) {
    final error = machine.error;
    final seen = machine.lastSeen;
    final action = _remedy(context, fleet, machine);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(32),
        child: Column(
          children: [
            if (machine.loading || machine.condition == Condition.connecting)
              const CircularProgressIndicator()
            else
              Icon(error == null ? Icons.schedule : Icons.cloud_off, size: 44, color: Palette.of(context).secondary),
            const SizedBox(height: 16),
            Text(machine.condition.label, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
            if (error != null) ...[
              const SizedBox(height: 6),
              Text(
                error.message,
                textAlign: TextAlign.center,
                style: TextStyle(color: Palette.of(context).secondary, height: 1.4),
              ),
            ],
            if (seen != null) ...[
              const SizedBox(height: 6),
              Text(
                'Última lectura ${elapsed(seen, readClock())}',
                style: TextStyle(color: Palette.of(context).secondary),
              ),
            ],
            const SizedBox(height: 20),
            if (action case (final label, final onPressed)) FilledButton(onPressed: onPressed, child: Text(label)),
            if (error != null) TextButton(onPressed: fleet.refresh, child: const Text('Reintentar')),
          ],
        ),
      ),
    );
  }
}

class _Overview extends StatefulWidget {
  const _Overview({required this.fleet, required this.machine, required this.sample});
  final Fleet fleet;
  final Machine machine;
  final Sample sample;

  @override
  State<_Overview> createState() => _OverviewState();
}

class _OverviewState extends State<_Overview> {
  // Keep the sections open after a visit to the process list. The page itself
  // goes away, so it does not read the disks meanwhile.
  static const _open = 'open sections';
  bool _processors = false;
  bool _disks = false;

  @override
  void initState() {
    super.initState();
    if (PageStorage.of(context).readState(context, identifier: _open) case (final bool processors, final bool disks)) {
      _processors = processors;
      _disks = disks;
    }
  }

  void _toggle({bool processors = false, bool disks = false}) {
    setState(() {
      _processors ^= processors;
      _disks ^= disks;
    });
    PageStorage.of(context).writeState(context, (_processors, _disks), identifier: _open);
  }

  @override
  Widget build(BuildContext context) {
    final palette = Palette.of(context);
    final sample = widget.sample;
    final samples = widget.machine.history.samples;
    final cpu = sample.cpu;
    final memory = sample.memory;
    return ListView(
      key: const PageStorageKey('overview'),
      padding: listPadding(context),
      children: [
        if (widget.machine.error case final error?) _Notice(fleet: widget.fleet, machine: widget.machine, error: error),
        Panel(
          children: [
            _Section(
              title: 'CPU',
              caption: cpu == null
                  ? 'Sin lectura'
                  : '${cpu.cores == 1 ? '1 procesador lógico' : '${cpu.cores} procesadores lógicos'}'
                        '${cpu.load == null ? '' : ' · carga 1 min ${number(cpu.load!, digits: 2)}'}',
              value: LevelReading(text: percent(cpu?.used), level: ReadingLevel.utilization(cpu?.used)),
              expanded: cpu?.logical == null ? null : _processors,
              onTap: () => _toggle(processors: true),
              children: [
                SizedBox(
                  height: 56,
                  child: Trend(samples: samples, value: (s) => s.cpu?.used, color: palette.cpu),
                ),
                if (_processors && cpu?.logical != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: LogicalCpus(values: cpu!.logical!, samples: samples),
                  ),
              ],
            ),
            _Section(
              title: 'Memoria',
              caption: memory == null
                  ? 'Sin lectura'
                  : '${space(memory.availableGiB)} disponibles de ${space(memory.totalGiB)}',
              value: LevelReading(text: percent(memory?.used), level: ReadingLevel.utilization(memory?.used)),
              children: [
                SizedBox(
                  height: 56,
                  child: Trend(samples: samples, value: (s) => s.memory?.used, color: palette.ram),
                ),
              ],
            ),
            _Section(
              title: 'Temperatura de CPU',
              caption: cpu?.temperature == null ? 'Sensor no disponible' : 'Máxima entre los sensores',
              value: LevelReading(text: degrees(cpu?.temperature), level: ReadingLevel.temperature(cpu?.temperature)),
              children: [
                if (cpu?.temperature != null)
                  SizedBox(
                    height: 56,
                    child: Trend(
                      samples: samples,
                      value: (s) => s.cpu?.temperature,
                      color: palette.temperature,
                      level: ReadingLevel.temperature,
                      format: degrees,
                      ceiling: 130,
                    ),
                  ),
              ],
            ),
            _DiskPanel(
              fleet: widget.fleet,
              machine: widget.machine,
              sample: sample,
              expanded: _disks,
              onTap: () => _toggle(disks: true),
            ),
            if (sample.network case final network?) _Traffic(network: network, samples: samples),
          ],
        ),
      ],
    );
  }
}

class _Chevron extends StatelessWidget {
  const _Chevron(this.expanded);
  final bool expanded;

  @override
  Widget build(BuildContext context) =>
      Icon(expanded ? Icons.expand_more : Icons.chevron_right, size: 20, color: Palette.of(context).secondary);
}

class _Section extends StatelessWidget {
  const _Section({
    required this.title,
    required this.caption,
    required this.value,
    required this.children,
    this.expanded,
    this.onTap,
  });
  final String title;
  final String caption;
  final Widget value;
  final List<Widget> children;

  /// Null when there is nothing else to show.
  final bool? expanded;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Semantics(
        expanded: expanded,
        button: expanded != null,
        child: InkWell(
          onTap: expanded == null ? null : onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Row(
                        children: [
                          Flexible(child: Text(title, style: reading(15))),
                          if (expanded != null) _Chevron(expanded!),
                        ],
                      ),
                    ),
                    Flexible(
                      child: Align(alignment: Alignment.centerRight, heightFactor: 1, child: value),
                    ),
                  ],
                ),
                Text(caption, style: TextStyle(fontSize: 12, color: Palette.of(context).secondary)),
              ],
            ),
          ),
        ),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
      ),
    ],
  );
}

class _DiskPanel extends StatelessWidget {
  const _DiskPanel({
    required this.fleet,
    required this.machine,
    required this.sample,
    required this.expanded,
    required this.onTap,
  });
  final Fleet fleet;
  final Machine machine;
  final Sample sample;
  final bool expanded;
  final VoidCallback onTap;

  // The volumes are read on demand, so they need a connection.
  bool get _available => sample.hasDisks && machine.condition == Condition.live;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Semantics(
        button: _available,
        expanded: _available ? expanded : null,
        child: InkWell(
          onTap: _available ? onTap : null,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: DiskDetail(
              title: 'Disco',
              free: sample.freeGiB,
              usage: sample.disk,
              trailing: _available ? _Chevron(expanded) : null,
            ),
          ),
        ),
      ),
      if (expanded && _available)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Polling<DiskInventory>(
            every: const Duration(seconds: 15),
            load: () => fleet.disks(machine),
            cancel: () => fleet.cancelDisks(machine),
            builder: (context, state) => switch (state) {
              PollingState(:final data?) => _Volumes(data),
              PollingState(error: _?) => Row(
                children: [
                  const Expanded(child: Text('No se pudieron leer los discos.')),
                  TextButton(onPressed: state.reload, child: const Text('Reintentar')),
                ],
              ),
              _ => const LinearProgressIndicator(),
            },
          ),
        ),
    ],
  );
}

class _Volumes extends StatelessWidget {
  const _Volumes(this.inventory);
  final DiskInventory inventory;

  @override
  Widget build(BuildContext context) {
    final secondary = TextStyle(fontSize: 13, color: Palette.of(context).secondary);
    final volumes = inventory.volumes.length;
    final disks = inventory.diskCount;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          [
            if (disks != null && disks > 0) disks == 1 ? '1 disco' : '$disks discos',
            if (volumes > 0) volumes == 1 ? '1 volumen' : '$volumes volúmenes',
            if (volumes == 0 && inventory.unmounted.isEmpty) 'No se encontraron discos locales.',
          ].join(' · '),
          style: secondary,
        ),
        for (final volume in inventory.volumes) ...[
          const Divider(height: 24),
          DiskDetail(
            title: volume.name == '/' ? 'Sistema (/)' : volume.name,
            subtitle: [if (volume.primary) 'Principal', ?volume.disk].join(' · '),
            free: volume.freeGiB,
            usage: volume.usage,
          ),
        ],
        for (final unit in inventory.unmounted) ...[
          const Divider(height: 24),
          Row(
            children: [
              Expanded(child: Text(unit.disk, style: reading(15))),
              Expanded(
                child: Text('${space(unit.totalGiB)} · Sin montar', style: secondary, textAlign: TextAlign.end),
              ),
            ],
          ),
        ],
        if (inventory.partial)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text('No se pudieron mostrar todas las unidades.', style: secondary),
          ),
      ],
    );
  }
}

class _Traffic extends StatelessWidget {
  const _Traffic({required this.network, required this.samples});
  final Network network;
  final List<Sample> samples;

  @override
  Widget build(BuildContext context) {
    final palette = Palette.of(context);
    // Both directions share a scale so their heights can be compared.
    var ceiling = 1.0;
    for (final Sample(:network) in samples) {
      for (final value in [network?.download, network?.upload]) {
        if (value != null && value > ceiling) ceiling = value;
      }
    }
    Widget direction(String title, double? value, Color color, double? Function(Sample) read) => Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: TextStyle(fontSize: 13, color: palette.secondary)),
          Text(rate(value), style: reading(15)),
          const SizedBox(height: 6),
          SizedBox(
            height: 44,
            child: Trend(
              samples: samples,
              value: read,
              color: color,
              level: (_) => ReadingLevel.normal,
              format: rate,
              ceiling: ceiling,
            ),
          ),
        ],
      ),
    );
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        children: [
          Row(
            children: [
              direction('↓ Bajada', network.download, palette.download, (s) => s.network?.download),
              const SizedBox(width: 18),
              direction('↑ Subida', network.upload, palette.upload, (s) => s.network?.upload),
            ],
          ),
          if (network.latencyMs != null || network.lossPercent != null) ...[
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                spacing: 18,
                children: [
                  Text('Ping ${latency(network.latencyMs)}', style: reading(13, weight: FontWeight.w500)),
                  Text(
                    'Pérdida de paquetes ${loss(network.lossPercent)}',
                    style: reading(
                      13,
                      weight: FontWeight.w500,
                      color: (network.lossPercent ?? 0) > 0 ? palette.text(ReadingLevel.high) : null,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _Processes extends StatefulWidget {
  const _Processes({required this.fleet, required this.machine, required this.supported});
  final Fleet fleet;
  final Machine machine;
  final bool supported;

  @override
  State<_Processes> createState() => _ProcessesState();
}

class _ProcessesState extends State<_Processes> {
  bool _byMemory = false;
  bool _ending = false;

  Future<void> _end(ProcessReading process, PollingState<ProcessLists> list) async {
    final messenger = ScaffoldMessenger.of(context);
    final force = process.endRequested;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(force ? '¿Forzar el cierre de ${process.name}?' : '¿Cerrar ${process.name}?'),
        content: Text(
          force
              ? 'PID ${process.pid} en ${widget.machine.host.name}. Sigue abierto después de pedirle que termine. '
                    'Se cerrará de inmediato, sin guardar nada.'
              : 'PID ${process.pid} en ${widget.machine.host.name}. Se le pedirá que termine. '
                    'Puedes perder los cambios sin guardar.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancelar')),
          TextButton(
            style: TextButton.styleFrom(foregroundColor: Palette.of(context).text(ReadingLevel.critical)),
            onPressed: () => Navigator.pop(context, true),
            child: Text(force ? 'Forzar cierre' : 'Cerrar proceso'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _ending = true);
    String outcome;
    try {
      await widget.fleet.endProcess(widget.machine, process);
      outcome = force ? 'Se ha forzado el cierre de ${process.name}.' : 'Se ha pedido a ${process.name} que termine.';
    } on AgentError catch (error) {
      outcome = switch (error) {
        AgentError.processChanged || AgentError.processProtected => error.message,
        _ => 'No se pudo confirmar el cierre. Comprueba la lista.',
      };
    }
    if (!mounted) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(outcome)));
    // Give it a moment to quit, then show what is left. Until then the list is
    // stale and must not accept another request.
    await Future<void>.delayed(const Duration(milliseconds: 600));
    if (list.mounted) {
      list.paused = false;
      await list.reload();
    }
    if (mounted) setState(() => _ending = false);
  }

  @override
  Widget build(BuildContext context) {
    final palette = Palette.of(context);
    final secondary = TextStyle(fontSize: 12, color: palette.secondary);
    if (!widget.supported) {
      return const Center(child: Text('Este equipo no admite la consulta de procesos.'));
    }
    return Polling<ProcessLists>(
      every: const Duration(seconds: 5),
      load: () => widget.fleet.processes(widget.machine),
      builder: (context, state) {
        final lists = state.data;
        if (lists == null) {
          return Center(
            child: state.error == null
                ? const CircularProgressIndicator()
                : const Text('No se pudieron consultar los procesos.'),
          );
        }
        final closable = [...lists.byCpu, ...lists.byMemory].any((process) => process.token != null);
        return ListView(
          padding: listPadding(context),
          children: [
            Row(
              children: [
                Expanded(
                  child: SegmentedButton<bool>(
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment(value: false, label: Text('CPU')),
                      ButtonSegment(value: true, label: Text('RAM')),
                    ],
                    selected: {_byMemory},
                    onSelectionChanged: (value) => setState(() => _byMemory = value.single),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton(
                  icon: Icon(state.paused ? Icons.play_arrow : Icons.pause),
                  tooltip: state.paused ? 'Reanudar' : 'Pausar',
                  onPressed: state.togglePause,
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 8, 4, 10),
              child: Text('${state.paused ? 'En pausa' : 'Actualizado'} · ${clock(lists.time)}', style: secondary),
            ),
            Panel(
              children: [
                for (final process in _byMemory ? lists.byMemory : lists.byCpu)
                  Padding(
                    padding: EdgeInsets.fromLTRB(16, 10, closable ? 4 : 16, 10),
                    child: Row(
                      children: [
                        Expanded(
                          flex: 3,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(process.name, style: reading(15), overflow: TextOverflow.ellipsis),
                              Text('PID ${process.pid}', style: secondary),
                            ],
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          flex: 2,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Text(
                                _byMemory ? processMemory(process.bytes) : processCpu(process.cpu),
                                style: reading(15, color: _byMemory ? palette.ram : palette.cpu),
                                textAlign: TextAlign.end,
                              ),
                              Text(
                                _byMemory ? 'CPU ${processCpu(process.cpu)}' : 'RAM ${processMemory(process.bytes)}',
                                style: secondary.copyWith(fontFeatures: digits),
                                textAlign: TextAlign.end,
                              ),
                            ],
                          ),
                        ),
                        if (closable)
                          SizedBox(
                            width: 48,
                            child: process.token == null
                                ? null
                                : IconButton(
                                    icon: Icon(
                                      process.endRequested ? Icons.dangerous : Icons.cancel_outlined,
                                      size: 20,
                                    ),
                                    color: process.endRequested ? palette.text(ReadingLevel.high) : palette.secondary,
                                    tooltip: process.endRequested
                                        ? 'Forzar el cierre de ${process.name}'
                                        : 'Cerrar ${process.name}',
                                    onPressed: _ending ? null : () => _end(process, state),
                                  ),
                          ),
                      ],
                    ),
                  ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 10, 4, 0),
              child: Text(
                '100 % de CPU equivale a un procesador lógico. La RAM indica la memoria residente.',
                style: secondary,
              ),
            ),
          ],
        );
      },
    );
  }
}
