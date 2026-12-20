import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'theme.dart';

bool get isDesktopPlatform =>
    kIsWeb ||
    defaultTargetPlatform == TargetPlatform.windows ||
    defaultTargetPlatform == TargetPlatform.linux ||
    defaultTargetPlatform == TargetPlatform.macOS;

bool get isWindowsPlatform =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;

/// Global scroll behavior enabling mouse click-drag, laptop trackpad two-finger
/// scroll, stylus, and touch scrolling across all lists, tabs, and tables.
class SolarScrollBehavior extends MaterialScrollBehavior {
  const SolarScrollBehavior();

  @override
  Set<PointerDeviceKind> get dragDevices => const {
        PointerDeviceKind.touch,
        PointerDeviceKind.mouse,
        PointerDeviceKind.trackpad,
        PointerDeviceKind.stylus,
        PointerDeviceKind.invertedStylus,
        PointerDeviceKind.unknown,
      };

  @override
  Widget buildScrollbar(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) {
    if (!isDesktopPlatform) {
      return super.buildScrollbar(context, child, details);
    }
    // Only show interactive auto-scrollbar when a controller is available
    // so horizontal nested views never hit a missing ScrollPosition error.
    if (details.controller == null) {
      return child;
    }
    return Scrollbar(
      controller: details.controller,
      thumbVisibility: false,
      trackVisibility: false,
      interactive: true,
      thickness: 8,
      radius: const Radius.circular(8),
      notificationPredicate: (n) => n.depth == 0,
      child: child,
    );
  }
}

/// Wraps a horizontal scrollable view so Windows mouse & touchpad users can:
/// - Scroll horizontally with Shift + Mouse Wheel
/// - Scroll natively with two-finger horizontal trackpad swipe
/// - Click-drag with left mouse button
/// - Drag the interactive horizontal scrollbar thumb
class DesktopWheelHorizontalScroll extends StatefulWidget {
  final Widget child;
  final EdgeInsetsGeometry? padding;
  final bool showScrollbarOnDesktop;

  const DesktopWheelHorizontalScroll({
    super.key,
    required this.child,
    this.padding,
    this.showScrollbarOnDesktop = true,
  });

  @override
  State<DesktopWheelHorizontalScroll> createState() =>
      _DesktopWheelHorizontalScrollState();
}

class _DesktopWheelHorizontalScrollState
    extends State<DesktopWheelHorizontalScroll> {
  final ScrollController _controller = ScrollController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _onPointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent || !_controller.hasClients) return;
    final shiftHeld = HardwareKeyboard.instance.isShiftPressed;
    final dx = event.scrollDelta.dx;
    final dy = event.scrollDelta.dy;
    double delta = 0;
    if (dx.abs() > 0.1) {
      delta = dx;
    } else if (shiftHeld && dy.abs() > 0.1) {
      delta = dy;
    }
    if (delta == 0) return;
    final pos = _controller.position;
    final target = (pos.pixels + delta).clamp(pos.minScrollExtent, pos.maxScrollExtent);
    if ((target - pos.pixels).abs() > 0.5) {
      _controller.jumpTo(target);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scroll = SingleChildScrollView(
      controller: _controller,
      scrollDirection: Axis.horizontal,
      padding: widget.padding,
      child: widget.child,
    );
    final listener = Listener(
      onPointerSignal: _onPointerSignal,
      child: scroll,
    );
    if (isDesktopPlatform && widget.showScrollbarOnDesktop) {
      return Scrollbar(
        controller: _controller,
        thumbVisibility: true,
        interactive: true,
        thickness: 7,
        radius: const Radius.circular(8),
        child: Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: listener,
        ),
      );
    }
    return listener;
  }
}

/// Checks whether the user is currently typing inside a text field so global
/// keyboard shortcuts never interfere with normal typing or cursor movement.
bool _isEditingText() {
  final focus = FocusManager.instance.primaryFocus;
  final ctx = focus?.context;
  if (ctx == null) return false;
  if (ctx.widget is EditableText) return true;
  return ctx.findAncestorWidgetOfExactType<EditableText>() != null;
}

/// Adds full Windows/Desktop keyboard navigation (tab shortcuts, refresh, theme,
/// settings, zoom, help cheat-sheet, Escape to close, and smooth arrow/PageUp/
/// PageDown/Home/End scrolling).
class DesktopKeyboardHost extends StatefulWidget {
  final Widget child;
  final List<int> visibleTabs;
  final ValueChanged<int>? onSelectTab;
  final VoidCallback? onRefresh;
  final VoidCallback? onToggleTheme;
  final VoidCallback? onOpenSettings;
  final ValueChanged<double>? onAdjustZoom;
  final VoidCallback? onResetZoom;

  const DesktopKeyboardHost({
    super.key,
    required this.child,
    this.visibleTabs = const [],
    this.onSelectTab,
    this.onRefresh,
    this.onToggleTheme,
    this.onOpenSettings,
    this.onAdjustZoom,
    this.onResetZoom,
  });

  @override
  State<DesktopKeyboardHost> createState() => _DesktopKeyboardHostState();
}

class _DesktopKeyboardHostState extends State<DesktopKeyboardHost> {
  final FocusNode _focusNode = FocusNode(debugLabel: 'DesktopKeyboardHost');

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_handleKeyEvent);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_handleKeyEvent);
    _focusNode.dispose();
    super.dispose();
  }

  void _scrollActiveVertically(double delta, {bool toStart = false, bool toEnd = false}) {
    final primary = PrimaryScrollController.maybeOf(context);
    if (primary != null && primary.hasClients) {
      final pos = primary.position;
      if (pos.axis == Axis.vertical) {
        final target = toStart
            ? pos.minScrollExtent
            : (toEnd ? pos.maxScrollExtent : (pos.pixels + delta).clamp(pos.minScrollExtent, pos.maxScrollExtent));
        primary.animateTo(
          target,
          duration: const Duration(milliseconds: 140),
          curve: Curves.easeOutCubic,
        );
        return;
      }
    }
    // Fallback: locate the first visible vertical Scrollable inside this subtree.
    ScrollPosition? found;
    void visit(Element el) {
      if (found != null) return;
      final w = el.widget;
      if (w is Scrollable && w.axis == Axis.vertical) {
        final st = (el as StatefulElement).state as ScrollableState;
        if (st.position.hasContentDimensions && st.position.maxScrollExtent > 0) {
          found = st.position;
          return;
        }
      }
      el.visitChildren(visit);
    }
    (context as Element).visitChildren(visit);
    final pos = found;
    if (pos == null) return;
    final target = toStart
        ? pos.minScrollExtent
        : (toEnd ? pos.maxScrollExtent : (pos.pixels + delta).clamp(pos.minScrollExtent, pos.maxScrollExtent));
    pos.animateTo(
      target,
      duration: const Duration(milliseconds: 140),
      curve: Curves.easeOutCubic,
    );
  }

  bool _handleKeyEvent(KeyEvent event) {
    if (!mounted || !isDesktopPlatform) return false;
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return false;

    final kb = HardwareKeyboard.instance;
    final ctrl = kb.isControlPressed || kb.isMetaPressed;
    final alt = kb.isAltPressed;
    final key = event.logicalKey;

    // Escape closes top popup/dialog/sheet if one exists.
    if (key == LogicalKeyboardKey.escape && event is KeyDownEvent) {
      final nav = Navigator.maybeOf(context);
      if (nav != null && nav.canPop()) {
        nav.maybePop();
        return true;
      }
      return false;
    }

    // F1 or Ctrl + / opens Keyboard & Mouse Shortcuts cheat-sheet.
    if ((key == LogicalKeyboardKey.f1 || (ctrl && key == LogicalKeyboardKey.slash)) &&
        event is KeyDownEvent) {
      showDesktopShortcutsDialog(context);
      return true;
    }

    // F5 or Ctrl + R refreshes inverters & sync data.
    if ((key == LogicalKeyboardKey.f5 || (ctrl && key == LogicalKeyboardKey.keyR)) &&
        event is KeyDownEvent &&
        widget.onRefresh != null) {
      widget.onRefresh!();
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(
          content: Text('Refreshing live solar & sync data...'),
          duration: Duration(seconds: 1),
        ),
      );
      return true;
    }

    // Ctrl + , opens Settings.
    if (ctrl && key == LogicalKeyboardKey.comma && event is KeyDownEvent && widget.onOpenSettings != null) {
      widget.onOpenSettings!();
      return true;
    }

    // Ctrl + D toggles Day / Night theme (skip while editing text).
    if (ctrl && key == LogicalKeyboardKey.keyD && event is KeyDownEvent && !_isEditingText() && widget.onToggleTheme != null) {
      widget.onToggleTheme!();
      return true;
    }

    // Ctrl + (= / +) / (-) / 0 adjusts text zoom scale.
    if (ctrl && event is KeyDownEvent) {
      if (key == LogicalKeyboardKey.equal ||
          key == LogicalKeyboardKey.numpadAdd ||
          key == LogicalKeyboardKey.add) {
        widget.onAdjustZoom?.call(0.08);
        return true;
      }
      if (key == LogicalKeyboardKey.minus ||
          key == LogicalKeyboardKey.numpadSubtract) {
        widget.onAdjustZoom?.call(-0.08);
        return true;
      }
      if (key == LogicalKeyboardKey.digit0 || key == LogicalKeyboardKey.numpad0) {
        widget.onResetZoom?.call();
        return true;
      }
    }

    // Alt + 1..5 or Ctrl + 1..5 switches workspace tabs.
    if ((alt || ctrl) && event is KeyDownEvent && widget.onSelectTab != null && widget.visibleTabs.isNotEmpty) {
      final digitKeys = [
        LogicalKeyboardKey.digit1,
        LogicalKeyboardKey.digit2,
        LogicalKeyboardKey.digit3,
        LogicalKeyboardKey.digit4,
        LogicalKeyboardKey.digit5,
      ];
      final idx = digitKeys.indexOf(key);
      if (idx >= 0 && idx < widget.visibleTabs.length) {
        widget.onSelectTab!(widget.visibleTabs[idx]);
        return true;
      }
    }

    // Only intercept navigation/scroll keys when NOT typing inside a text field
    // and no popup route is sitting on top of the shell.
    final route = ModalRoute.of(context);
    if (route != null && !route.isCurrent) return false;
    if (_isEditingText()) return false;

    if (key == LogicalKeyboardKey.pageDown) {
      final step = MediaQuery.sizeOf(context).height * 0.72;
      _scrollActiveVertically(step);
      return true;
    }
    if (key == LogicalKeyboardKey.pageUp) {
      final step = MediaQuery.sizeOf(context).height * 0.72;
      _scrollActiveVertically(-step);
      return true;
    }
    if (key == LogicalKeyboardKey.arrowDown) {
      _scrollActiveVertically(110);
      return true;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      _scrollActiveVertically(-110);
      return true;
    }
    if (key == LogicalKeyboardKey.home && (ctrl || event is KeyDownEvent)) {
      _scrollActiveVertically(0, toStart: true);
      return true;
    }
    if (key == LogicalKeyboardKey.end && (ctrl || event is KeyDownEvent)) {
      _scrollActiveVertically(0, toEnd: true);
      return true;
    }

    return false;
  }

  @override
  Widget build(BuildContext context) {
    return Focus(
      focusNode: _focusNode,
      child: widget.child,
    );
  }
}

/// Shows a clean reference dialog of Windows keyboard, mouse, and touchpad controls.
Future<void> showDesktopShortcutsDialog(BuildContext context) {
  const rows = <(String, String)>[
    ('Mouse Wheel / 2-Finger Scroll', 'Scroll any screen vertically'),
    ('Shift + Mouse Wheel', 'Scroll wide tables & chip rows sideways'),
    ('Click & Drag', 'Drag horizontal lists, cards & rooftop map'),
    ('Scrollbars', 'Drag scrollbar thumb directly on right / bottom'),
    ('Arrow Up / Down', 'Smooth vertical scrolling'),
    ('Page Up / Page Down', 'Jump one screen up or down'),
    ('Home / End', 'Jump to top or bottom of the page'),
    ('Alt + 1..5 / Ctrl + 1..5', 'Switch between workspace tabs'),
    ('F5 / Ctrl + R', 'Refresh live inverter & sync data'),
    ('Ctrl + D', 'Toggle Day / Night theme'),
    ('Ctrl + ,', 'Open Settings'),
    ('Ctrl + + / Ctrl + - / Ctrl + 0', 'Zoom text size in, out, or reset'),
    ('Esc', 'Close active dialog or bottom sheet'),
    ('F1 / Ctrl + /', 'Show this shortcuts guide'),
  ];
  return showDialog<void>(
    context: context,
    builder: (ctx) => Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520, maxHeight: 620),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(color: C.chipBlue, shape: BoxShape.circle),
                  child: Icon(Icons.keyboard_outlined, color: C.sky),
                ),
                const SizedBox(width: 12),
                const Expanded(
                  child: Text(
                    'Keyboard, Mouse & Touchpad Controls',
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                  ),
                ),
                IconButton(
                  tooltip: 'Close',
                  onPressed: () => Navigator.pop(ctx),
                  icon: const Icon(Icons.close),
                ),
              ]),
              const SizedBox(height: 10),
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: rows.length,
                  separatorBuilder: (_, __) => Divider(height: 1, color: C.line),
                  itemBuilder: (_, i) => Padding(
                    padding: const EdgeInsets.symmetric(vertical: 9),
                    child: Row(
                      children: [
                        Flexible(
                          flex: 5,
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                              decoration: BoxDecoration(
                                color: C.card2,
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(color: C.line),
                              ),
                              child: Text(
                                rows[i].$1,
                                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 11.5),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          flex: 6,
                          child: Text(
                            rows[i].$2,
                            style: TextStyle(color: C.mute, fontSize: 12.5),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: () => Navigator.pop(ctx),
                style: FilledButton.styleFrom(
                  backgroundColor: C.orange,
                  foregroundColor: Colors.white,
                  minimumSize: const Size.fromHeight(44),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                ),
                child: const Text('Got it', style: TextStyle(fontWeight: FontWeight.w800)),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
