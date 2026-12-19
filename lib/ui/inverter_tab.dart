import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import '../core/backend_service.dart';
import '../core/calc.dart';
import '../core/fleet.dart';
import '../core/store.dart';
import 'inv_widgets.dart';
import 'inverter_health_bar.dart';
import 'inverter_sync_sheet.dart';
import 'om_alerts.dart';
import 'theme.dart';
import 'widgets.dart';

enum _FleetViewMode { grid, table, single }

enum _FleetStatusFilter { all, online, standby, attention }

enum _FleetSort { liveDesc, todayDesc, yieldDesc, capacityDesc, alertsFirst, nameAsc }

/// Employee multi-plant inverter command: All-Plants Grid, Side-by-Side Compare Table, and Single Plant Drilldown.
class InverterTab extends StatefulWidget {
  final AppState state;
  const InverterTab({super.key, required this.state});

  @override
  State<InverterTab> createState() => _InverterTabState();
}

class _InverterTabState extends State<InverterTab> {
  final TextEditingController _searchCtrl = TextEditingController();
  String _query = '';
  _FleetViewMode _viewMode = _FleetViewMode.grid;
  bool _userPickedMode = false;
  _FleetStatusFilter _statusFilter = _FleetStatusFilter.all;
  String _brandFilter = 'all';
  _FleetSort _sort = _FleetSort.liveDesc;
  bool _showCompareChart = false;
  final Set<String> _compareIds = <String>{};
  String? _customerSelectedId;
  String? _selectedHeaderIcon;

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  String _deriveStatus(FleetPlant p) {
    final sn = p.snap;
    if (sn == null) return 'offline';
    final raw = sn.plantStatus.toLowerCase();
    if (raw == 'fault' || raw == 'alarm' || raw == 'error') return 'fault';
    if (raw == 'online' || sn.currentKw > 0.02) return 'online';
    if (raw == 'standby') return 'standby';
    if (sn.loggerStatus.toLowerCase() == 'online' || sn.todayKwh > 0) return 'standby';
    return 'offline';
  }

  int _statusRank(String st) {
    switch (st) {
      case 'fault':
        return 0;
      case 'offline':
        return 1;
      case 'online':
        return 2;
      default:
        return 3;
    }
  }

  double _specificYield(FleetPlant p) {
    final sn = p.snap;
    if (sn == null || sn.ratedKw <= 0) return 0;
    return sn.todayKwh / sn.ratedKw;
  }

  double _loadRatio(FleetPlant p) {
    final sn = p.snap;
    if (sn == null || sn.ratedKw <= 0) return 0;
    return (sn.currentKw / sn.ratedKw).clamp(0.0, 1.0);
  }

  List<FleetPlant> _filterAndSort(List<FleetPlant> plants) {
    final q = _query.trim().toLowerCase();
    final filtered = <FleetPlant>[];
    for (final p in plants) {
      final st = _deriveStatus(p);
      if (_statusFilter == _FleetStatusFilter.online && st != 'online') continue;
      if (_statusFilter == _FleetStatusFilter.standby && st != 'standby') continue;
      if (_statusFilter == _FleetStatusFilter.attention && st != 'fault' && st != 'offline') {
        continue;
      }
      if (_brandFilter != 'all' && p.cfg.brand != _brandFilter) continue;
      if (q.isNotEmpty) {
        final info = p.accountInfo;
        final hay = [
          p.title,
          brandLabel(p.cfg.brand),
          p.cfg.brand,
          p.cfg.stationId,
          p.snap?.serial ?? '',
          p.snap?.model ?? '',
          info?.customerName ?? '',
          info?.city ?? '',
          info?.locationAddress ?? '',
        ].join(' ').toLowerCase();
        if (!hay.contains(q)) continue;
      }
      filtered.add(p);
    }

    filtered.sort((a, b) {
      switch (_sort) {
        case _FleetSort.liveDesc:
          return (b.snap?.currentKw ?? 0).compareTo(a.snap?.currentKw ?? 0);
        case _FleetSort.todayDesc:
          return (b.snap?.todayKwh ?? 0).compareTo(a.snap?.todayKwh ?? 0);
        case _FleetSort.yieldDesc:
          return _specificYield(b).compareTo(_specificYield(a));
        case _FleetSort.capacityDesc:
          return (b.snap?.ratedKw ?? 0).compareTo(a.snap?.ratedKw ?? 0);
        case _FleetSort.alertsFirst:
          return _statusRank(_deriveStatus(a)).compareTo(_statusRank(_deriveStatus(b)));
        case _FleetSort.nameAsc:
          return a.title.toLowerCase().compareTo(b.title.toLowerCase());
      }
    });
    return filtered;
  }

  String _fmtLifetime(double kwh) {
    if (kwh <= 0) return '-';
    if (kwh >= 1000) return '${(kwh / 1000).toStringAsFixed(2)} MWh';
    return '${kwh.toStringAsFixed(0)} kWh';
  }

  List<FleetPlant> _resolvePlants(AppState s) {
    if (s.isEmployee || s.fleet.isNotEmpty) return s.fleet;
    final snap = s.inverterSnap;
    if (snap != null && snap.stations.length > 1) {
      return [
        for (final st in snap.stations)
          () {
            final isCur =
                (s.inverterCfg.stationId.isNotEmpty && s.inverterCfg.stationId == st.id) ||
                (snap.plantName.isNotEmpty && snap.plantName == st.name);
            final stationSnap = isCur
                ? snap
                : InverterSnapshot(
                    brand: snap.brand,
                    authMode: snap.authMode,
                    plantName: st.name.isNotEmpty ? st.name : 'Plant ${st.id}',
                    plantStatus: st.status.isNotEmpty
                        ? st.status
                        : ((st.liveKw ?? 0) > 0.02 ? 'online' : 'standby'),
                    loggerStatus: snap.loggerStatus,
                    currentKw: st.liveKw ?? 0,
                    todayKwh: st.todayKwh ?? 0,
                    totalKwh: st.totalKwh ?? 0,
                    ratedKw: st.capacityKwp ?? 0,
                    syncedAt: snap.syncedAt,
                    serial: st.inverterSerial,
                    stations: snap.stations,
                  );
            return FleetPlant(
              id: st.id.isNotEmpty ? st.id : st.name,
              label: st.name.isNotEmpty ? st.name : 'Plant ${st.id}',
              cfg: InverterConfig(
                authMode: s.inverterCfg.authMode,
                brand: s.inverterCfg.brand,
                username: s.inverterCfg.username,
                apiKey: s.inverterCfg.apiKey,
                stationId: st.id,
                loggerSerial: st.loggerSerial.isNotEmpty ? st.loggerSerial : s.inverterCfg.loggerSerial,
                inverterSerial: st.inverterSerial.isNotEmpty ? st.inverterSerial : s.inverterCfg.inverterSerial,
                customEndpoint: s.inverterCfg.customEndpoint,
              ),
              snap: stationSnap,
              error: isCur ? s.customerSyncError : '',
              checkedMs: s.customerCheckedMs,
            );
          }(),
      ];
    }
    return s.alertPlants;
  }

  void _toggleCompare(String plantId) {
    setState(() {
      if (_compareIds.contains(plantId)) {
        _compareIds.remove(plantId);
      } else {
        _compareIds.add(plantId);
        if (_compareIds.length >= 2) {
          _showCompareChart = true;
        }
      }
    });
  }

  void _inspectPlant(AppState s, FleetPlant p) {
    if (s.isEmployee || s.fleet.isNotEmpty) {
      s.selectPlant(p.id);
    } else {
      _customerSelectedId = p.id;
      final stations = s.inverterSnap?.stations ?? const <StationRef>[];
      final match = stations.where((st) => (st.id.isNotEmpty ? st.id : st.name) == p.id).firstOrNull;
      if (match != null && s.inverterCfg.stationId != match.id) {
        s.switchCustomerStation(match);
      }
    }
    setState(() {
      _viewMode = _FleetViewMode.single;
      _userPickedMode = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.state,
      builder: (context, _) {
        final s = widget.state;
        final plants = _resolvePlants(s);
        final sel = (s.isEmployee || s.fleet.isNotEmpty)
            ? s.activePlant
            : (plants.where((p) => p.id == _customerSelectedId).firstOrNull ??
                plants.where((p) => p.cfg.stationId.isNotEmpty && p.cfg.stationId == s.inverterCfg.stationId).firstOrNull ??
                (plants.isNotEmpty ? plants.first : null));
        final effectiveMode = _userPickedMode
            ? _viewMode
            : (plants.length > 1 ? _FleetViewMode.grid : _FleetViewMode.single);

        final brandSet = <String>{
          for (final b in kInverterBrands) b.$1,
          for (final p in plants) p.cfg.brand,
        };
        final brands = brandSet.toList();
        if (_brandFilter != 'all' && !brands.contains(_brandFilter)) {
          _brandFilter = 'all';
        }

        var cOnline = 0, cStandby = 0, cFault = 0, cOffline = 0;
        for (final p in plants) {
          final st = _deriveStatus(p);
          if (st == 'online') {
            cOnline++;
          } else if (st == 'standby') {
            cStandby++;
          } else if (st == 'fault') {
            cFault++;
          } else {
            cOffline++;
          }
        }
        final visible = _filterAndSort(plants);

        return RefreshIndicator(
          onRefresh: () => s.refreshInverters(force: true),
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: EdgeInsets.fromLTRB(
              16,
              8,
              16,
              (MediaQuery.sizeOf(context).width >= 840 ? 32.0 : 128.0) +
                  MediaQuery.paddingOf(context).bottom,
            ),
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 12, 0, 12),
                child: Row(children: [
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      const Text(
                        'Inverters',
                        style: TextStyle(fontSize: 26, fontWeight: FontWeight.w800),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        plants.isEmpty
                            ? 'Connect a plant to start'
                            : '${plants.length} plant${plants.length == 1 ? '' : 's'} · $cOnline online · $cStandby standby${cFault + cOffline > 0 ? ' · ${cFault + cOffline} attention' : ''}',
                        style: TextStyle(color: C.mute, fontSize: 13),
                      ),
                      if (s.isManagerOrAbove) ...[
                        const SizedBox(height: 4),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.bolt_rounded, size: 13, color: Color(0xFF16A34A)),
                            const SizedBox(width: 4),
                            Flexible(
                              child: Text(
                                s.serverBackgroundSyncAtIst.isNotEmpty
                                    ? 'Background login sync active · Last: ${s.serverBackgroundSyncAtIst}'
                                    : 'Background login sync active — add a new plant once and all Manager+ logins auto-sync it.',
                                style: const TextStyle(
                                  color: Color(0xFF15803D),
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ]),
                  ),
                  Tooltip(
                    message: 'Refresh inverters',
                    child: InkWell(
                      borderRadius: BorderRadius.circular(12),
                      onTap: s.refreshing
                          ? null
                          : () {
                              setState(() => _selectedHeaderIcon = 'refresh');
                              s.refreshInverters(force: true);
                            },
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 180),
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          color: Colors.transparent,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: (s.refreshing || _selectedHeaderIcon == 'refresh')
                                ? C.green
                                : C.line,
                            width: (s.refreshing || _selectedHeaderIcon == 'refresh') ? 2.0 : 1.5,
                          ),
                          boxShadow: (s.refreshing || _selectedHeaderIcon == 'refresh')
                              ? [BoxShadow(color: C.green.withValues(alpha: .28), blurRadius: 8)]
                              : const [],
                        ),
                        child: Center(
                          child: s.refreshing
                              ? SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(strokeWidth: 2.2, color: C.green),
                                )
                              : Icon(
                                  Icons.refresh_rounded,
                                  size: 20,
                                  color: _selectedHeaderIcon == 'refresh' ? C.green : C.text,
                                ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Tooltip(
                    message: 'New inverter connection',
                    child: InkWell(
                      borderRadius: BorderRadius.circular(12),
                      onTap: () async {
                        setState(() => _selectedHeaderIcon = 'add');
                        await showInverterSyncDialog(context, s);
                        if (mounted) setState(() => _selectedHeaderIcon = null);
                      },
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 180),
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          color: Colors.transparent,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: _selectedHeaderIcon == 'add' ? C.sky : C.line,
                            width: _selectedHeaderIcon == 'add' ? 2.0 : 1.5,
                          ),
                          boxShadow: _selectedHeaderIcon == 'add'
                              ? [BoxShadow(color: C.sky.withValues(alpha: .28), blurRadius: 8)]
                              : const [],
                        ),
                        child: Center(
                          child: Icon(
                            Icons.add_rounded,
                            size: 22,
                            color: _selectedHeaderIcon == 'add' ? C.sky : C.text,
                          ),
                        ),
                      ),
                    ),
                  ),
                ]),
              ),
              if (plants.isEmpty)
                _Empty(onAdd: () => showInverterSyncDialog(context, s))
              else ...[
                LiveSyncControlBar(state: s),
                const SizedBox(height: 10),
                _FleetSummary(plants: visible.isEmpty ? plants : visible),
                const SizedBox(height: 8),
                _buildToolbar(
                  plantsCount: plants.length,
                  visibleCount: visible.length,
                  onlineCount: cOnline,
                  standbyCount: cStandby,
                  attentionCount: cFault + cOffline,
                  brands: brands,
                  mode: effectiveMode,
                ),
                const SizedBox(height: 10),
                if (_showCompareChart && visible.length > 1 && effectiveMode != _FleetViewMode.single) ...[
                  _buildCompareChart(visible),
                  const SizedBox(height: 10),
                ],
                if (visible.isEmpty)
                  Panel(
                    child: Column(children: [
                      const Text(
                        'No plants match your filter',
                        style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Clear search or switch status filter back to All.',
                        style: TextStyle(color: C.mute, fontSize: 12.5),
                      ),
                      const SizedBox(height: 10),
                      OutlinedButton(
                        onPressed: () {
                          _searchCtrl.clear();
                          setState(() {
                            _query = '';
                            _statusFilter = _FleetStatusFilter.all;
                            _brandFilter = 'all';
                          });
                        },
                        child: const Text('Reset filters'),
                      ),
                    ]),
                  )
                else if (effectiveMode == _FleetViewMode.grid)
                  _buildMultiPlantGrid(context, s, visible, sel?.id ?? '')
                else if (effectiveMode == _FleetViewMode.table)
                  _buildCompareTable(context, s, visible, sel?.id ?? '')
                else ...[
                  if (plants.length > 1) ...[
                    Row(children: [
                      TextButton.icon(
                        onPressed: () => setState(() {
                          _viewMode = _FleetViewMode.grid;
                          _userPickedMode = true;
                        }),
                        icon: const Icon(Icons.grid_view_rounded, size: 16),
                        label: Text('All ${plants.length} plants grid'),
                      ),
                      const Spacer(),
                      TextButton.icon(
                        onPressed: () => setState(() {
                          _viewMode = _FleetViewMode.table;
                          _userPickedMode = true;
                        }),
                        icon: const Icon(Icons.table_chart_outlined, size: 16),
                        label: const Text('Compare table'),
                      ),
                    ]),
                    _HorizontalPlantSwitcher(
                      plants: visible,
                      selectedId: sel?.id ?? '',
                      deriveStatus: _deriveStatus,
                      onSelect: (p) => _inspectPlant(s, p),
                    ),
                    const SizedBox(height: 10),
                  ],
                  if (sel != null) _PlantDetail(state: s, plant: sel),
                ],
              ],
            ],
          ),
        );
      },
    );
  }

  Widget _buildToolbar({
    required int plantsCount,
    required int visibleCount,
    required int onlineCount,
    required int standbyCount,
    required int attentionCount,
    required List<String> brands,
    required _FleetViewMode mode,
  }) {
    Widget modeBtn(_FleetViewMode m, IconData ic, String lbl) {
      final active = mode == m;
      return Expanded(
        child: InkWell(
          borderRadius: BorderRadius.circular(11),
          onTap: () => setState(() {
            _viewMode = m;
            _userPickedMode = true;
          }),
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 6),
            decoration: BoxDecoration(
              color: active ? C.card : Colors.transparent,
              borderRadius: BorderRadius.circular(11),
              border: active ? Border.all(color: C.line) : null,
            ),
            child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              Icon(ic, size: 15, color: active ? C.sky : C.mute),
              const SizedBox(width: 5),
              Flexible(
                child: Text(
                  lbl,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    color: active ? C.text : C.mute,
                  ),
                ),
              ),
            ]),
          ),
        ),
      );
    }

    Widget filterChip(_FleetStatusFilter f, String label, int count) {
      final active = _statusFilter == f;
      return InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: () => setState(() => _statusFilter = f),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: active ? C.blue : C.card,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: active ? C.blue : C.line),
          ),
          child: Text(
            '$label ($count)',
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
              color: active ? Colors.white : C.mute,
            ),
          ),
        ),
      );
    }

    return Panel(
      radius: 18,
      padding: const EdgeInsets.all(12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        // 3-Mode View Switcher: All Grid | Compare | Single
        Container(
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(
            color: C.chip,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Row(children: [
            modeBtn(_FleetViewMode.grid, Icons.grid_view_rounded, 'All Grid'),
            modeBtn(_FleetViewMode.table, Icons.table_rows_outlined, 'Compare'),
            modeBtn(_FleetViewMode.single, Icons.tune_rounded, 'Single'),
          ]),
        ),
        const SizedBox(height: 10),
        // Search Input
        TextField(
          controller: _searchCtrl,
          onChanged: (v) => setState(() => _query = v),
          style: const TextStyle(fontSize: 13),
          decoration: InputDecoration(
            isDense: true,
            hintText: 'Search plant, customer, city, brand, serial...',
            hintStyle: TextStyle(color: C.mute, fontSize: 12.5),
            prefixIcon: Icon(Icons.search, size: 18, color: C.mute),
            suffixIcon: _query.isNotEmpty
                ? IconButton(
                    icon: Icon(Icons.close, size: 16, color: C.mute),
                    onPressed: () {
                      _searchCtrl.clear();
                      setState(() => _query = '');
                    },
                  )
                : null,
            filled: true,
            fillColor: C.card,
            contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(color: C.line),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(color: C.line),
            ),
          ),
        ),
        const SizedBox(height: 10),
        // Status Filter Chips + Compare Chart Toggle
        Wrap(spacing: 6, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
          filterChip(_FleetStatusFilter.all, 'All', plantsCount),
          filterChip(_FleetStatusFilter.online, 'Online', onlineCount),
          filterChip(_FleetStatusFilter.standby, 'Standby', standbyCount),
          filterChip(_FleetStatusFilter.attention, 'Offline/Fault', attentionCount),
          if (visibleCount > 1 && mode != _FleetViewMode.single)
            InkWell(
              borderRadius: BorderRadius.circular(10),
              onTap: () => setState(() => _showCompareChart = !_showCompareChart),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: _showCompareChart ? C.chipBlue : C.card,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: _showCompareChart ? C.sky : C.line),
                ),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(Icons.bar_chart_rounded, size: 14, color: _showCompareChart ? C.sky : C.mute),
                  const SizedBox(width: 4),
                  Text(
                    _compareIds.isNotEmpty ? 'Chart (${_compareIds.length})' : 'Compare Chart',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: _showCompareChart ? C.sky : C.mute,
                    ),
                  ),
                ]),
              ),
            ),
        ]),
        const SizedBox(height: 10),
        // Brand & Sort Row (Always visible for SolisCloud & Polycab)
        Row(children: [
          Expanded(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              decoration: BoxDecoration(
                color: C.card,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: C.line),
              ),
              child: DropdownButtonHideUnderline(
                child: DropdownButton<String>(
                  isExpanded: true,
                  value: _brandFilter,
                  dropdownColor: C.card2,
                  style: TextStyle(color: C.text, fontSize: 12, fontWeight: FontWeight.w700),
                  items: [
                    DropdownMenuItem(value: 'all', child: Text('All brands (${brands.length})')),
                    for (final b in brands)
                      DropdownMenuItem(value: b, child: Text(brandLabel(b))),
                  ],
                  onChanged: (v) {
                    if (v != null) setState(() => _brandFilter = v);
                  },
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              decoration: BoxDecoration(
                color: C.card,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: C.line),
              ),
              child: DropdownButtonHideUnderline(
                child: DropdownButton<_FleetSort>(
                  isExpanded: true,
                  value: _sort,
                  dropdownColor: C.card2,
                  style: TextStyle(color: C.text, fontSize: 12, fontWeight: FontWeight.w700),
                  items: const [
                    DropdownMenuItem(value: _FleetSort.liveDesc, child: Text('Sort: Live kW')),
                    DropdownMenuItem(value: _FleetSort.todayDesc, child: Text('Sort: Today kWh')),
                    DropdownMenuItem(value: _FleetSort.yieldDesc, child: Text('Sort: Yield kWh/kWp')),
                    DropdownMenuItem(value: _FleetSort.capacityDesc, child: Text('Sort: Capacity kWp')),
                    DropdownMenuItem(value: _FleetSort.alertsFirst, child: Text('Sort: Alerts first')),
                    DropdownMenuItem(value: _FleetSort.nameAsc, child: Text('Sort: Name A-Z')),
                  ],
                  onChanged: (v) {
                    if (v != null) setState(() => _sort = v);
                  },
                ),
              ),
            ),
          ),
        ]),
      ]),
    );
  }

  Widget _buildMultiPlantGrid(
    BuildContext context,
    AppState s,
    List<FleetPlant> visible,
    String selectedId,
  ) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.maxWidth;
        final cols = w >= 1020 ? 3 : (w >= 620 ? 2 : 1);
        const gap = 10.0;
        final itemW = (w - gap * (cols - 1)) / cols;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final p in visible)
              SizedBox(
                width: itemW,
                child: _buildPlantCard(context, s, p, p.id == selectedId),
              ),
          ],
        );
      },
    );
  }

  Widget _buildPlantCard(BuildContext context, AppState s, FleetPlant p, bool isSelected) {
    final sn = p.snap;
    final st = _deriveStatus(p);
    final stColor = statusColor(st);
    final load = _loadRatio(p);
    final yieldVal = _specificYield(p);
    final info = p.accountInfo;
    final subParts = <String>[
      brandLabel(p.cfg.brand),
      if ((sn?.ratedKw ?? 0) > 0) '${fmtTrim2(sn!.ratedKw)} kWp',
      if ((info?.city ?? '').isNotEmpty) info!.city,
    ];

    return Panel(
      radius: 18,
      padding: const EdgeInsets.all(14),
      border: isSelected ? C.sky : C.line,
      onTap: () => _inspectPlant(s, p),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(
                p.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
              ),
              const SizedBox(height: 2),
              Text(
                subParts.join(' · '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: C.mute, fontSize: 11.5),
              ),
            ]),
          ),
          const SizedBox(width: 8),
          Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(
              st == 'online'
                  ? Icons.check_circle_outline
                  : st == 'fault'
                      ? Icons.error_outline
                      : st == 'standby'
                          ? Icons.nightlight_outlined
                          : Icons.wifi_off_outlined,
              size: 14,
              color: stColor,
            ),
            const SizedBox(width: 4),
            Text(
              st.toUpperCase(),
              style: TextStyle(color: stColor, fontSize: 11, fontWeight: FontWeight.w800),
            ),
          ]),
        ]),
        const SizedBox(height: 10),
        // Live AC Load Bar
        Row(children: [
          Text('Live AC', style: TextStyle(color: C.mute, fontSize: 11.5)),
          const Spacer(),
          Text(
            '${(sn?.currentKw ?? 0).toStringAsFixed(2)} kW (${(load * 100).round()}%)',
            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12),
          ),
        ]),
        const SizedBox(height: 5),
        ClipRRect(
          borderRadius: BorderRadius.circular(99),
          child: LinearProgressIndicator(
            value: load,
            minHeight: 6,
            backgroundColor: C.chip,
            valueColor: AlwaysStoppedAnimation<Color>(stColor),
          ),
        ),
        const SizedBox(height: 12),
        // 3 Inline Metrics
        Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('TODAY', style: TextStyle(color: C.mute, fontSize: 10, fontWeight: FontWeight.w700)),
              const SizedBox(height: 2),
              Text(
                '${fmt1(sn?.todayKwh ?? 0)} kWh',
                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5),
              ),
            ]),
          ),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('YIELD', style: TextStyle(color: C.mute, fontSize: 10, fontWeight: FontWeight.w700)),
              const SizedBox(height: 2),
              Text(
                '${yieldVal.toStringAsFixed(2)} h',
                style: TextStyle(color: C.sky, fontWeight: FontWeight.w800, fontSize: 13.5),
              ),
            ]),
          ),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
              Text('LIFETIME', style: TextStyle(color: C.mute, fontSize: 10, fontWeight: FontWeight.w700)),
              const SizedBox(height: 2),
              Text(
                _fmtLifetime(sn?.totalKwh ?? 0),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
              ),
            ]),
          ),
        ]),
        Divider(color: C.line, height: 18),
        Row(children: [
          Expanded(
            child: Text(
              sn != null ? 'Synced ${syncedAgo(sn.syncedAt)}' : 'Not synced yet',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: C.mute, fontSize: 11.5),
            ),
          ),
          InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: () => _toggleCompare(p.id),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(
                  _compareIds.contains(p.id) ? Icons.check_box_rounded : Icons.check_box_outline_blank_rounded,
                  size: 14,
                  color: _compareIds.contains(p.id) ? C.sky : C.mute,
                ),
                const SizedBox(width: 3),
                Text(
                  'Compare',
                  style: TextStyle(
                    color: _compareIds.contains(p.id) ? C.sky : C.mute,
                    fontWeight: FontWeight.w700,
                    fontSize: 11.5,
                  ),
                ),
              ]),
            ),
          ),
          const SizedBox(width: 4),
          InkWell(
            onTap: () => showInverterSyncDialog(context, s, plant: p),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              child: Text(
                'Config',
                style: TextStyle(color: C.mute, fontWeight: FontWeight.w700, fontSize: 12),
              ),
            ),
          ),
          const SizedBox(width: 4),
          InkWell(
            onTap: () => _inspectPlant(s, p),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Text(
                  'Inspect',
                  style: TextStyle(color: C.sky, fontWeight: FontWeight.w800, fontSize: 12),
                ),
                Icon(Icons.chevron_right, size: 15, color: C.sky),
              ]),
            ),
          ),
        ]),
      ]),
    );
  }

  Widget _buildCompareChart(List<FleetPlant> visible) {
    final pinned = visible.where((p) => _compareIds.contains(p.id)).toList();
    final items = (pinned.isNotEmpty ? pinned : visible).take(10).toList();
    var maxToday = 0.01;
    var maxLive = 0.01;
    for (final p in items) {
      final today = p.snap?.todayKwh ?? 0;
      final live = p.snap?.currentKw ?? 0;
      if (today > maxToday) maxToday = today;
      if (live > maxLive) maxLive = live;
    }

    return Panel(
      radius: 18,
      padding: const EdgeInsets.all(14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Icon(Icons.bar_chart_rounded, size: 17, color: C.sky),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              pinned.isNotEmpty
                  ? 'Side-by-Side Comparison (${pinned.length} Selected)'
                  : 'Fleet Performance Comparison (Top ${items.length})',
              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5),
            ),
          ),
          if (_compareIds.isNotEmpty)
            InkWell(
              onTap: () => setState(() => _compareIds.clear()),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                child: Text(
                  'Clear',
                  style: TextStyle(color: C.sky, fontWeight: FontWeight.w700, fontSize: 12),
                ),
              ),
            ),
        ]),
        const SizedBox(height: 6),
        Row(children: [
          Container(width: 10, height: 10, decoration: BoxDecoration(color: C.sky, borderRadius: BorderRadius.circular(3))),
          const SizedBox(width: 5),
          Text('Today Gen (kWh)', style: TextStyle(color: C.mute, fontSize: 11, fontWeight: FontWeight.w600)),
          const SizedBox(width: 14),
          Container(width: 10, height: 10, decoration: BoxDecoration(color: C.green, borderRadius: BorderRadius.circular(3))),
          const SizedBox(width: 5),
          Text('Live AC (kW)', style: TextStyle(color: C.mute, fontSize: 11, fontWeight: FontWeight.w600)),
        ]),
        const SizedBox(height: 10),
        for (final p in items) ...[
          () {
            final today = p.snap?.todayKwh ?? 0;
            final live = p.snap?.currentKw ?? 0;
            final todayFrac = (today / maxToday).clamp(0.0, 1.0);
            final liveFrac = (live / maxLive).clamp(0.0, 1.0);
            return Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Row(children: [
                  Expanded(
                    child: Text(
                      p.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '${fmt1(today)} kWh · ${live.toStringAsFixed(2)} kW',
                    style: TextStyle(color: C.mute, fontSize: 11, fontWeight: FontWeight.w700),
                  ),
                ]),
                const SizedBox(height: 4),
                ClipRRect(
                  borderRadius: BorderRadius.circular(99),
                  child: LinearProgressIndicator(
                    value: todayFrac,
                    minHeight: 6,
                    backgroundColor: C.chip,
                    valueColor: AlwaysStoppedAnimation<Color>(C.sky),
                  ),
                ),
                const SizedBox(height: 3),
                ClipRRect(
                  borderRadius: BorderRadius.circular(99),
                  child: LinearProgressIndicator(
                    value: liveFrac,
                    minHeight: 5,
                    backgroundColor: C.chip,
                    valueColor: AlwaysStoppedAnimation<Color>(C.green),
                  ),
                ),
              ]),
            );
          }(),
        ],
      ]),
    );
  }

  String _gridTempLabel(InverterSnapshot? sn) {
    if (sn == null) return '-';
    final parts = <String>[
      if (sn.gridVoltageV != null && sn.gridVoltageV! > 0) '${sn.gridVoltageV!.toStringAsFixed(0)}V',
      if (sn.inverterTempC != null && sn.inverterTempC! > 0) '${sn.inverterTempC!.toStringAsFixed(0)}°C',
    ];
    return parts.isEmpty ? '-' : parts.join(' / ');
  }

  Widget _buildCompareTable(
    BuildContext context,
    AppState s,
    List<FleetPlant> visible,
    String selectedId,
  ) {
    var totalCap = 0.0, totalLive = 0.0, totalToday = 0.0, totalLife = 0.0;
    for (final p in visible) {
      final sn = p.snap;
      if (sn == null) continue;
      totalCap += sn.ratedKw;
      totalLive += sn.currentKw;
      totalToday += sn.todayKwh;
      totalLife += sn.totalKwh;
    }
    final avgYield = totalCap > 0 ? totalToday / totalCap : 0.0;
    final avgLoadPct = totalCap > 0 ? ((totalLive / totalCap) * 100).clamp(0.0, 100.0).round() : 0;

    return Panel(
      radius: 18,
      padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: DataTable(
          headingRowHeight: 38,
          dataRowMinHeight: 44,
          dataRowMaxHeight: 54,
          columnSpacing: 16,
          horizontalMargin: 12,
          showCheckboxColumn: false,
          columns: [
            DataColumn(label: Text('Plant', style: TextStyle(color: C.mute, fontWeight: FontWeight.w800, fontSize: 12))),
            DataColumn(label: Text('Status', style: TextStyle(color: C.mute, fontWeight: FontWeight.w800, fontSize: 12))),
            DataColumn(numeric: true, label: Text('Rated', style: TextStyle(color: C.mute, fontWeight: FontWeight.w800, fontSize: 12))),
            DataColumn(numeric: true, label: Text('Live AC', style: TextStyle(color: C.mute, fontWeight: FontWeight.w800, fontSize: 12))),
            DataColumn(numeric: true, label: Text('Load %', style: TextStyle(color: C.mute, fontWeight: FontWeight.w800, fontSize: 12))),
            DataColumn(numeric: true, label: Text('Today', style: TextStyle(color: C.mute, fontWeight: FontWeight.w800, fontSize: 12))),
            DataColumn(numeric: true, label: Text('Yield', style: TextStyle(color: C.mute, fontWeight: FontWeight.w800, fontSize: 12))),
            DataColumn(numeric: true, label: Text('Lifetime', style: TextStyle(color: C.mute, fontWeight: FontWeight.w800, fontSize: 12))),
            DataColumn(label: Text('Grid / Temp', style: TextStyle(color: C.mute, fontWeight: FontWeight.w800, fontSize: 12))),
            DataColumn(label: Text('Synced', style: TextStyle(color: C.mute, fontWeight: FontWeight.w800, fontSize: 12))),
          ],
          rows: [
            for (final p in visible)
              DataRow(
                selected: p.id == selectedId,
                onSelectChanged: (_) => _inspectPlant(s, p),
                cells: [
                  DataCell(Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        p.title,
                        style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
                      ),
                      Text(
                        brandLabel(p.cfg.brand),
                        style: TextStyle(color: C.mute, fontSize: 11),
                      ),
                    ],
                  )),
                  DataCell(Text(
                    _deriveStatus(p).toUpperCase(),
                    style: TextStyle(
                      color: statusColor(_deriveStatus(p)),
                      fontWeight: FontWeight.w800,
                      fontSize: 11.5,
                    ),
                  )),
                  DataCell(Text(
                    (p.snap?.ratedKw ?? 0) > 0 ? '${fmtTrim2(p.snap!.ratedKw)} kWp' : '-',
                    style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5),
                  )),
                  DataCell(Text(
                    '${(p.snap?.currentKw ?? 0).toStringAsFixed(2)} kW',
                    style: TextStyle(color: C.green, fontWeight: FontWeight.w800, fontSize: 12.5),
                  )),
                  DataCell(Text(
                    '${(_loadRatio(p) * 100).round()}%',
                    style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12),
                  )),
                  DataCell(Text(
                    '${fmt1(p.snap?.todayKwh ?? 0)} kWh',
                    style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5),
                  )),
                  DataCell(Text(
                    _specificYield(p).toStringAsFixed(2),
                    style: TextStyle(color: C.sky, fontWeight: FontWeight.w800, fontSize: 12.5),
                  )),
                  DataCell(Text(
                    _fmtLifetime(p.snap?.totalKwh ?? 0),
                    style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12),
                  )),
                  DataCell(Text(
                    _gridTempLabel(p.snap),
                    style: TextStyle(color: C.mute, fontWeight: FontWeight.w600, fontSize: 11.5),
                  )),
                  DataCell(Row(mainAxisSize: MainAxisSize.min, children: [
                    Text(
                      p.snap != null ? syncedAgo(p.snap!.syncedAt) : '-',
                      style: TextStyle(color: C.mute, fontSize: 11.5),
                    ),
                    const SizedBox(width: 4),
                    Icon(Icons.chevron_right, size: 15, color: C.sky),
                  ])),
                ],
              ),
            // Fleet Totals Row
            DataRow(
              color: WidgetStatePropertyAll(C.chip),
              cells: [
                DataCell(Text(
                  'Fleet Total (${visible.length})',
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5),
                )),
                const DataCell(Text('')),
                DataCell(Text(
                  '${fmtTrim2(totalCap)} kWp',
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5),
                )),
                DataCell(Text(
                  '${totalLive.toStringAsFixed(2)} kW',
                  style: TextStyle(color: C.green, fontWeight: FontWeight.w800, fontSize: 12.5),
                )),
                DataCell(Text(
                  '$avgLoadPct%',
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12),
                )),
                DataCell(Text(
                  '${fmt1(totalToday)} kWh',
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5),
                )),
                DataCell(Text(
                  avgYield.toStringAsFixed(2),
                  style: TextStyle(color: C.sky, fontWeight: FontWeight.w800, fontSize: 12.5),
                )),
                DataCell(Text(
                  _fmtLifetime(totalLife),
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12),
                )),
                const DataCell(Text('-')),
                const DataCell(Text('')),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _HorizontalPlantSwitcher extends StatelessWidget {
  final List<FleetPlant> plants;
  final String selectedId;
  final String Function(FleetPlant) deriveStatus;
  final ValueChanged<FleetPlant> onSelect;
  const _HorizontalPlantSwitcher({
    required this.plants,
    required this.selectedId,
    required this.deriveStatus,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 78,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: plants.length,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (context, idx) {
          final p = plants[idx];
          final active = p.id == selectedId;
          final st = deriveStatus(p);
          return SizedBox(
            width: 178,
            child: Panel(
              radius: 14,
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
              border: active ? C.orange : C.line,
              onTap: () => onSelect(p),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(children: [
                    Expanded(
                      child: Text(
                        p.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5),
                      ),
                    ),
                    Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        color: statusColor(st),
                        shape: BoxShape.circle,
                      ),
                    ),
                  ]),
                  Text(
                    brandLabel(p.cfg.brand),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: C.mute, fontSize: 11),
                  ),
                  Row(children: [
                    Text(
                      '${fmt1(p.snap?.todayKwh ?? 0)} kWh',
                      style: TextStyle(color: C.green, fontWeight: FontWeight.w800, fontSize: 12),
                    ),
                    const Spacer(),
                    Text(
                      '${(p.snap?.currentKw ?? 0).toStringAsFixed(2)} kW',
                      style: TextStyle(color: C.amber, fontWeight: FontWeight.w700, fontSize: 11.5),
                    ),
                  ]),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  final VoidCallback onAdd;
  const _Empty({required this.onAdd});
  @override
  Widget build(BuildContext context) => Panel(
        child: Column(children: [
          Icon(Icons.electric_bolt_outlined, size: 44, color: C.orange),
          const SizedBox(height: 10),
          const Text('No inverter connected', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
          const SizedBox(height: 6),
          Text(
            'Log in with the manufacturer website account, or use API integration. One account can bring in every plant it holds.',
            textAlign: TextAlign.center,
            style: TextStyle(color: C.mute, fontSize: 13, height: 1.35),
          ),
          const SizedBox(height: 14),
          FilledButton.icon(
            onPressed: onAdd,
            icon: const Icon(Icons.add),
            label: const Text('Connect an inverter', style: TextStyle(fontWeight: FontWeight.w800)),
            style: FilledButton.styleFrom(
              backgroundColor: C.orange,
              foregroundColor: Colors.white,
              minimumSize: const Size(220, 48),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            ),
          ),
        ]),
      );
}

class _FleetSummary extends StatelessWidget {
  final List<FleetPlant> plants;
  const _FleetSummary({required this.plants});
  @override
  Widget build(BuildContext context) {
    var online = 0, live = 0.0, today = 0.0, kw = 0.0;
    for (final p in plants) {
      final sn = p.snap;
      if (sn == null) continue;
      if (sn.plantStatus.toLowerCase() == 'online' || sn.currentKw > 0.02) online++;
      live += sn.currentKw;
      today += sn.todayKwh;
      kw += sn.ratedKw;
    }
    return StatGrid([
      StatTile('Plants online', '$online of ${plants.length}', hi: online < plants.length),
      StatTile('Installed capacity', kw > 0 ? '${fmtTrim2(kw)} kW' : '-'),
      StatTile('Live output', '${live.toStringAsFixed(2)} kW'),
      StatTile('Generated today', '${fmt1(today)} kWh'),
    ]);
  }
}

class _PlantDetail extends StatelessWidget {
  final AppState state;
  final FleetPlant plant;
  const _PlantDetail({required this.state, required this.plant});
  @override
  Widget build(BuildContext context) {
    final snap = plant.snap;
    final alerts = state.prefs.omAlerts
        ? buildOmAlerts([plant], lat: state.site.lat, lon: state.site.lon)
        : const <OmAlert>[];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(4, 4, 4, 8),
        child: Row(children: [
          Expanded(
            child: Text(
              plant.title,
              style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          TextButton.icon(
            onPressed: () => showInverterSyncDialog(context, state, plant: plant),
            icon: const Icon(Icons.settings_input_component_outlined, size: 18),
            label: const Text('Connection'),
          ),
        ]),
      ),
      LoggerConnectionHealthBadge(plant: plant),
      if (plant.error.isNotEmpty)
        Container(
          margin: const EdgeInsets.only(bottom: 12),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: C.amber.withValues(alpha: .1),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: C.amber.withValues(alpha: .5)),
          ),
          child: Text(
            '${plant.error}${snap != null ? ' Showing the last values received ${syncedAgo(snap.syncedAt)}.' : ''}',
            style: TextStyle(color: C.amber, fontSize: 12.5, fontWeight: FontWeight.w600),
          ),
        ),
      if (snap == null)
        Panel(
          child: Text(
            'No data from this plant yet. Open Connection and sign in again.',
            style: TextStyle(color: C.mute),
          ),
        )
      else ...[
        PlantGenerationCard(snap: snap),
        InverterSpecCard(snap: snap),
      ],
      _PlantLocationAccountCard(plant: plant),
      SectionCard(
        icon: Icons.notifications_active_outlined,
        iconColor: alerts.isEmpty ? C.green : C.orange,
        title: 'O&M alerts for this plant',
        tag: Tag(alerts.isEmpty ? 'All clear' : '${alerts.length} open', alerts.isEmpty ? C.green : C.amber),
        child: alerts.isEmpty
            ? Text('No open alerts.', style: TextStyle(color: C.mute, fontSize: 13))
            : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                for (final a in alerts)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 5),
                    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Icon(
                        a.level == AlertLevel.critical ? Icons.error_outline : Icons.warning_amber_rounded,
                        size: 18,
                        color: a.level == AlertLevel.critical ? C.red : C.amber,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(a.title, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5)),
                          Text(a.detail, style: TextStyle(color: C.mute, fontSize: 12.5, height: 1.3)),
                        ]),
                      ),
                    ]),
                  ),
              ]),
      ),
      Row(children: [
        Expanded(
          child: OutlinedButton.icon(
            onPressed: state.refreshing ? null : () => state.refreshInverters(force: true),
            icon: const Icon(Icons.sync, size: 18),
            label: const Text('Refresh now'),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: OutlinedButton.icon(
            onPressed: () => showOmAlertsPopup(context, state),
            icon: const Icon(Icons.notifications_outlined, size: 18),
            label: const Text('All plants alerts'),
          ),
        ),
      ]),
    ]);
  }
}

class _PlantLocationAccountCard extends StatelessWidget {
  final FleetPlant plant;
  const _PlantLocationAccountCard({required this.plant});
  @override
  Widget build(BuildContext context) {
    final info = plant.accountInfo;
    if (info == null) return const SizedBox.shrink();
    final hasGps = info.latitude != null &&
        info.longitude != null &&
        info.latitude! >= -90 &&
        info.latitude! <= 90 &&
        info.longitude! >= -180 &&
        info.longitude! <= 180;
    final cityState = [info.city, info.state].where((e) => e.isNotEmpty).join(', ');
    final discomUsc = [info.discomName, info.consumerNumber].where((e) => e.isNotEmpty).join(' · ');
    final tariffPhase = [info.tariffCategory, info.phaseType].where((e) => e.isNotEmpty).join(' · ');
    Uri? mapUri;
    if (hasGps) {
      mapUri = Uri.parse(
        'https://www.google.com/maps?q=${info.latitude!.toStringAsFixed(6)},${info.longitude!.toStringAsFixed(6)}',
      );
    } else if (info.locationAddress.isNotEmpty || cityState.isNotEmpty) {
      final q = Uri.encodeComponent(
        [info.locationAddress, cityState].where((e) => e.isNotEmpty).join(', '),
      );
      mapUri = Uri.parse('https://www.google.com/maps/search/?api=1&query=$q');
    }
    return SectionCard(
      icon: Icons.location_on_outlined,
      iconColor: C.blue,
      title: 'Plant location & account info',
      tag: info.hasSavedPassword ? Tag('AUTO-SYNC', C.green) : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (info.locationAddress.isNotEmpty || cityState.isNotEmpty) ...[
            Text(
              info.locationAddress.isNotEmpty ? info.locationAddress : cityState,
              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
            ),
            if (cityState.isNotEmpty && info.locationAddress.isNotEmpty)
              Text(cityState, style: TextStyle(color: C.mute, fontSize: 12)),
          ] else
            Text('Location not set in inverters.xlsx yet.', style: TextStyle(color: C.mute, fontSize: 12.5)),
          if (hasGps)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                'GPS: ${info.latitude!.toStringAsFixed(5)}, ${info.longitude!.toStringAsFixed(5)}',
                style: TextStyle(color: C.blue, fontSize: 12, fontWeight: FontWeight.w600),
              ),
            ),
          if (mapUri != null)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () => launchUrl(mapUri!, mode: LaunchMode.externalApplication),
                icon: const Icon(Icons.map_outlined, size: 16),
                label: const Text('Open site on map'),
              ),
            ),
          Divider(color: C.line, height: 14),
          _infoRow('Customer', info.customerName.isNotEmpty ? info.customerName : 'Unassigned'),
          if (info.customerMobile.isNotEmpty) _infoRow('Mobile', '+91 ${info.customerMobile}'),
          if (info.customerEmail.isNotEmpty) _infoRow('Email', info.customerEmail),
          if (discomUsc.isNotEmpty) _infoRow('DISCOM / USC', discomUsc),
          if (tariffPhase.isNotEmpty) _infoRow('Tariff / Phase', tariffPhase),
          if (info.inverterModel.isNotEmpty) _infoRow('Inverter Model', info.inverterModel),
          if (info.panelBrand.isNotEmpty) _infoRow('Panels', info.panelBrand),
          if (info.portalUsername.isNotEmpty) _infoRow('Portal Account', info.portalUsername),
          if (info.notes.isNotEmpty) _infoRow('Notes', info.notes),
        ],
      ),
    );
  }

  Widget _infoRow(String k, String v) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 112,
              child: Text(k, style: TextStyle(color: C.mute, fontSize: 12, fontWeight: FontWeight.w600)),
            ),
            Expanded(
              child: Text(v, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700)),
            ),
          ],
        ),
      );
}
