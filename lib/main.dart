import 'dart:async';
import 'package:flutter/material.dart';
import 'core/i18n.dart';
import 'core/store.dart';
import 'core/update.dart';
import 'ui/appliance_page.dart';
import 'ui/employee_home.dart';
import 'ui/estimator_page.dart';
import 'ui/home_page.dart';
import 'ui/inverter_tab.dart';
import 'ui/admin_portal_page.dart';
import 'ui/login_page.dart';
import 'ui/settings_dialog.dart';
import 'ui/permissions.dart';
import 'ui/service_page.dart';
import 'ui/sun_scene.dart';
import 'ui/theme.dart';
import 'ui/update_dialog.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await SunScenePainter.preload();
  runApp(const SolarApp());
}

class SolarApp extends StatefulWidget {
  const SolarApp({super.key});
  @override
  State<SolarApp> createState() => _SolarAppState();
}

class _SolarAppState extends State<SolarApp> with WidgetsBindingObserver {
  bool _updateOpen = false;
  DateTime _lastCheck = DateTime.fromMillisecondsSinceEpoch(0);
  final AppState state = AppState();
  Timer? _clock;
  Timer? _live;
  Timer? _orgSync;
  final GlobalKey<NavigatorState> navKey = GlobalKey<NavigatorState>();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    state.load().then((_) async {
      _autoUpdateCheck();
      await state.sync();
      if (state.site.auto) state.locate(); // refreshes place, state and sun data from GPS when allowed
      state.refreshInverters(force: true); // real inverter values as soon as the app opens
      state.syncOrganizationData(force: true); // automatic background org + Firebase + media cache sync
    });
    // day/night auto mode re-evaluates every minute
    _clock = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted && state.prefs.dark == null) setState(() {});
    });
    // live inverter values: a fresh portal read about every 10 minutes while the app is open
    _live = Timer.periodic(const Duration(minutes: 5), (_) => state.refreshInverters());
    // organization-wide background sync + offline cached photo flush every 3 minutes
    _orgSync = Timer.periodic(const Duration(minutes: 3), (_) => state.syncOrganizationData());
  }

  Future<void> _autoUpdateCheck() async {
    if (_updateOpen) return;
    _lastCheck = DateTime.now();
    final res = await checkForUpdate();
    final u = res.update;
    final ctx = navKey.currentContext;
    if (u == null || ctx == null || !ctx.mounted || _updateOpen) return;
    _updateOpen = true;
    await showUpdateDialog(ctx, u, res.currentLabel);
    _updateOpen = false;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState st) {
    if (st != AppLifecycleState.resumed) return;
    state.refreshInverters();
    state.syncOrganizationData();
    if (DateTime.now().difference(_lastCheck) > const Duration(minutes: 20)) _autoUpdateCheck();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _clock?.cancel();
    _live?.cancel();
    _orgSync?.cancel();
    state.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: state,
      builder: (context, _) {
        final dark = state.isDark(DateTime.now());
        final theme = buildTheme(dark);
        return MaterialApp(
          navigatorKey: navKey,
          title: 'Solar Planner Pro',
          debugShowCheckedModeBanner: false,
          theme: theme.copyWith(
            navigationBarTheme: NavigationBarThemeData(
              labelTextStyle: WidgetStatePropertyAll(TextStyle(fontSize: 11.5, height: 1.1, fontWeight: FontWeight.w600, color: theme.colorScheme.onSurfaceVariant)),
            ),
          ),
          builder: (context, child) {
            final mq = MediaQuery.of(context);
            return MediaQuery(
              data: mq.copyWith(textScaler: TextScaler.linear(autoTextScale(mq) * state.prefs.textScale)),
              child: child!,
            );
          },
          home: !state.loaded
              ? const Scaffold(body: Center(child: CircularProgressIndicator()))
              : (state.role == null
                  ? LoginPage(state: state)
                  : (state.isAdmin ? AdminPortalPage(state: state) : Shell(state: state))),
        );
      },
    );
  }
}

class Shell extends StatefulWidget {
  final AppState state;
  const Shell({super.key, required this.state});
  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  static const _icons = <int, IconData>{
    0: Icons.home_outlined,
    1: Icons.calculate_outlined,
    2: Icons.memory_outlined,
    3: Icons.electric_bolt_outlined,
    4: Icons.build_outlined,
  };
  static const _keys = <int, String>{0: 'home', 1: 'estimator', 2: 'appliance', 3: 'inv_tab', 4: 'service'};

  AppState get state => widget.state;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      await askPermissionsFirstRun(context);
      if (mounted && state.site.auto) state.locate();
    });
  }

  Widget _page(int i) {
    switch (i) {
      case 0:
        return state.isEmployee ? EmployeeHomePage(state: state) : HomePage(state: state);
      case 1:
        return EstimatorPage(state: state);
      case 2:
        return AppliancePage(state: state);
      case 3:
        return InverterTab(state: state);
      default:
        return ServicePage(state: state);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: state,
      builder: (context, _) {
        final vis = state.visibleTabs;
        final idx = vis.indexOf(state.tab).clamp(0, vis.length - 1);
        final items = [for (final i in vis) (_icons[i]!, tr(state.lang, _keys[i]!))];
        final isDesktop = MediaQuery.sizeOf(context).width >= 900;

        if (isDesktop) {
          return Scaffold(
            body: SafeArea(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _DesktopSidebar(
                    state: state,
                    index: idx,
                    items: items,
                    onTap: (i) => state.setTab(vis[i]),
                  ),
                  Expanded(
                    child: IndexedStack(index: idx, children: [for (final i in vis) _page(i)]),
                  ),
                ],
              ),
            ),
          );
        }

        return Scaffold(
          body: SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 760),
                child: IndexedStack(index: idx, children: [for (final i in vis) _page(i)]),
              ),
            ),
          ),
          bottomNavigationBar: _NavBar(
            index: idx,
            onTap: (i) => state.setTab(vis[i]),
            items: items,
          ),
        );
      },
    );
  }
}

/// Bottom tabs: icons sit on one line, every label is a single centred line that
/// shrinks to fit its slot, so nothing wraps or drifts out of alignment.
class _NavBar extends StatelessWidget {
  final int index;
  final ValueChanged<int> onTap;
  final List<(IconData, String)> items;
  const _NavBar({required this.index, required this.onTap, required this.items});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final slot = MediaQuery.sizeOf(context).width.clamp(0, 760) / items.length;
    final fs = (slot / 9.6).clamp(8.8, 12.5).toDouble();
    return Material(
      color: Theme.of(context).navigationBarTheme.backgroundColor ?? cs.surfaceContainer,
      elevation: 0,
      child: DecoratedBox(
        decoration: BoxDecoration(border: Border(top: BorderSide(color: cs.outlineVariant.withValues(alpha: .6)))),
        child: SafeArea(
          top: false,
          child: SizedBox(
            height: 66,
            child: Row(children: [
              for (var i = 0; i < items.length; i++)
                Expanded(
                  child: InkWell(
                    onTap: () => onTap(i),
                    child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                      AnimatedContainer(
                        duration: const Duration(milliseconds: 180),
                        width: 54,
                        height: 30,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: i == index ? cs.secondaryContainer : Colors.transparent,
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: Icon(items[i].$1, size: 24, color: i == index ? cs.primary : cs.onSurfaceVariant),
                      ),
                      const SizedBox(height: 3),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 2),
                        child: SizedBox(
                          height: 16,
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              items[i].$2,
                              maxLines: 1,
                              textScaler: TextScaler.noScaling,
                              style: TextStyle(fontSize: fs, fontWeight: i == index ? FontWeight.w800 : FontWeight.w600, color: i == index ? cs.primary : cs.onSurfaceVariant),
                            ),
                          ),
                        ),
                      ),
                    ]),
                  ),
                ),
            ]),
          ),
        ),
      ),
    );
  }
}

/// Full-screen desktop & Windows left navigation rail (shown at width >= 900).
class _DesktopSidebar extends StatelessWidget {
  final AppState state;
  final int index;
  final ValueChanged<int> onTap;
  final List<(IconData, String)> items;

  const _DesktopSidebar({
    required this.state,
    required this.index,
    required this.onTap,
    required this.items,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final dark = state.isDark(DateTime.now());
    return Container(
      width: 244,
      decoration: BoxDecoration(
        color: cs.surfaceContainerLow,
        border: Border(right: BorderSide(color: cs.outlineVariant.withValues(alpha: .65))),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 18, 16, 14),
            child: Row(children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: cs.primary.withValues(alpha: .15),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(Icons.wb_sunny_rounded, color: cs.primary, size: 24),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Text('Solar Planner Pro', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16), overflow: TextOverflow.ellipsis),
                  Text(
                    state.isEmployee ? 'EPC & O&M Suite' : 'Customer Portal',
                    style: TextStyle(fontSize: 11.5, color: cs.onSurfaceVariant, fontWeight: FontWeight.w600),
                    overflow: TextOverflow.ellipsis,
                  ),
                ]),
              ),
            ]),
          ),
          Divider(height: 1, color: cs.outlineVariant.withValues(alpha: .5)),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(10, 2, 10, 8),
                  child: Text(
                    'WORKSPACE',
                    style: TextStyle(fontSize: 11, letterSpacing: .8, fontWeight: FontWeight.w800, color: cs.onSurfaceVariant),
                  ),
                ),
                for (var i = 0; i < items.length; i++)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Material(
                      color: i == index ? cs.secondaryContainer : Colors.transparent,
                      borderRadius: BorderRadius.circular(14),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(14),
                        onTap: () => onTap(i),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                          child: Row(children: [
                            Icon(items[i].$1, size: 21, color: i == index ? cs.primary : cs.onSurfaceVariant),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                items[i].$2,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: i == index ? FontWeight.w800 : FontWeight.w600,
                                  color: i == index ? cs.primary : cs.onSurface,
                                ),
                              ),
                            ),
                          ]),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          Divider(height: 1, color: cs.outlineVariant.withValues(alpha: .5)),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () {
                        state.prefs.dark = !dark;
                        state.savePrefs();
                      },
                      style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10)),
                      icon: Icon(dark ? Icons.light_mode_outlined : Icons.dark_mode_outlined, size: 17),
                      label: Text(dark ? 'Light' : 'Dark', style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700)),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.outlined(
                    tooltip: 'Settings',
                    onPressed: () => showSettingsDialog(context, state),
                    icon: const Icon(Icons.settings_outlined, size: 18),
                  ),
                ]),
                const SizedBox(height: 8),
                TextButton.icon(
                  onPressed: () => state.logout(),
                  icon: Icon(Icons.logout, size: 17, color: cs.onSurfaceVariant),
                  label: Text(
                    'Sign Out (+91 ${state.loginMobile})',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: cs.onSurfaceVariant),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
