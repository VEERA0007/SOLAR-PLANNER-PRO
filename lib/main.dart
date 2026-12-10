import 'dart:async';
import 'dart:ui' show ImageFilter;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'core/i18n.dart';
import 'core/org_sync.dart';
import 'core/store.dart';
import 'core/update.dart';
import 'ui/animated_solar_icons.dart';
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
  int _lastNotifiedBuild = 0;
  DateTime _lastCheck = DateTime.fromMillisecondsSinceEpoch(0);
  final AppState state = AppState();
  Timer? _clock;
  Timer? _live;
  Timer? _orgSync;
  Timer? _updateWatch;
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
    // organization-wide background sync + offline cached photo flush every minute
    _orgSync = Timer.periodic(const Duration(minutes: 1), (_) => state.syncOrganizationData());
    // automatic live build-completion watcher: notifies as soon as a new build finishes
    _updateWatch = Timer.periodic(const Duration(minutes: 2), (_) => _autoUpdateCheck());
  }

  Future<void> _autoUpdateCheck({bool forcePrompt = false}) async {
    if (_updateOpen) return;
    _lastCheck = DateTime.now();
    final serverUrl = await OrgSyncService.resolveReachableServerUrl(state.prefs.backendUrl);
    final res = await checkForUpdate(serverBaseUrl: serverUrl);
    final u = res.update;
    final ctx = navKey.currentContext;
    if (u == null || ctx == null || !ctx.mounted || _updateOpen) return;
    if (!forcePrompt && u.build <= _lastNotifiedBuild) return;
    _lastNotifiedBuild = u.build;
    _updateOpen = true;
    await showUpdateDialog(ctx, u, res.currentLabel);
    _updateOpen = false;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState st) {
    if (st != AppLifecycleState.resumed) return;
    state.refreshInverters();
    state.syncOrganizationData();
    if (DateTime.now().difference(_lastCheck) > const Duration(minutes: 2)) _autoUpdateCheck();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _clock?.cancel();
    _live?.cancel();
    _orgSync?.cancel();
    _updateWatch?.cancel();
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
  static const _icons = <int, SolarIconKind>{
    0: SolarIconKind.home,
    1: SolarIconKind.estimator,
    2: SolarIconKind.appliance,
    3: SolarIconKind.inverter,
    4: SolarIconKind.service,
  };
  static const _keys = <int, String>{0: 'home', 1: 'estimator', 2: 'appliance', 3: 'inv_tab', 4: 'service'};

  bool _navVisible = true;
  int _lastTab = -1;

  AppState get state => widget.state;

  bool _handleScroll(ScrollNotification n) {
    if (n.depth != 0 || n.metrics.axis != Axis.vertical) return false;
    final pixels = n.metrics.pixels;
    final maxExt = n.metrics.maxScrollExtent;
    if (pixels <= 20 || maxExt <= 24) {
      if (!_navVisible) setState(() => _navVisible = true);
      return false;
    }
    if (n is UserScrollNotification) {
      if (n.direction == ScrollDirection.reverse && pixels > 32) {
        if (_navVisible) setState(() => _navVisible = false);
      } else if (n.direction == ScrollDirection.forward) {
        if (!_navVisible) setState(() => _navVisible = true);
      }
    }
    return false;
  }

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
        final screenWidth = MediaQuery.sizeOf(context).width;
        final isDesktop = screenWidth >= 840;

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
                    child: Align(
                      alignment: Alignment.topCenter,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 1360),
                        child: IndexedStack(index: idx, children: [for (final i in vis) _page(i)]),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        }

        if (_lastTab != state.tab) {
          _lastTab = state.tab;
          _navVisible = true;
        }
        final darkNow = state.isDark(DateTime.now());
        return Scaffold(
          extendBody: true,
          body: Stack(
            children: [
              NotificationListener<ScrollNotification>(
                onNotification: _handleScroll,
                child: SafeArea(
                  bottom: false,
                  child: Align(
                    alignment: Alignment.topCenter,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 820),
                      child: IndexedStack(index: idx, children: [for (final i in vis) _page(i)]),
                    ),
                  ),
                ),
              ),
              if (!_navVisible)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 6 + MediaQuery.paddingOf(context).bottom,
                  child: Center(
                    child: GestureDetector(
                      onTap: () => setState(() => _navVisible = true),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 7),
                        decoration: BoxDecoration(
                          color: (darkNow ? const Color(0xFF1C1C1E) : Colors.white).withValues(alpha: 0.84),
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(
                            color: (darkNow ? Colors.white : Colors.black).withValues(alpha: 0.14),
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: darkNow ? 0.45 : 0.12),
                              blurRadius: 12,
                              offset: const Offset(0, 4),
                            ),
                          ],
                        ),
                        child: Container(
                          width: 34,
                          height: 4,
                          decoration: BoxDecoration(
                            color: (darkNow ? Colors.white : Colors.black).withValues(alpha: 0.35),
                            borderRadius: BorderRadius.circular(999),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: IgnorePointer(
                  ignoring: !_navVisible,
                  child: AnimatedSlide(
                    offset: _navVisible ? Offset.zero : const Offset(0, 1.35),
                    duration: const Duration(milliseconds: 280),
                    curve: Curves.easeOutCubic,
                    child: AnimatedOpacity(
                      opacity: _navVisible ? 1.0 : 0.0,
                      duration: const Duration(milliseconds: 220),
                      child: _NavBar(
                        index: idx,
                        dark: darkNow,
                        onTap: (i) {
                          if (!_navVisible) setState(() => _navVisible = true);
                          state.setTab(vis[i]);
                        },
                        items: items,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Floating frosted Liquid-Glass capsule bottom navigation bar.
class _NavBar extends StatelessWidget {
  final int index;
  final bool dark;
  final ValueChanged<int> onTap;
  final List<(SolarIconKind, String)> items;
  const _NavBar({required this.index, required this.dark, required this.onTap, required this.items});

  IconData _glyphFor(SolarIconKind kind) {
    switch (kind) {
      case SolarIconKind.home:
        return Icons.home_rounded;
      case SolarIconKind.estimator:
        return Icons.grid_view_rounded;
      case SolarIconKind.appliance:
        return Icons.bolt_rounded;
      case SolarIconKind.inverter:
        return Icons.sensors_rounded;
      case SolarIconKind.service:
        return Icons.build_rounded;
      default:
        return Icons.circle_outlined;
    }
  }

  @override
  Widget build(BuildContext context) {
    final slot = MediaQuery.sizeOf(context).width.clamp(0, 460) / items.length;
    final fs = (slot / 7.8).clamp(9.4, 11.8).toDouble();
    final activeColor = dark ? const Color(0xFF0A84FF) : const Color(0xFF007AFF);
    final inactiveColor = dark
        ? Colors.white.withValues(alpha: 0.94)
        : const Color(0xFF1C1C1E).withValues(alpha: 0.88);
    final glassFill = dark
        ? const Color(0xFF1C1C1E).withValues(alpha: 0.78)
        : Colors.white.withValues(alpha: 0.78);
    final rimColor = dark
        ? Colors.white.withValues(alpha: 0.18)
        : Colors.white.withValues(alpha: 0.90);
    final activePill = dark
        ? Colors.white.withValues(alpha: 0.10)
        : Colors.black.withValues(alpha: 0.06);

    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.fromLTRB(MediaQuery.sizeOf(context).width < 380 ? 10 : 14, 0, MediaQuery.sizeOf(context).width < 380 ? 10 : 14, 20),
        child: Center(
          heightFactor: 1,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(999),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: dark ? 0.52 : 0.14),
                    blurRadius: 28,
                    offset: const Offset(0, 10),
                  ),
                ],
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(999),
                child: BackdropFilter(
                  filter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
                  child: Container(
                    height: 66,
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                    decoration: BoxDecoration(
                      color: glassFill,
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: rimColor, width: 1.0),
                    ),
                    child: Material(
                      color: Colors.transparent,
                      child: Row(children: [
                        for (var i = 0; i < items.length; i++)
                          Expanded(
                            child: InkWell(
                              onTap: () => onTap(i),
                              borderRadius: BorderRadius.circular(999),
                              splashColor: activeColor.withValues(alpha: 0.14),
                              highlightColor: activePill,
                              child: AnimatedContainer(
                                duration: const Duration(milliseconds: 220),
                                curve: Curves.easeOutCubic,
                                decoration: BoxDecoration(
                                  color: i == index ? activePill : Colors.transparent,
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Icon(
                                      _glyphFor(items[i].$1),
                                      size: 24,
                                      color: i == index ? activeColor : inactiveColor,
                                    ),
                                    const SizedBox(height: 2),
                                    Padding(
                                      padding: const EdgeInsets.symmetric(horizontal: 3),
                                      child: SizedBox(
                                        height: 14,
                                        child: FittedBox(
                                          fit: BoxFit.scaleDown,
                                          child: Text(
                                            items[i].$2,
                                            maxLines: 1,
                                            textScaler: TextScaler.noScaling,
                                            style: TextStyle(
                                              fontSize: fs,
                                              fontWeight: i == index ? FontWeight.w700 : FontWeight.w600,
                                              color: i == index ? activeColor : inactiveColor,
                                              letterSpacing: -0.1,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                      ]),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Full-screen desktop & Windows left navigation rail (shown at width >= 840).
class _DesktopSidebar extends StatelessWidget {
  final AppState state;
  final int index;
  final ValueChanged<int> onTap;
  final List<(SolarIconKind, String)> items;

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
      width: MediaQuery.sizeOf(context).width >= 1160 ? 248 : 212,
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
              AnimatedSolarIcon(
                kind: SolarIconKind.brandEmblem,
                dark: dark,
                active: true,
                size: 44,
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
                            AnimatedSolarIcon(kind: items[i].$1, dark: dark, active: i == index, size: 28),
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
