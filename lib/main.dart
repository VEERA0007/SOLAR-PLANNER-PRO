import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'core/i18n.dart';
import 'core/org_sync.dart';
import 'core/store.dart';
import 'core/update.dart';
import 'ui/animated_solar_icons.dart';
import 'ui/appliance_page.dart';
import 'ui/desktop_input.dart';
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
import 'ui/veera_assistant.dart';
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
  final _PopupScrollLockObserver _popupObserver = _PopupScrollLockObserver();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    state.load().then((_) async {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _autoUpdateCheck();
      });
      await state.sync();
      if (state.site.auto) state.locate(); // refreshes place, state and sun data from GPS when allowed
      state.refreshInverters(force: true); // real inverter values as soon as the app opens
      state.revalidateCentralSession();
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
    _updateWatch = Timer.periodic(const Duration(seconds: 60), (_) => _autoUpdateCheck());
  }

  Future<void> _autoUpdateCheck({bool forcePrompt = false}) async {
    if (_updateOpen) return;
    _lastCheck = DateTime.now();
    final serverUrl = await OrgSyncService.resolveReachableServerUrl(state.prefs.backendUrl);
    final res = await checkForUpdate(serverBaseUrl: serverUrl, forceFresh: forcePrompt);
    final u = res.update;
    if (u == null || _updateOpen) return;
    var ctx = navKey.currentContext;
    if (ctx == null || !ctx.mounted) {
      await Future<void>.delayed(const Duration(seconds: 2));
      ctx = navKey.currentContext;
    }
    if (ctx == null || !ctx.mounted || _updateOpen) return;
    if (!forcePrompt && u.build > 0 && u.build <= _lastNotifiedBuild) return;
    _lastNotifiedBuild = u.build;
    _updateOpen = true;
    await showUpdateDialog(ctx, u, res.currentLabel);
    _updateOpen = false;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState st) {
    if (st != AppLifecycleState.resumed) return;
    state.refreshInverters();
    state.revalidateCentralSession();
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
          navigatorObservers: [_popupObserver],
          title: 'Solar Planner Pro',
          scrollBehavior: const SolarScrollBehavior(),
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
                  : Column(children: [
                      if (state.isOfflineRestricted)
                        Material(
                          color: const Color(0xFFFEF3C7),
                          child: SafeArea(
                            bottom: false,
                            child: Container(
                              width: double.infinity,
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                              child: const Text(
                                'Offline mode active (laptop server unreachable). Viewing cached data only.',
                                textAlign: TextAlign.center,
                                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xFF78350F)),
                              ),
                            ),
                          ),
                        ),
                      Expanded(child: state.isAdmin ? AdminPortalPage(state: state) : Shell(state: state)),
                    ])),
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
  Timer? _navRevealTimer;

  AppState get state => widget.state;

  void _scheduleNavReveal() {
    _navRevealTimer?.cancel();
    _navRevealTimer = Timer(const Duration(milliseconds: 1050), () {
      if (mounted && !_navVisible) {
        setState(() => _navVisible = true);
      }
    });
  }

  @override
  void dispose() {
    _navRevealTimer?.cancel();
    super.dispose();
  }

  bool _handleScroll(ScrollNotification n) {
    if (n.depth != 0 || n.metrics.axis != Axis.vertical) return false;
    final pixels = n.metrics.pixels;
    final maxExt = n.metrics.maxScrollExtent;
    if (pixels <= 20 || maxExt <= 24) {
      _navRevealTimer?.cancel();
      if (!_navVisible) setState(() => _navVisible = true);
      return false;
    }
    if (n is UserScrollNotification) {
      if (n.direction == ScrollDirection.reverse && pixels > 32) {
        _navRevealTimer?.cancel();
        if (_navVisible) setState(() => _navVisible = false);
      } else if (n.direction == ScrollDirection.forward) {
        _navRevealTimer?.cancel();
        if (!_navVisible) setState(() => _navVisible = true);
      } else if (n.direction == ScrollDirection.idle && !_navVisible) {
        _scheduleNavReveal();
      }
    } else if (n is ScrollEndNotification && !_navVisible) {
      _scheduleNavReveal();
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
          return DesktopKeyboardHost(
            visibleTabs: vis,
            onSelectTab: (tabId) => state.setTab(tabId),
            onRefresh: () {
              state.refreshInverters(force: true);
              state.syncOrganizationData(force: true);
            },
            onToggleTheme: () {
              final darkNow = state.isDark(DateTime.now());
              state.setDark(!darkNow);
            },
            onOpenSettings: () => showSettingsDialog(context, state),
            onAdjustZoom: (delta) {
              state.prefs.textScale = (state.prefs.textScale + delta).clamp(0.85, 1.45);
              state.savePrefs();
            },
            onResetZoom: () {
              state.prefs.textScale = 1.0;
              state.savePrefs();
            },
            child: Scaffold(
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
                    child: Stack(
                      children: [
                        Align(
                          alignment: Alignment.topCenter,
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 1360),
                            child: _PopupBackgroundLock(
                              child: IndexedStack(index: idx, children: [for (final i in vis) _page(i)]),
                            ),
                          ),
                        ),
                        if (state.isCustomer || state.isEmployee)
                          Positioned(
                            right: 22,
                            bottom: 22,
                            child: VeeraFloatingButton(state: state),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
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
                      child: _PopupBackgroundLock(
                        child: IndexedStack(index: idx, children: [for (final i in vis) _page(i)]),
                      ),
                    ),
                  ),
                ),
              ),
              if (state.isCustomer || state.isEmployee)
                AnimatedPositioned(
                  duration: const Duration(milliseconds: 260),
                  curve: Curves.easeOutCubic,
                  right: 14,
                  bottom: MediaQuery.paddingOf(context).bottom + (_navVisible ? 88.0 : 20.0),
                  child: VeeraFloatingButton(state: state),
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

/// Compact floating capsule bottom navigation bar:
/// - Yellow-to-green gradient outer capsule border
/// - Reduced overall bar height & width
/// - Circle ring ONLY on the middle Estimator tab when selected (orange-to-yellow circular border, no yellow fill)
/// - Calculator icon outline frame in yellow when Estimator is selected
class _NavBar extends StatelessWidget {
  final int index;
  final bool dark;
  final ValueChanged<int> onTap;
  final List<(SolarIconKind, String)> items;
  const _NavBar({required this.index, required this.dark, required this.onTap, required this.items});

  IconData _glyphFor(SolarIconKind kind) {
    switch (kind) {
      case SolarIconKind.home:
        return Icons.home_outlined;
      case SolarIconKind.inverter:
        return Icons.bolt_outlined;
      case SolarIconKind.estimator:
        return Icons.calculate_outlined;
      case SolarIconKind.appliance:
        return Icons.kitchen_outlined;
      case SolarIconKind.service:
        return Icons.build_outlined;
      default:
        return Icons.circle_outlined;
    }
  }

  @override
  Widget build(BuildContext context) {
    final w = MediaQuery.sizeOf(context).width;
    final slot = w.clamp(0, 380) / items.length;
    final fs = (slot / 8.2).clamp(8.5, 10.0).toDouble();
    final activeOrange = dark ? const Color(0xFFFB923C) : const Color(0xFFEA580C);
    final activeYellowIcon = dark ? const Color(0xFFFACC15) : const Color(0xFFEAB308);
    final inactiveColor = dark ? const Color(0xFFCBD5E1) : const Color(0xFF374151);
    final barFill = dark ? const Color(0xFF111827) : Colors.white;

    const outerRimGradient = LinearGradient(
      begin: Alignment.centerLeft,
      end: Alignment.centerRight,
      colors: [
        Color(0xFFFACC15), // warm yellow
        Color(0xFF84CC16), // lime bridge
        Color(0xFF16A34A), // emerald green
      ],
    );

    const estimatorRingGradient = LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: [
        Color(0xFFF97316), // orange
        Color(0xFFF59E0B), // amber
        Color(0xFFFACC15), // yellow
      ],
    );

    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.fromLTRB(w < 360 ? 10 : (w < 380 ? 14 : 18), 0, w < 360 ? 10 : (w < 380 ? 14 : 18), 10),
        child: Center(
          heightFactor: 1,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 380),
            child: Container(
              padding: const EdgeInsets.all(1.8),
              decoration: BoxDecoration(
                gradient: outerRimGradient,
                borderRadius: BorderRadius.circular(999),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: dark ? 0.46 : 0.11),
                    blurRadius: 18,
                    offset: const Offset(0, 6),
                  ),
                ],
              ),
              child: Container(
                height: 58,
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                decoration: BoxDecoration(
                  color: barFill,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Material(
                  color: Colors.transparent,
                  child: Row(children: [
                    for (var i = 0; i < items.length; i++)
                      Expanded(
                        child: InkWell(
                          onTap: () => onTap(i),
                          borderRadius: BorderRadius.circular(999),
                          splashColor: const Color(0xFFF97316).withValues(alpha: 0.12),
                          child: _buildTabItem(
                            kind: items[i].$1,
                            label: items[i].$2,
                            selected: i == index,
                            fs: fs,
                            barFill: barFill,
                            activeOrange: activeOrange,
                            activeYellowIcon: activeYellowIcon,
                            inactiveColor: inactiveColor,
                            estimatorRingGradient: estimatorRingGradient,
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
    );
  }

  Widget _buildTabItem({
    required SolarIconKind kind,
    required String label,
    required bool selected,
    required double fs,
    required Color barFill,
    required Color activeOrange,
    required Color activeYellowIcon,
    required Color inactiveColor,
    required Gradient estimatorRingGradient,
  }) {
    final isEstimator = kind == SolarIconKind.estimator;

    if (isEstimator) {
      return Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOutCubic,
            width: 32,
            height: 32,
            padding: selected ? const EdgeInsets.all(2.0) : EdgeInsets.zero,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: selected ? estimatorRingGradient : null,
            ),
            child: Container(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: selected ? barFill : Colors.transparent,
              ),
              alignment: Alignment.center,
              child: Icon(
                _glyphFor(kind),
                size: 19,
                color: selected ? activeYellowIcon : inactiveColor,
              ),
            ),
          ),
          const SizedBox(height: 1),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            textScaler: TextScaler.noScaling,
            style: TextStyle(
              fontSize: fs,
              height: 1.0,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
              color: selected ? activeOrange : inactiveColor,
              letterSpacing: -0.1,
            ),
          ),
        ],
      );
    }

    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Icon(
          _glyphFor(kind),
          size: 20,
          color: selected ? activeOrange : inactiveColor,
        ),
        const SizedBox(height: 2),
        Flexible(
          child: Text(
            label,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            textScaler: TextScaler.noScaling,
            style: TextStyle(
              fontSize: fs,
              height: 1.05,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
              color: selected ? activeOrange : inactiveColor,
              letterSpacing: -0.1,
            ),
          ),
        ),
      ],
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
      width: MediaQuery.sizeOf(context).width >= 1160 ? 248 : 228,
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
                      label: Text(dark ? 'Light' : 'Dark', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                    ),
                  ),
                  const SizedBox(width: 6),
                  IconButton.outlined(
                    tooltip: 'Keyboard & Mouse Shortcuts (F1)',
                    onPressed: () => showDesktopShortcutsDialog(context),
                    icon: const Icon(Icons.keyboard_outlined, size: 18),
                  ),
                  const SizedBox(width: 6),
                  IconButton.outlined(
                    tooltip: 'Settings (Ctrl+,)',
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

final ValueNotifier<bool> _popupOpenNotifier = ValueNotifier<bool>(false);

class _PopupScrollLockObserver extends NavigatorObserver {
  int _popupCount = 0;

  void _update(int delta) {
    _popupCount = (_popupCount + delta).clamp(0, 100);
    final locked = _popupCount > 0;
    if (_popupOpenNotifier.value != locked) {
      _popupOpenNotifier.value = locked;
    }
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is PopupRoute) _update(1);
    super.didPush(route, previousRoute);
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is PopupRoute) _update(-1);
    super.didPop(route, previousRoute);
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is PopupRoute) _update(-1);
    super.didRemove(route, previousRoute);
  }
}

class _LockedScrollBehavior extends ScrollBehavior {
  const _LockedScrollBehavior();
  @override
  ScrollPhysics getScrollPhysics(BuildContext context) => const NeverScrollableScrollPhysics();
}

/// Freezes background scroll physics & pointer events whenever ANY popup/dialog/sheet is open.
class _PopupBackgroundLock extends StatelessWidget {
  final Widget child;
  const _PopupBackgroundLock({required this.child});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: _popupOpenNotifier,
      builder: (context, locked, _) {
        final content = locked
            ? ScrollConfiguration(
                behavior: const _LockedScrollBehavior(),
                child: child,
              )
            : child;
        return IgnorePointer(ignoring: locked, child: content);
      },
    );
  }
}
