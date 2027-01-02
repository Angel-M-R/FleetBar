import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/fleet.dart';
import '../core/format.dart';
import '../core/levels.dart';
import '../core/readings.dart';
import 'host_screen.dart';
import 'key_screen.dart';
import 'machine_screen.dart';
import 'scan_screen.dart';
import 'theme.dart';
import 'trend.dart';
import 'widgets.dart';

void open(BuildContext context, Widget screen) =>
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => screen));

class FleetScreen extends StatelessWidget {
  const FleetScreen({super.key, required this.fleet});
  final Fleet fleet;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: fleet,
    builder: (context, _) {
      final machines = fleet.machines;
      return Scaffold(
        appBar: AppBar(
          centerTitle: false,
          title: Text.rich(
            TextSpan(
              text: 'FleetBar',
              style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
              children: [
                if (machines.isNotEmpty)
                  TextSpan(
                    text: fleet.online == 0 && machines.any((machine) => machine.loading)
                        ? '   Actualizando…'
                        : '   ${fleet.online} de ${machines.length} en línea',
                    style: reading(13, weight: FontWeight.w500, color: Palette.of(context).secondary),
                  ),
              ],
            ),
          ),
          actions: [
            IconButton(
              icon: const Icon(Icons.key_outlined),
              tooltip: 'Clave de este móvil',
              onPressed: () => open(context, KeyScreen(phoneKey: fleet.key)),
            ),
            PopupMenuButton<Widget>(
              icon: const Icon(Icons.add),
              tooltip: 'Añadir equipo',
              onSelected: (screen) => open(context, screen),
              itemBuilder: (_) => [
                PopupMenuItem(
                  value: ScanScreen(fleet: fleet),
                  child: const Text('Escanear desde el Mac'),
                ),
                PopupMenuItem(
                  value: HostScreen(fleet: fleet),
                  child: const Text('Añadir a mano'),
                ),
              ],
            ),
          ],
        ),
        body: SafeArea(
          bottom: false,
          child: machines.isEmpty
              ? _Welcome(fleet: fleet)
              : RefreshIndicator(
                  onRefresh: fleet.refresh,
                  // Long press to drag. Screen readers get their own actions to move a row.
                  child: ReorderableListView.builder(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: listPadding(context),
                    itemCount: machines.length,
                    onReorderItem: fleet.move,
                    onReorderStart: (_) => HapticFeedback.mediumImpact(),
                    itemBuilder: (context, index) {
                      final machine = machines[index];
                      return Material(
                        key: ValueKey(machine.host.id),
                        color: Palette.of(context).surface,
                        borderRadius: BorderRadius.vertical(
                          top: Radius.circular(index == 0 ? 16 : 0),
                          bottom: Radius.circular(index == machines.length - 1 ? 16 : 0),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (index > 0) const Divider(indent: 16, endIndent: 16),
                            _MachineRow(
                              machine: machine,
                              onTap: () => open(context, MachineScreen(fleet: fleet, machine: machine)),
                            ),
                          ],
                        ),
                      );
                    },
                    footer: fleet.updatedAt == null && machines.length < 2
                        ? null
                        : Padding(
                            padding: const EdgeInsets.fromLTRB(4, 10, 4, 0),
                            child: Text(
                              [
                                if (fleet.updatedAt case final date?) 'Actualizado ${elapsed(date, readClock())}',
                                if (machines.length > 1) 'Mantén pulsado un equipo para cambiar el orden.',
                              ].join('\n'),
                              style: reading(12, weight: FontWeight.w400, color: Palette.of(context).secondary),
                            ),
                          ),
                  ),
                ),
        ),
      );
    },
  );
}

class _Welcome extends StatelessWidget {
  const _Welcome({required this.fleet});
  final Fleet fleet;

  @override
  Widget build(BuildContext context) => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(32),
      child: Column(
        children: [
          Icon(Icons.monitor_heart_outlined, size: 56, color: Palette.of(context).cpu),
          const SizedBox(height: 16),
          const Text(
            'Tus equipos, en el móvil',
            style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 8),
          Text(
            'FleetBar se conecta por SSH a cada equipo, sin cuentas ni servidores intermedios. '
            'Necesitan tener instalado el agente de FleetBar.',
            style: TextStyle(color: Palette.of(context).secondary, height: 1.4),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 24),
          FilledButton.icon(
            icon: const Icon(Icons.qr_code_scanner, size: 20),
            onPressed: () => open(context, ScanScreen(fleet: fleet)),
            label: const Text('Escanear desde el Mac'),
          ),
          const SizedBox(height: 4),
          TextButton(
            onPressed: () => open(context, HostScreen(fleet: fleet)),
            child: const Text('Añadir a mano'),
          ),
        ],
      ),
    ),
  );
}

class _MachineRow extends StatelessWidget {
  const _MachineRow({required this.machine, required this.onTap});
  final Machine machine;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = Palette.of(context);
    final sample = machine.lastSample;
    final error = machine.error;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                StatusMark(machine),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    machine.host.name,
                    style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (sample != null)
                  SizedBox(
                    width: 72,
                    height: 22,
                    child: Trend(
                      samples: machine.history.samples,
                      value: (sample) => sample.cpu?.used,
                      color: palette.cpu,
                      style: TrendStyle.sparkline,
                    ),
                  ),
                Icon(Icons.chevron_right, size: 20, color: palette.secondary),
              ],
            ),
            Padding(
              padding: const EdgeInsets.only(left: 22, top: 8, right: 4),
              child: sample == null
                  ? Text(
                      error?.message ?? machine.condition.label,
                      style: TextStyle(fontSize: 13, color: palette.secondary),
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (error != null)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 6),
                            child: Text(
                              '${error.message} Última lectura ${elapsed(sample.time, readClock())}.',
                              style: TextStyle(fontSize: 13, color: palette.secondary),
                            ),
                          ),
                        _Summary(sample: sample),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Summary extends StatelessWidget {
  const _Summary({required this.sample});
  final Sample sample;

  @override
  Widget build(BuildContext context) {
    final palette = Palette.of(context);
    final heat = ReadingLevel.temperature(sample.cpu?.temperature);
    final usage = ReadingLevel.utilization(sample.disk?.percent);
    final space = ReadingLevel.freeSpace(sample.freeGiB);
    final network = sample.network;
    final lost = (network?.lossPercent ?? 0) > 0;

    final cpu = Meter(label: 'CPU', value: sample.cpu?.used, color: palette.cpu);
    final ram = Meter(label: 'RAM', value: sample.memory?.used, color: palette.ram);

    Widget item(IconData? icon, Color iconColor, String text, Color color) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (icon != null) ...[Icon(icon, size: 15, color: iconColor), const SizedBox(width: 3)],
        Flexible(
          child: Text(
            text,
            style: reading(13, weight: FontWeight.w500, color: color),
          ),
        ),
      ],
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (MediaQuery.textScalerOf(context).scale(10) > 14) ...[
          cpu,
          const SizedBox(height: 4),
          ram,
        ] else
          Row(
            children: [
              Expanded(child: cpu),
              const SizedBox(width: 18),
              Expanded(child: ram),
            ],
          ),
        const SizedBox(height: 8),
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          spacing: 12,
          runSpacing: 4,
          children: [
            item(
              Icons.thermostat,
              palette.text(heat, palette.secondary),
              degrees(sample.cpu?.temperature),
              palette.text(heat, palette.secondary),
            ),
            Wrap(
              spacing: 8,
              children: [
                if (sample.disk case final disk?)
                  item(
                    Icons.storage,
                    palette.text(usage, palette.secondary),
                    '${diskPercent(disk)} en uso',
                    palette.text(usage, palette.secondary),
                  ),
                item(null, palette.secondary, freeSpace(sample.freeGiB), palette.text(space, palette.secondary)),
              ],
            ),
          ],
        ),
        if (network != null) ...[
          const SizedBox(height: 6),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            spacing: 12,
            runSpacing: 4,
            children: [
              item(Icons.arrow_downward, palette.download, rate(network.download), palette.primary),
              item(Icons.arrow_upward, palette.upload, rate(network.upload), palette.primary),
              if (network.latencyMs != null)
                item(null, palette.secondary, 'Ping ${latency(network.latencyMs)}', palette.secondary),
              if (lost)
                item(
                  null,
                  palette.secondary,
                  'Pérd. ${loss(network.lossPercent)}',
                  palette.text(network.lossPercent == 100 ? ReadingLevel.critical : ReadingLevel.high),
                ),
            ],
          ),
        ],
      ],
    );
  }
}
