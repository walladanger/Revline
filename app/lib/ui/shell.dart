import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart' show SystemNavigator;
import 'package:material_ui/material_ui.dart';
import 'package:obd_core/obd_core.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../data/repositories/care_repository.dart';
import '../data/repositories/drive_library.dart';
import '../data/repositories/garage_repository.dart';
import '../data/repositories/pack_repository.dart';
import '../data/services/drives/drive_io.dart' show isDesktopPlatform;
import '../data/services/frame_stats.dart';
import '../data/services/storage/data_folder.dart';
import '../data/repositories/link_repository.dart';
import '../data/repositories/settings_repository.dart';
import '../data/repositories/simulator_repository.dart';
import '../data/repositories/vehicle_repository.dart';
import '../data/services/usb_otg.dart';
import 'core/tokens.dart';
import 'core/widgets/glass_bars.dart';
import 'core/widgets/surfaces.dart';
import 'features/connect/connection_details.dart';
import 'features/record/rec_pill.dart';
import 'features/care/care_view.dart';
import 'features/codes/codes_view.dart';
import 'features/connect/connect_sheet.dart';
import 'features/connect/transport_specs.dart';
import 'features/dash/dash_view.dart';
import 'features/drives/drives_view.dart';
import 'features/link/link_view.dart';
import 'features/live/live_view.dart';
import 'features/more/more_view.dart';
import 'features/service/service_view.dart';
import 'features/settings/settings_view.dart';
import 'features/simulator/simulator_view.dart';
import 'features/storage/storage_view.dart' show moveDataFolder;
import 'features/terminal/terminal_view.dart';
import 'features/terminal/can_workspace_view.dart';
import 'features/vehicle/car_panel.dart' show carTitle;
import 'features/vehicle/vehicle_view.dart';
import 'features/settings/alarm_settings.dart';

enum Section { live, codes, vehicle, service, care, drives, dash, terminal, simulator, link, settings, more }

extension SectionX on Section {
  String get label => switch (this) {
        Section.live => 'Live',
        Section.codes => 'Codes',
        Section.vehicle => 'Vehicle',
        Section.service => 'Service',
        Section.care => 'Care',
        Section.drives => 'Drives',
        Section.dash => 'Dash',
        Section.terminal => isDesktopPlatform ? 'CAN workspace' : 'Terminal',
        Section.simulator => 'Simulator',
        Section.link => 'Link',
        Section.settings => 'Settings',
        Section.more => 'More',
      };
  IconData get icon => switch (this) {
        Section.live => Icons.speed_rounded,
        Section.codes => Icons.warning_amber_rounded,
        Section.vehicle => Icons.directions_car_filled_rounded,
        Section.service => Icons.handyman_rounded,
        Section.care => Icons.build_rounded,
        Section.drives => Icons.stacked_line_chart_rounded,
        Section.dash => Icons.dashboard_customize_rounded,
        Section.terminal => isDesktopPlatform ? Icons.hub_rounded : Icons.terminal_rounded,
        Section.simulator => Icons.science_rounded,
        Section.link => Icons.devices_rounded,
        Section.settings => Icons.tune_rounded,
        Section.more => Icons.apps_rounded,
      };

  /// Thin line icons used by the Studio sidebar (efi2000 style).
  IconData get outlinedIcon => switch (this) {
        Section.live => Icons.speed_outlined,
        Section.codes => Icons.warning_amber_outlined,
        Section.vehicle => Icons.directions_car_outlined,
        Section.service => Icons.handyman_outlined,
        Section.care => Icons.build_outlined,
        Section.drives => Icons.stacked_line_chart_outlined,
        Section.dash => Icons.dashboard_outlined,
        Section.terminal => isDesktopPlatform ? Icons.hub_outlined : Icons.terminal_outlined,
        Section.simulator => Icons.science_outlined,
        Section.link => Icons.devices_outlined,
        Section.settings => Icons.tune_outlined,
        Section.more => Icons.apps_outlined,
      };
}

class ShellNav extends InheritedWidget {
  const ShellNav({super.key, required this.go, required super.child});
  final void Function(Section) go;
  static ShellNav of(BuildContext c) => c.dependOnInheritedWidgetOfExactType<ShellNav>()!;
  @override
  bool updateShouldNotify(ShellNav old) => false;
}

class Shell extends StatefulWidget {
  const Shell({super.key});
  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  static final _ui = RevLog.of('ui');
  Section current = Section.live;

  /// Sections visited before [current], oldest first (phone back history,
  /// Warwick 2026-12-13: "I currently have no way of going back to the last
  /// screen"). A section opened again moves to the end instead of repeating.
  final _history = <Section>[];
  static const _maxHistory = 20;
  DateTime? _exitArmedAt;
  final _headerKey = GlobalKey<_HeaderState>();

  void _go(Section s) {
    if (s == current) return;
    _ui.fine('section: ${current.name} → ${s.name}');
    setState(() {
      _history
        ..remove(current)
        ..remove(s)
        ..add(current);
      if (_history.length > _maxHistory) _history.removeAt(0);
      current = s;
    });
  }

  bool get _canGoBack => _history.isNotEmpty;

  /// The bar's ← and the phone's back button: back one section.
  void _back() {
    if (!_canGoBack) return;
    final to = _history.removeLast();
    _ui.fine('back: ${current.name} → ${to.name}');
    setState(() => current = to);
  }

  /// Phone back with nothing to go back to: a second press within 2 s leaves.
  void _onSystemBack() {
    // An open connection-details panel closes first.
    final header = _headerKey.currentState;
    if (header != null && header._open) {
      header._hide();
      return;
    }
    if (_canGoBack) {
      _back();
      return;
    }
    final now = DateTime.now();
    final armed = _exitArmedAt;
    if (armed != null && now.difference(armed) < const Duration(seconds: 2)) {
      SystemNavigator.pop();
      return;
    }
    _exitArmedAt = now;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(
      key: ValueKey('pressBackToExit'),
      duration: Duration(seconds: 2),
      content: Text('Press back again to exit'),
    ));
  }
  bool _wake = false;
  StreamSubscription<OtgDevice>? _usbAttach;

  @override
  void initState() {
    super.initState();
    // Android: an OBD adapter plugged in over OTG offers a one-tap connect.
    UsbOtg.ready().then((ok) {
      if (ok && mounted) _usbAttach = UsbOtg.attached.listen(_onUsbAttached);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_ownFolderNotice()));
  }

  /// Android, once: the data folder is one of Revline's own folders, which
  /// Android deletes with the app; offer the move to Documents. Waits for a
  /// later launch while a recording is running.
  Future<void> _ownFolderNotice() async {
    final f = context.read<DataFolder?>();
    if (f == null || f.ownFolderNoticeShown || !await f.rootDeletedOnUninstall()) return;
    if (!mounted || context.read<VehicleRepository>().logging) return;
    await f.markOwnFolderNoticeShown();
    if (!mounted) return;
    _ui.info('own-folder notice: ${f.root}');
    final move = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        key: const ValueKey('ownFolderNotice'),
        title: const Text('Your files are in Revline’s own folder'),
        content: Text(
          '${f.root}\n\n'
          'Android deletes this folder if Revline is uninstalled (for example to install a build signed '
          'with a different key), and your drives, logs and packs go with it.\n\n'
          'Move them to Documents/Revline, where they stay? You can change this later in Settings → Storage.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Keep here')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Move to Documents')),
        ],
      ),
    );
    _ui.info('own-folder notice: ${move == true ? 'move to Documents' : 'keep'}');
    if (move != true || !mounted) return;
    final docs = await f.documentsChoice();
    if (!mounted) return;
    if (docs == null || !docs.writable) {
      final why = docs?.whyNot;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
        duration: const Duration(seconds: 10),
        content: Text("Documents can't be used on this phone${why == null ? '' : ' ($why)'}. "
            'Settings → Storage lists the other places.'),
      ));
      return;
    }
    await moveDataFolder(context, docs.path, move: true);
  }

  @override
  void dispose() {
    _usbAttach?.cancel();
    super.dispose();
  }

  Future<void> _onUsbAttached(OtgDevice d) async {
    final v = context.read<VehicleRepository>();
    if (!mounted || !d.supported || v.state == ConnState.connected || v.state == ConnState.connecting || v.waitingForCar) return;
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    final b = prefs.getInt('baudChoice');
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
      content: Text('${d.label} plugged in'),
      duration: const Duration(seconds: 8),
      action: SnackBarAction(
        label: 'Connect',
        onPressed: () => v.connect(otgSpec(d, repo: v, prefs: prefs, baud: baudChoices.contains(b) ? b : null)),
      ),
    ));
  }
  static final wide = [
    Section.live, Section.codes, Section.vehicle, Section.service, Section.care,
    Section.drives, Section.dash, if (isDesktopPlatform) Section.terminal,
    Section.simulator, Section.link, Section.settings,
  ];
  /// Phone bar: Care opens from the car on Vehicle; the last slot is ← (back).
  static const narrow = [Section.live, Section.codes, Section.vehicle, Section.more];

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final keepOn = context.select<SettingsRepository, bool>((s) => s.keepScreenOn);
    final connected = context.select<VehicleRepository, bool>((v) => v.isConnected);
    final wantWake = keepOn && connected;
    if (wantWake != _wake) {
      _wake = wantWake;
      // Fire-and-forget; some platforms (tests, Linux) have no wakelock.
      WakelockPlus.toggle(enable: wantWake).catchError((Object _) {});
    }
    // A recording that stopped on its own says so once.
    if (context.select<VehicleRepository, bool>((v) => v.autoStopNote != null)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final note = context.read<VehicleRepository>().takeAutoStopNote();
        if (note == null) return;
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
          key: const ValueKey('autoStopNote'),
          duration: const Duration(seconds: 10),
          content: Text('$note The drive is saved in Drives.'),
        ));
      });
    }

    final body = _page(current);
    // The phone's back button (any width: phones in landscape and tablets get
    // the wide layout) goes back a section instead of leaving the app.
    return ShellNav(
      go: _go,
      child: PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _onSystemBack();
        },
        child: LayoutBuilder(builder: (context, c) {
        final isWide = c.maxWidth >= 640;
        final items = isWide ? wide : narrow;
        // On the phone Care belongs to Vehicle; other pages without a bar slot sit under More.
        final shown = !isWide && current == Section.care ? Section.vehicle : current;
        final sel = items.contains(shown) ? items.indexOf(shown) : items.length - 1;
        final codes = context.select<VehicleRepository, int>((v) => v.dtcs.length);
        final care = context.select<CareRepository, int>((c) => c.attentionCount);
        Widget badge(Section s, Widget icon) {
          // The phone has no Care slot: Vehicle carries its count.
          final careSlot = isWide ? Section.care : Section.vehicle;
          final n = s == Section.codes ? codes : (s == careSlot ? care : 0);
          return n == 0 ? icon : Badge(label: Text('$n', style: TextStyle(color: t.mono ? t.text : Colors.white)), backgroundColor: t.mono ? t.surfaceHigh : t.danger, child: icon);
        }

        // See-through bars (Settings → Behaviour): the page fills the screen
        // and scrolls under a blurred header and bottom bar. Pages that pad
        // their lists with BarInsets scroll under; the rest sit clear of them.
        final glass = context.select<SettingsRepository, bool>((s) => s.glassBars);
        // What the bars cost is measured on Live, the screen that redraws most.
        FrameStats.instance
          ..glassOn = glass
          ..measuring = current == Section.live;
        const scrollers = {
          Section.live, Section.codes, Section.vehicle, Section.care, Section.settings,
          Section.more, Section.service, Section.simulator, Section.link,
        };
        SimulatorRepository? simRepo;
        try {
          simRepo = Provider.of<SimulatorRepository?>(context);
        } catch (_) {
          simRepo = null;
        }
        final simBar = simRepo != null && simRepo.hasActiveWork ? SimulatorSessionBar(repo: simRepo) : null;
        final header = current == Section.dash && simBar == null
            ? null
            : Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (current != Section.dash) ...[_Header(key: _headerKey, section: current), const AlarmBanner()],
                  ?simBar,
                ],
              );
        Widget frame({Widget? bottom}) => glass
            ? GlassFrame(header: header, bottom: bottom, body: body, scrollsUnder: scrollers.contains(current))
            : SafeArea(
                child: Column(children: [
                  ?header,
                  Expanded(child: body),
                ]),
              );
        final content = frame();
        if (isWide && t.isStudio && c.maxWidth >= 900) {
          return Scaffold(
            backgroundColor: Colors.transparent,
            body: Backdrop(
              child: Row(children: [
                _StudioSidebar(
                  items: items,
                  current: current,
                  badgeFor: (s) => s == Section.codes ? codes : (s == Section.care ? care : 0),
                  onSelect: _go,
                ),
                Expanded(child: content),
              ]),
            ),
          );
        }
        if (isWide) {
          final extended = t.extendedRail && c.maxWidth >= 1000;
          return Scaffold(
            backgroundColor: Colors.transparent,
            body: Backdrop(
              child: Row(children: [
                Container(
                  decoration: BoxDecoration(
                    color: t.brightness == Brightness.light ? t.surface : (t.glass ? Colors.white.withValues(alpha: 0.04) : t.surface.withValues(alpha: 0.6)),
                    border: Border(right: BorderSide(color: t.outline)),
                  ),
                  child: SafeArea(
                    right: false,
                    child: NavigationRail(
                      extended: extended,
                      minExtendedWidth: 210,
                      labelType: extended ? NavigationRailLabelType.none : NavigationRailLabelType.all,
                      leading: Padding(
                        padding: const EdgeInsets.fromLTRB(8, 8, 8, 16),
                        child: _Brand(extended: extended),
                      ),
                      selectedIndex: sel,
                      onDestinationSelected: (i) => _go(items[i]),
                      destinations: [
                        for (final s in items)
                          NavigationRailDestination(icon: badge(s, Icon(s.icon)), label: Text(s.label)),
                      ],
                    ),
                  ),
                ),
                Expanded(child: content),
              ]),
            ),
          );
        }
        final nav = NavigationBar(
          height: 66,
          selectedIndex: sel,
          // See-through: the blur and tint behind it come from GlassFrame.
          backgroundColor: glass ? Colors.transparent : null,
          elevation: glass ? 0 : null,
          shadowColor: glass ? Colors.transparent : null,
          surfaceTintColor: glass ? Colors.transparent : null,
          onDestinationSelected: (i) => i < items.length ? _go(items[i]) : _back(),
          destinations: [
            for (final s in items) NavigationDestination(icon: badge(s, Icon(s.icon)), label: s.label),
            NavigationDestination(
              key: const ValueKey('nav:back'),
              enabled: _canGoBack,
              icon: const Icon(Icons.arrow_back_rounded),
              label: 'Back',
              tooltip: 'Back to the last screen',
            ),
          ],
        );
        final phone = glass
            ? Scaffold(
                backgroundColor: Colors.transparent,
                body: Backdrop(child: frame(bottom: nav)),
              )
            : Scaffold(
                backgroundColor: Colors.transparent,
                body: Backdrop(child: content),
                bottomNavigationBar: nav,
              );
        return phone;
      }),
      ),
    );
  }

  Widget _page(Section s) => switch (s) {
        Section.live => const LiveView(),
        Section.codes => const CodesView(),
        Section.vehicle => const VehicleView(),
        Section.service => const ServiceView(),
        Section.care => const CareView(),
        Section.drives => const DrivesView(),
        Section.dash => const DashView(),
        Section.terminal => isDesktopPlatform ? const CanWorkspaceView() : const TerminalView(),
        Section.simulator => const SimulatorView(),
        Section.link => const LinkView(),
        Section.settings => const SettingsView(),
        Section.more => const MoreView(),
      };
}

class _Brand extends StatelessWidget {
  const _Brand({required this.extended});
  final bool extended;
  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    // The Flutter logo stands in until Revline has its own icon (same as the
    // launcher and window icons).
    final logo = Container(
      key: const ValueKey('brand:logo'),
      width: 38,
      height: 38,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: t.surfaceHigh,
        borderRadius: BorderRadius.circular(t.radius * 0.5),
        boxShadow: t.glass ? [BoxShadow(color: t.accent.withValues(alpha: 0.5), blurRadius: 14)] : null,
      ),
      child: const FlutterLogo(size: 26),
    );
    if (!extended) return logo;
    return Row(children: [
      logo,
      const SizedBox(width: 10),
      Flexible(child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        Text('Revline', style: TextStyle(color: t.text, fontWeight: FontWeight.w800, fontSize: 17)),
        Text(t.isStudio ? 'OBD2 scanner' : 'OBD scanner', style: TextStyle(color: t.muted, fontSize: 12)),
      ])),
    ]);
  }
}

/// Connection status strip: dot · adapter · protocol | voltage | REC | connect.
///
/// Tapping the adapter / protocol area while an adapter is connected (or
/// connecting) drops down every connection detail under the bar; tapping it
/// with nothing connected opens Connect. The panel floats over the page in
/// the app's overlay, so the bar's height (which the see-through bars
/// measure) never changes.
class _Header extends StatefulWidget {
  const _Header({super.key, required this.section});

  /// The page on screen; the panel closes when it changes.
  final Section section;

  @override
  State<_Header> createState() => _HeaderState();
}

class _HeaderState extends State<_Header> with SingleTickerProviderStateMixin {
  final _portal = OverlayPortalController();
  final _barKey = GlobalKey();
  late final AnimationController _anim = AnimationController(vsync: this, duration: const Duration(milliseconds: 160));

  bool get _open => _portal.isShowing;
  bool get _reduceMotion => MediaQuery.maybeDisableAnimationsOf(context) ?? false;

  static bool _expandable(ConnState s) =>
      s == ConnState.connected ||
      s == ConnState.connecting ||
      s == ConnState.reconnecting ||
      s == ConnState.waitingForCar;

  void _show() {
    _portal.show();
    if (_reduceMotion) {
      _anim.value = 1;
    } else {
      _anim.forward(from: 0);
    }
    setState(() {});
  }

  void _hide({bool animate = true}) {
    if (!_portal.isShowing) return;
    if (!animate || _reduceMotion) {
      _anim.value = 0;
      _portal.hide();
      if (mounted) setState(() {});
      return;
    }
    _anim.reverse().whenCompleteOrCancel(() {
      if (mounted && _anim.isDismissed && _portal.isShowing) setState(_portal.hide);
    });
    setState(() {});
  }

  void _onTitleTap(VehicleRepository v) {
    if (!_expandable(v.state)) {
      _hide(animate: false);
      showConnectSheet(context);
    } else if (_open) {
      _hide();
    } else {
      _show();
    }
  }

  void _carDetails() {
    _hide(animate: false);
    final garage = context.read<GarageRepository?>();
    final id = garage?.connectedId ?? garage?.loadedId;
    if (garage != null && id != null) {
      garage.load(id);
      garage.setOpen(id, true);
      garage.requestTab(id, 3);
    }
    ShellNav.of(context).go(Section.vehicle);
  }

  @override
  void didUpdateWidget(_Header old) {
    super.didUpdateWidget(old);
    if (old.section != widget.section) _hide(animate: false);
  }

  @override
  void dispose() {
    _anim.dispose();
    super.dispose();
  }

  Widget _overlay(BuildContext context) {
    final box = _barKey.currentContext?.findRenderObject() as RenderBox?;
    final over = Overlay.maybeOf(context)?.context.findRenderObject() as RenderBox?;
    if (box == null || over == null || !box.hasSize || !over.hasSize) return const SizedBox.shrink();
    final rect = over.globalToLocal(box.localToGlobal(Offset.zero)) & box.size;
    final top = rect.bottom + 2;
    final width = math.min(rect.width - 16, 560.0);
    final maxHeight = math.max(160.0, over.size.height - top - 84);
    final curved = CurvedAnimation(parent: _anim, curve: Curves.easeOutCubic, reverseCurve: Curves.easeInCubic);
    return Stack(
      children: [
        // Tap anywhere below the bar to close. The bar itself stays live, so
        // tapping it again closes, and REC / disconnect still work.
        Positioned(
          left: 0,
          right: 0,
          top: rect.bottom,
          bottom: 0,
          child: GestureDetector(
            key: const ValueKey('details-barrier'),
            behavior: HitTestBehavior.opaque,
            onTap: _hide,
          ),
        ),
        Positioned(
          left: rect.left + 8,
          top: top,
          width: width,
          child: FadeTransition(
            opacity: curved,
            child: SlideTransition(
              position: Tween(begin: const Offset(0, -0.04), end: Offset.zero).animate(curved),
              child: ConstrainedBox(
                constraints: BoxConstraints(maxHeight: maxHeight),
                child: ConnectionDetailsPanel(
                  key: const ValueKey('details-panel'),
                  onAdapterSettings: () {
                    _hide(animate: false);
                    showConnectSheet(context);
                  },
                  onCarDetails: _carDetails,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final v = context.watch<VehicleRepository>();
    final linked = context.select<LinkRepository, bool>((l) => l.linked);
    // With see-through bars the blur behind the header's lower line is light,
    // so its text gets a soft halo in the background colour to stay readable.
    final glass = context.select<SettingsRepository, bool>((s) => s.glassBars);
    final halo = glass
        ? [Shadow(color: t.bg.withValues(alpha: 0.9), blurRadius: 10), Shadow(color: t.bg.withValues(alpha: 0.7), blurRadius: 3)]
        : null;
    final expandable = _expandable(v.state);
    if (_open && !expandable) {
      // Disconnected or failed while open.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _hide(animate: false);
      });
    }
    final dotColor = switch (v.state) {
      ConnState.connected => t.ok,
      ConnState.connecting || ConnState.reconnecting || ConnState.waitingForCar => t.warn,
      ConnState.failed => t.danger,
      ConnState.idle => t.muted,
    };
    // Not connected: name the loaded garage car, so it's clear which car
    // Care and Codes are showing.
    final loaded = context.watch<GarageRepository?>()?.loaded;
    final packs = context.watch<PackRepository?>();
    final title = v.state == ConnState.idle
        ? (loaded != null && packs != null ? carTitle(packs, loaded) : 'Not connected')
        : v.adapterName;
    final rawSub = v.state == ConnState.failed
        ? (v.error ?? v.status)
        : (v.state == ConnState.idle && loaded == null ? 'Tap to connect an adapter' : v.status);
    // Connected: the status is the protocol; the bar shows its short form,
    // the panel the full name.
    final sub = v.isConnected ? shortProtocol(rawSub) : rawSub;
    final idle = v.state == ConnState.idle || v.state == ConnState.failed;
    final chevron = expandable
        ? Icon(
            _open ? Icons.expand_less_rounded : Icons.expand_more_rounded,
            size: 18,
            color: _open ? t.accent : t.muted,
          )
        : null;
    final showRec = v.isConnected || v.logging;

    Widget bar;
    if (t.isStudio) {
      // Phone widths: drop the Hz readout and use an icon for connect, so the
      // row fits next to the Record pill.
      bar = LayoutBuilder(
        builder: (context, c) {
          final narrow = c.maxWidth < 560;
          return Padding(
            padding: EdgeInsets.fromLTRB(narrow ? 12 : 20, 12, narrow ? 4 : 16, 6),
            child: Row(
              children: [
                _StudioRecordPill(v: v),
                const SizedBox(width: 16),
                Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(color: dotColor, shape: BoxShape.circle),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: InkWell(
                    key: const ValueKey('header-details'),
                    onTap: () => _onTitleTap(v),
                    child: Row(
                      children: [
                        Flexible(
                          child: Text.rich(
                            TextSpan(
                              children: [
                                TextSpan(
                                  text: title,
                                  style: TextStyle(color: t.text, fontWeight: FontWeight.w600),
                                ),
                                TextSpan(
                                  text: '  $sub',
                                  style: TextStyle(color: t.muted),
                                ),
                              ],
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 14),
                          ),
                        ),
                        if (chevron != null) ...[const SizedBox(width: 2), chevron],
                      ],
                    ),
                  ),
                ),
                if (linked) ...[
                  Pill(label: 'Linked', icon: Icons.devices_rounded, color: t.accent2),
                  const SizedBox(width: 8),
                ],
                if (v.isConnected && v.hz > 0 && !narrow) ...[
                  Text('${v.hz.toStringAsFixed(1)} Hz', style: t.number(12, color: t.muted)),
                  const SizedBox(width: 10),
                ],
                if (v.voltage != null) ...[
                  Pill(label: '${v.voltage!.toStringAsFixed(1)} V', color: v.voltage! < 11.8 ? t.warn : t.accent),
                  SizedBox(width: narrow ? 2 : 10),
                ],
                if (narrow)
                  IconButton(
                    tooltip: idle ? 'Connect' : 'Disconnect',
                    onPressed: () => idle ? showConnectSheet(context) : v.disconnect(reason: DisconnectBy.topBar),
                    icon: Icon(
                      idle ? Icons.power_settings_new_rounded : Icons.close_rounded,
                      color: idle ? t.selection : t.muted,
                    ),
                  )
                else
                  OutlinedButton(
                    onPressed: () => idle ? showConnectSheet(context) : v.disconnect(reason: DisconnectBy.topBar),
                    child: Text(idle ? 'Connect' : 'Disconnect'),
                  ),
              ],
            ),
          );
        },
      );
    } else {
      bar = LayoutBuilder(
        builder: (context, c) {
          // Phone widths: the Hz readout moves into the details panel, so the
          // protocol and the REC pill have room.
          final narrow = c.maxWidth < 560;
          return Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 12, 4),
            child: Row(
              children: [
                Container(
                  width: 10,
                  height: 10,
                  decoration: BoxDecoration(color: dotColor, shape: BoxShape.circle),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: InkWell(
                    key: const ValueKey('header-details'),
                    borderRadius: BorderRadius.circular(8),
                    onTap: () => _onTitleTap(v),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: t.text, fontSize: 18, fontWeight: FontWeight.w600, shadows: halo),
                        ),
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                sub,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(color: _open ? t.accent : t.muted, fontSize: 13, shadows: halo),
                              ),
                            ),
                            if (chevron != null) ...[const SizedBox(width: 2), chevron],
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
                if (linked) ...[
                  Pill(label: 'Linked', icon: Icons.devices_rounded, color: t.accent2),
                  const SizedBox(width: 6),
                ],
                if (v.isConnected && v.hz > 0 && !narrow) ...[
                  Text('${v.hz.toStringAsFixed(1)} Hz', style: t.number(12, color: t.muted)),
                  const SizedBox(width: 8),
                ],
                if (v.voltage != null) ...[
                  Pill(label: '${v.voltage!.toStringAsFixed(1)} V', color: v.voltage! < 11.8 ? t.warn : t.accent),
                  const SizedBox(width: 8),
                ],
                if (showRec)
                  RecPill(v: v, onStart: () => startGaugeLog(context, v), onStop: () => stopLogAndOffer(context, v)),
                IconButton(
                  tooltip: idle ? 'Connect' : 'Disconnect',
                  onPressed: () => idle ? showConnectSheet(context) : v.disconnect(reason: DisconnectBy.topBar),
                  icon: Icon(
                    idle ? Icons.power_settings_new_rounded : Icons.close_rounded,
                    color: idle ? t.accent : t.muted,
                  ),
                ),
              ],
            ),
          );
        },
      );
    }
    return OverlayPortal(
      controller: _portal,
      overlayChildBuilder: _overlay,
      child: KeyedSubtree(key: _barKey, child: bar),
    );
  }
}

/// Start a CSV log of the gauges on screen (plus RPM), or of every supported sensor.
void startGaugeLog(BuildContext context, VehicleRepository v, {bool allSensors = false}) {
  final s = context.read<SettingsRepository>();
  final ids = allSensors ? {for (final p in pidTable) p.pid} : {0x0C, ...s.slots.map((x) => x.pid)};
  v.startLog([for (final id in ids) if (v.supported.isEmpty || v.supported.contains(id)) ?pidById[id]], s.unitsHelper);
}

/// Stop recording and offer the drive: open it (desktop) or share it (phone).
Future<void> stopLogAndOffer(BuildContext context, VehicleRepository v) async {
  final csv = await v.stopLog();
  if (!context.mounted) return;
  final drive = v.sessionPath;
  final lib = context.read<DriveLibrary>();
  final go = ShellNav.of(context).go;
  final real = drive != null && !drive.startsWith('(');
  final csvReal = csv != null && !csv.startsWith('(');
  void share(String p) => SharePlus.instance.share(ShareParams(files: [XFile(p)]));
  await lib.refresh();
  if (!context.mounted) return;
  final messenger = ScaffoldMessenger.of(context);
  messenger.showSnackBar(SnackBar(
    duration: const Duration(seconds: 8),
    content: Row(children: [
      Expanded(
        child: Text(real
            ? 'Drive saved${v.sessionError != null ? ' (CSV only: ${v.sessionError})' : ''}'
            : 'Log saved: ${csv ?? '(memory)'}'),
      ),
      if (real && isDesktopPlatform)
        TextButton(
          onPressed: () {
            messenger.hideCurrentSnackBar();
            lib.open(drive);
            go(Section.drives);
          },
          child: const Text('Open'),
        ),
      if (real && !isDesktopPlatform) TextButton(onPressed: () => share(drive), child: const Text('Share drive')),
      if (csvReal) TextButton(onPressed: () => share(csv), child: const Text('CSV')),
    ]),
  ));
}

/// efi2000-style split pill: "● Record | ▾". Greyed out until an adapter is connected.
class _StudioRecordPill extends StatelessWidget {
  const _StudioRecordPill({required this.v});
  final VehicleRepository v;

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final enabled = v.isConnected;
    final rec = v.logging;
    final fg = !enabled ? t.muted : (rec ? t.danger : t.text);
    final bg = rec ? t.danger.withValues(alpha: 0.10) : t.surfaceHigh;
    final shape = const StadiumBorder();
    // Same slow red glow as the REC pill while recording.
    return RecGlow(
      on: rec,
      child: Material(
        color: bg,
        shape: shape,
        clipBehavior: Clip.antiAlias,
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          InkWell(
            onTap: !enabled ? null : () => rec ? stopLogAndOffer(context, v) : startGaugeLog(context, v),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 9, 12, 9),
              child: Row(children: [
                Icon(Icons.circle, size: 11, color: rec ? t.danger : (enabled ? t.text.withValues(alpha: 0.75) : t.muted)),
                const SizedBox(width: 8),
                Text(rec ? 'Stop · ${v.logRows} rows' : 'Record',
                    style: TextStyle(color: fg, fontWeight: FontWeight.w500, fontSize: 14)),
              ]),
            ),
          ),
          Container(width: 1, height: 22, color: t.outline),
          PopupMenuButton<String>(
            enabled: enabled && !rec,
            tooltip: 'Recording options',
            position: PopupMenuPosition.under,
            onSelected: (k) => startGaugeLog(context, v, allSensors: k == 'all'),
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'gauges', child: Text('Record the gauges on screen')),
              PopupMenuItem(value: 'all', child: Text('Record every supported sensor')),
            ],
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
              child: Icon(Icons.keyboard_arrow_down_rounded, size: 20, color: fg),
            ),
          ),
        ]),
      ),
    );
  }
}

/// Labelled sidebar with outline icons; the selected row is a pill with an accent
/// outline and a tinted icon disc, as in the efi2000 scanner.
class _StudioSidebar extends StatelessWidget {
  const _StudioSidebar({required this.items, required this.current, required this.onSelect, required this.badgeFor});
  final List<Section> items;
  final Section current;
  final void Function(Section) onSelect;
  final int Function(Section) badgeFor;

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    return Container(
      width: 216,
      decoration: BoxDecoration(color: t.surface, border: Border(right: BorderSide(color: t.outline))),
      child: SafeArea(
        right: false,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Padding(padding: EdgeInsets.fromLTRB(16, 14, 12, 26), child: _Brand(extended: true)),
          for (final s in items) _StudioNavItem(section: s, selected: s == current, badge: badgeFor(s), onTap: () => onSelect(s)),
          const Spacer(),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 0, 12, 14),
            child: Text('Local-first · no account', style: TextStyle(color: t.muted, fontSize: 12)),
          ),
        ]),
      ),
    );
  }
}

class _StudioNavItem extends StatelessWidget {
  const _StudioNavItem({required this.section, required this.selected, required this.badge, required this.onTap});
  final Section section;
  final bool selected;
  final int badge;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      child: Semantics(
        selected: selected,
        button: true,
        label: section.label,
        child: Material(
          color: Colors.transparent,
          shape: StadiumBorder(side: selected ? BorderSide(color: t.selection, width: 1.6) : BorderSide.none),
          child: InkWell(
            customBorder: const StadiumBorder(),
            onTap: onTap,
            child: SizedBox(
              height: 46,
              child: Row(children: [
                const SizedBox(width: 6),
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: selected ? t.selection.withValues(alpha: 0.10) : Colors.transparent,
                  ),
                  child: Icon(section.outlinedIcon, size: 21, color: selected ? t.selection : t.text.withValues(alpha: 0.78)),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(section.label,
                      style: TextStyle(color: t.text, fontSize: 15, fontWeight: selected ? FontWeight.w600 : FontWeight.w400)),
                ),
                if (badge > 0)
                  Container(
                    margin: const EdgeInsets.only(right: 12),
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                    decoration: BoxDecoration(color: t.mono ? t.surfaceHigh : t.danger, borderRadius: BorderRadius.circular(99)),
                    child: Text('$badge',
                        style: TextStyle(color: t.mono ? t.text : Colors.white, fontSize: 11, fontWeight: FontWeight.w700)),
                  ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}
