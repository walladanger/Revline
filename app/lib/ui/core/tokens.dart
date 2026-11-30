import 'package:material_ui/material_ui.dart';

/// How a gauge card renders its value. Long-press a card to cycle.
enum GaugeStyle { arc, needle, digital, bar }

extension GaugeStyleX on GaugeStyle {
  GaugeStyle get next => GaugeStyle.values[(index + 1) % GaugeStyle.values.length];
  String get label => switch (this) {
        GaugeStyle.arc => 'Arc',
        GaugeStyle.needle => 'Needle',
        GaugeStyle.digital => 'Digital',
        GaugeStyle.bar => 'Bar',
      };
}

/// A soft glow behind a gauge's filled part: the arc fill, and the lit cells
/// of the rpm shift-light bar when [rpmBar] is set. Drawn in the fill's own
/// colour (red in the red zone).
@immutable
class GaugeGlow {
  const GaugeGlow({required this.sigma, required this.strength, required this.width, this.followsValue = false, this.rpmBar = false});

  /// Blur radius (Gaussian sigma, logical px).
  final double sigma;

  /// Opacity of the glow at full strength (0–1).
  final double strength;

  /// Width of the blurred stroke as a multiple of the fill's stroke.
  final double width;

  /// Stronger as the reading rises: a quarter of [strength] at the bottom of
  /// the scale, all of it at the top.
  final bool followsValue;

  /// Also behind the lit cells of the rpm shift-light bar.
  final bool rpmBar;

  /// Opacity at [fraction] of the scale.
  double alphaAt(double fraction) => strength * (followsValue ? 0.25 + 0.75 * fraction.clamp(0.0, 1.0) : 1.0);
}

/// Every colour/shape decision in the app comes from here. Widgets never
/// hard-code colours; switching preset restyles the whole app instantly.
@immutable
class RevTokens extends ThemeExtension<RevTokens> {
  const RevTokens({
    required this.id,
    required this.name,
    required this.blurb,
    required this.brightness,
    required this.bg,
    required this.bg2,
    required this.surface,
    required this.surfaceHigh,
    required this.outline,
    required this.text,
    required this.muted,
    required this.accent,
    required this.accent2,
    required this.ok,
    required this.warn,
    required this.danger,
    required this.radius,
    required this.borderWidth,
    required this.defaultStyle,
    this.fontFamily,
    this.glass = false,
    this.upperLabels = false,
    this.monoLabels = false,
    this.showPidTag = false,
    this.extendedRail = false,
    this.mono = false,
    this.blobs = const [],
    this.gaugeGlow,
  });

  final String id;
  final String name;
  final String blurb;
  final Brightness brightness;
  final Color bg, bg2, surface, surfaceHigh, outline, text, muted;
  final Color accent, accent2, ok, warn, danger;
  final double radius, borderWidth;
  final GaugeStyle defaultStyle;

  /// Bundled typeface for this preset (null = platform default).
  final String? fontFamily;
  /// Studio Day or Studio Night: labelled sidebar, pill tabs, flat grey slabs.
  bool get isStudio => id == 'studio' || id == 'studioNight';

  /// Neutral "base shade" mode (Studio): fills, buttons, bars and badges are greys;
  /// [accent2] is kept only for selection and links; [danger] only for real alarms
  /// (red-zone values, overdue text, destructive confirmations, recording).
  final bool mono;

  /// Colour for the selected nav item, focus rings and links.
  Color get selection => mono ? accent2 : accent;

  /// Test-only: forces a loaded font for presets that use the platform font,
  /// so golden screenshots show real text instead of placeholder boxes.
  static String? debugFontFamily;
  final bool glass, upperLabels, monoLabels, showPidTag, extendedRail;

  /// Soft colour blobs painted behind glass surfaces.
  final List<Color> blobs;

  /// Glow behind the gauges' filled parts (null = none).
  final GaugeGlow? gaugeGlow;

  Color get track => Color.alphaBlend(text.withValues(alpha: brightness == Brightness.dark ? 0.10 : 0.08), surface);

  String label(String s) => upperLabels ? s.toUpperCase() : s;

  TextStyle get labelStyle => TextStyle(
        color: muted,
        fontSize: upperLabels ? 11.5 : 13,
        fontWeight: upperLabels ? FontWeight.w700 : FontWeight.w500,
        letterSpacing: upperLabels ? 1.1 : 0.1,
        fontFamily: monoLabels ? 'monospace' : null,
      );

  TextStyle number(double size, {Color? color, FontWeight weight = FontWeight.w600}) => TextStyle(
        color: color ?? text,
        fontSize: size,
        fontWeight: weight,
        height: 1.0,
        fontFeatures: const [FontFeature.tabularFigures()],
        fontFamily: monoLabels && size < 20 ? 'monospace' : null,
      );

  @override
  RevTokens copyWith() => this;

  @override
  RevTokens lerp(ThemeExtension<RevTokens>? other, double t) =>
      other is RevTokens && t > 0.5 ? other : this;

  ThemeData toTheme() {
    final scheme = ColorScheme(
      brightness: brightness,
      primary: accent,
      onPrimary: brightness == Brightness.dark ? bg : Colors.white,
      secondary: accent2,
      onSecondary: brightness == Brightness.dark ? bg : Colors.white,
      error: danger,
      onError: Colors.white,
      surface: surface,
      onSurface: text,
      surfaceContainerHighest: surfaceHigh,
      surfaceContainerHigh: surfaceHigh,
      surfaceContainer: surface,
      surfaceContainerLow: surface,
      outline: outline,
      outlineVariant: outline,
      onSurfaceVariant: muted,
    );
    final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(radius * 0.6));
    final textTheme = Typography.material2021(platform: TargetPlatform.android)
        .englishLike
        .apply(bodyColor: text, displayColor: text, fontFamily: fontFamily ?? debugFontFamily);
    // Button labels are always complete (inherit: false) styles built on labelLarge, in every preset,
    // so a preset switch can animate between them (Flutter cannot lerp inherit:true <-> inherit:false).
    TextStyle label({FontWeight weight = FontWeight.w500, double? size}) =>
        textTheme.labelLarge!.copyWith(fontWeight: weight, fontSize: size, fontFamily: fontFamily ?? debugFontFamily);
    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: scheme,
      scaffoldBackgroundColor: bg,
      canvasColor: bg,
      dividerColor: outline,
      extensions: [this],
      textTheme: textTheme,
      fontFamily: fontFamily ?? debugFontFamily,
      appBarTheme: AppBarTheme(backgroundColor: Colors.transparent, foregroundColor: text, elevation: 0),
      cardTheme: CardThemeData(color: surface, elevation: 0, shape: shape),
      dialogTheme: DialogThemeData(
        backgroundColor: brightness == Brightness.dark ? surfaceHigh.withValues(alpha: 1) : Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(radius)),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: brightness == Brightness.dark ? Color.alphaBlend(surfaceHigh, bg) : Colors.white,
        showDragHandle: true,
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: mono ? surfaceHigh : accent,
          foregroundColor: mono ? text : scheme.onPrimary,
          disabledBackgroundColor: mono ? surfaceHigh.withValues(alpha: 0.6) : null,
          shape: isStudio ? RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)) : shape,
          textStyle: label(weight: isStudio ? FontWeight.w600 : FontWeight.w500),
        ),
      ),
      // Studio (efi2000-style) secondary buttons are flat grey slabs, not outlines.
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: isStudio
            ? OutlinedButton.styleFrom(
                foregroundColor: text,
                backgroundColor: surfaceHigh,
                side: BorderSide.none,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(5)),
                textStyle: label(weight: FontWeight.w600, size: 13),
              )
            : OutlinedButton.styleFrom(
                foregroundColor: text, side: BorderSide(color: outline), shape: shape, textStyle: label()),
      ),
      textButtonTheme: TextButtonThemeData(
          style: TextButton.styleFrom(foregroundColor: mono ? accent2 : accent, textStyle: label())),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: surfaceHigh,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(radius * 0.5), borderSide: BorderSide(color: outline)),
        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(radius * 0.5), borderSide: BorderSide(color: outline)),
        focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(radius * 0.5), borderSide: BorderSide(color: accent, width: 1.5)),
        labelStyle: TextStyle(color: muted),
        hintStyle: TextStyle(color: muted),
      ),
      navigationRailTheme: NavigationRailThemeData(
        backgroundColor: Colors.transparent,
        indicatorColor: accent.withValues(alpha: 0.16),
        selectedIconTheme: IconThemeData(color: accent),
        unselectedIconTheme: IconThemeData(color: muted),
        selectedLabelTextStyle: TextStyle(color: accent, fontWeight: FontWeight.w600),
        unselectedLabelTextStyle: TextStyle(color: muted),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: glass ? Colors.white.withValues(alpha: 0.06) : surface,
        indicatorColor: accent.withValues(alpha: 0.16),
        iconTheme: WidgetStateProperty.resolveWith(
            (s) => IconThemeData(color: s.contains(WidgetState.selected) ? accent : muted)),
        labelTextStyle: WidgetStateProperty.resolveWith((s) => TextStyle(
            fontSize: 12,
            color: s.contains(WidgetState.selected) ? accent : muted,
            fontWeight: s.contains(WidgetState.selected) ? FontWeight.w600 : FontWeight.w500)),
      ),
      // Studio: grey pill track with a white "thumb" (Metric | Imperial, Vehicle | Readiness ...).
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: isStudio
            ? SegmentedButton.styleFrom(
                backgroundColor: surfaceHigh,
                foregroundColor: muted,
                selectedBackgroundColor: surface,
                selectedForegroundColor: text,
                side: BorderSide(color: surfaceHigh, width: 3),
                shape: const StadiumBorder(),
                textStyle: label(size: 14),
              ).copyWith(
                elevation: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? 1 : 0),
                shadowColor: const WidgetStatePropertyAll(Color(0x22000000)),
              )
            : SegmentedButton.styleFrom(
                backgroundColor: surface,
                foregroundColor: muted,
                selectedBackgroundColor: surfaceHigh,
                selectedForegroundColor: accent,
                side: BorderSide(color: outline),
              ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: surfaceHigh,
        side: BorderSide(color: outline),
        labelStyle: TextStyle(color: text, fontSize: 13),
        shape: StadiumBorder(side: BorderSide(color: outline)),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? accent : muted),
        trackColor: WidgetStateProperty.resolveWith(
            (s) => s.contains(WidgetState.selected) ? accent.withValues(alpha: 0.35) : surfaceHigh),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: brightness == Brightness.dark ? surfaceHigh : const Color(0xFF111418),
        contentTextStyle: TextStyle(color: brightness == Brightness.dark ? text : Colors.white),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }
}

extension RevTokensContext on BuildContext {
  RevTokens get rev => Theme.of(this).extension<RevTokens>()!;
}

/// The six presets, each distilled from one of the reference apps (Studio in a
/// day and a night version).
class Presets {
  /// OpenOBD: calm flat dark, sky-blue arcs, 20 dp cards.
  static const garage = RevTokens(
    id: 'garage',
    name: 'Garage',
    blurb: 'Flat dark, sky-blue arc gauges, roomy cards.',
    brightness: Brightness.dark,
    bg: Color(0xFF0E1116),
    bg2: Color(0xFF0E1116),
    surface: Color(0xFF161A21),
    surfaceHigh: Color(0xFF1E232C),
    outline: Color(0xFF2A303B),
    text: Color(0xFFE8ECF2),
    muted: Color(0xFF8B95A5),
    accent: Color(0xFF38BDF8),
    accent2: Color(0xFF34D399),
    ok: Color(0xFF34D399),
    warn: Color(0xFFFBBF24),
    danger: Color(0xFFF87171),
    radius: 20,
    borderWidth: 0,
    defaultStyle: GaugeStyle.arc,
  );

  /// Motorpedia: telemetry console, uppercase mono labels, PID tags, needles.
  static const telemetry = RevTokens(
    id: 'telemetry',
    name: 'Telemetry',
    blurb: 'Race-console black, uppercase labels, PID tags, needle dials and LED bars.',
    brightness: Brightness.dark,
    bg: Color(0xFF0A0C0F),
    bg2: Color(0xFF0A0C0F),
    surface: Color(0xFF12151A),
    surfaceHigh: Color(0xFF1A1E25),
    outline: Color(0xFF2B313B),
    text: Color(0xFFE6E9EE),
    muted: Color(0xFF8A93A0),
    accent: Color(0xFF22E07A),
    accent2: Color(0xFF38BDF8),
    ok: Color(0xFF22E07A),
    warn: Color(0xFFF5B700),
    danger: Color(0xFFE5484D),
    radius: 10,
    borderWidth: 1,
    defaultStyle: GaugeStyle.needle,
    upperLabels: true,
    monoLabels: true,
    showPidTag: true,
  );

  /// OBDeleven: bright workshop, crisp white tiles, ink accents.
  static const workshop = RevTokens(
    id: 'workshop',
    name: 'Workshop',
    blurb: 'Bright and clean: white tiles, ink outlines, big digital numbers.',
    brightness: Brightness.light,
    bg: Color(0xFFF4F5F7),
    bg2: Color(0xFFF4F5F7),
    surface: Color(0xFFFFFFFF),
    surfaceHigh: Color(0xFFEEF0F3),
    outline: Color(0xFFE2E5EA),
    text: Color(0xFF111418),
    muted: Color(0xFF6B7280),
    accent: Color(0xFF111418),
    accent2: Color(0xFF2563EB),
    ok: Color(0xFF16A34A),
    warn: Color(0xFFD97706),
    danger: Color(0xFFDC2626),
    radius: 8,
    borderWidth: 1,
    defaultStyle: GaugeStyle.digital,
  );

  /// efi2000 scanner: light studio panels, labelled sidebar, blue pills.
  /// Shown as "Studio Day"; the id stays 'studio' so a saved choice carries over.
  static const studio = RevTokens(
    id: 'studio',
    name: 'Studio Day',
    blurb: 'Neutral light web-app look: labelled sidebar, pill tabs, greys with blue only for selection.',
    brightness: Brightness.light,
    bg: Color(0xFFF7F8FA),
    bg2: Color(0xFFF7F8FA),
    surface: Color(0xFFFFFFFF),
    surfaceHigh: Color(0xFFE6E9ED),
    outline: Color(0xFFE1E4E9),
    text: Color(0xFF1A1D21),
    muted: Color(0xFF5B6573),
    // Slate grey for every data fill (arcs, bars, toggles, pills).
    accent: Color(0xFF3D434B),
    // efi2000 blue: selected nav pill, focus, links. Nothing else.
    accent2: Color(0xFF0B5CB8),
    ok: Color(0xFF3D434B),
    warn: Color(0xFF6B7280),
    danger: Color(0xFFB3261E),
    radius: 8,
    borderWidth: 1,
    defaultStyle: GaugeStyle.arc,
    extendedRail: true,
    // Tuned by Warwick in the live tuner (2026-11-30): 9 px, 58 %, 1.5x, the
    // fill's slate, stronger as the value rises, rpm bar too.
    gaugeGlow: GaugeGlow(sigma: 9, strength: 0.58, width: 1.5, followsValue: true, rpmBar: true),
    fontFamily: 'DMSans',
    mono: true,
  );

  /// Studio after dark: the same layout, fonts and gauge glow, with the
  /// efi2000 greys turned round (graphite panels, light slate fills) and a
  /// lighter efi2000 blue, still only for selection.
  static const studioNight = RevTokens(
    id: 'studioNight',
    name: 'Studio Night',
    blurb: 'Studio after dark: graphite panels, light slate gauges, blue only for selection.',
    brightness: Brightness.dark,
    bg: Color(0xFF121417),
    bg2: Color(0xFF121417),
    surface: Color(0xFF1A1D21),
    surfaceHigh: Color(0xFF272B31),
    outline: Color(0xFF2D3239),
    text: Color(0xFFE6E9ED),
    muted: Color(0xFF9AA3AF),
    // Light slate for every data fill (arcs, bars, toggles, pills).
    accent: Color(0xFFC9CED6),
    // efi2000 blue, lightened to read on graphite: selection, focus, links.
    accent2: Color(0xFF4A90E2),
    ok: Color(0xFFC9CED6),
    warn: Color(0xFF8B95A1),
    danger: Color(0xFFF0645A),
    radius: 8,
    borderWidth: 1,
    defaultStyle: GaugeStyle.arc,
    extendedRail: true,
    // Studio Day's glow (Warwick's tuning); on graphite it reads as light.
    gaugeGlow: GaugeGlow(sigma: 9, strength: 0.58, width: 1.5, followsValue: true, rpmBar: true),
    fontFamily: 'DMSans',
    mono: true,
  );

  /// Frosted glass with edge glow.
  static const glass = RevTokens(
    id: 'glass',
    name: 'Glass',
    blurb: 'Frosted glass over a deep gradient with cyan/violet edge glow.',
    brightness: Brightness.dark,
    bg: Color(0xFF070B16),
    bg2: Color(0xFF131A33),
    surface: Color(0x14FFFFFF),
    surfaceHigh: Color(0x1FFFFFFF),
    outline: Color(0x29FFFFFF),
    text: Color(0xFFF1F5FF),
    muted: Color(0xFF9AA6C3),
    accent: Color(0xFF7DD3FC),
    accent2: Color(0xFFA78BFA),
    ok: Color(0xFF5EEAD4),
    warn: Color(0xFFFCD34D),
    danger: Color(0xFFFB7185),
    radius: 24,
    borderWidth: 1,
    defaultStyle: GaugeStyle.arc,
    glass: true,
    gaugeGlow: GaugeGlow(sigma: 8, strength: 0.25, width: 1.8),
    blobs: [Color(0xFF2563EB), Color(0xFF7C3AED), Color(0xFF0891B2)],
  );

  static const all = [garage, telemetry, workshop, studio, studioNight, glass];

  static RevTokens byId(String? id) => all.firstWhere((p) => p.id == id, orElse: () => garage);
}
