import 'package:cupertino_ui/cupertino_ui.dart'
    show CupertinoPageTransitionsBuilder;
import 'package:material_ui/material_ui.dart';

/// The colours of DESIGN.md. Named after what they are for.
@immutable
class Dyes extends ThemeExtension<Dyes> {
  const Dyes({
    required this.ground,
    required this.surface,
    required this.sunk,
    required this.line,
    required this.ink,
    required this.ink2,
    required this.ink3,
    required this.field,
    required this.fieldRaised,
    required this.onField,
    required this.onField2,
    required this.primary,
    required this.onPrimary,
    required this.done,
    required this.fail,
  });

  final Color ground;
  final Color surface;
  final Color sunk;
  final Color line;
  final Color ink;
  final Color ink2;
  final Color ink3;

  /// The wall the cloth hangs against, and what sits on it.
  final Color field;
  final Color fieldRaised;
  final Color onField;
  final Color onField2;

  final Color primary;
  final Color onPrimary;
  final Color done;
  final Color fail;

  /// Needs an answer. The same in both themes, always with [onThread] on it.
  static const thread = Color(0xFFFFBE3D);
  static const onThread = Color(0xFF141A3D);

  static const light = Dyes(
    ground: Color(0xFFEDF0F7),
    surface: Color(0xFFFFFFFF),
    sunk: Color(0xFFE3E8F2),
    line: Color(0x1A141A3D),
    ink: Color(0xFF141A3D),
    ink2: Color(0xFF48507A),
    ink3: Color(0xFF5A628C),
    field: Color(0xFFD9E1F6),
    fieldRaised: Color(0xFFF4F7FE),
    onField: Color(0xFF141A3D),
    onField2: Color(0xFF3F4775),
    primary: Color(0xFF25317A),
    onPrimary: Color(0xFFFFFFFF),
    done: Color(0xFF14724A),
    fail: Color(0xFFB3243A),
  );

  static const dark = Dyes(
    ground: Color(0xFF080C24),
    surface: Color(0xFF0C1130),
    sunk: Color(0xFF212B5E),
    line: Color(0x1FF0F2FB),
    ink: Color(0xFFF0F2FB),
    ink2: Color(0xFFB0B8E0),
    ink3: Color(0xFF939CCB),
    field: Color(0xFF151D4E),
    fieldRaised: Color(0xFF27326F),
    onField: Color(0xFFFFFFFF),
    onField2: Color(0xFFB7C0EC),
    primary: Color(0xFFE7EBFA),
    onPrimary: Color(0xFF141A3D),
    done: Color(0xFF6CD9A5),
    fail: Color(0xFFFF9AA5),
  );

  @override
  Dyes copyWith() => this;

  @override
  Dyes lerp(Dyes? other, double t) {
    if (other == null) return this;
    Color mix(Color a, Color b) => Color.lerp(a, b, t)!;
    return Dyes(
      ground: mix(ground, other.ground),
      surface: mix(surface, other.surface),
      sunk: mix(sunk, other.sunk),
      line: mix(line, other.line),
      ink: mix(ink, other.ink),
      ink2: mix(ink2, other.ink2),
      ink3: mix(ink3, other.ink3),
      field: mix(field, other.field),
      fieldRaised: mix(fieldRaised, other.fieldRaised),
      onField: mix(onField, other.onField),
      onField2: mix(onField2, other.onField2),
      primary: mix(primary, other.primary),
      onPrimary: mix(onPrimary, other.onPrimary),
      done: mix(done, other.done),
      fail: mix(fail, other.fail),
    );
  }
}

extension DyesOf on BuildContext {
  Dyes get dyes => Theme.of(this).extension<Dyes>()!;

  /// Room for a side column.
  bool get isWide => MediaQuery.sizeOf(this).width >= 840;

  /// The person asked their device for less movement.
  bool get isStill => MediaQuery.disableAnimationsOf(this);
}

/// The type of DESIGN.md. Colour is added where it is used.
abstract final class Type {
  static const _even = [FontFeature.tabularFigures()];

  static TextStyle _t(
    double size,
    int weight,
    double height, [
    double tracking = 0,
  ]) => TextStyle(
    fontFamily: 'Onest',
    fontSize: size,
    height: height,
    letterSpacing: size * tracking,
    fontWeight: FontWeight.values[weight ~/ 100 - 1],
    fontVariations: [FontVariation('wght', weight.toDouble())],
    fontFeatures: _even,
  );

  static final giant = _t(64, 800, 1.0, -.035);
  static final huge = _t(44, 800, 1.05, -.03);
  static final big = _t(30, 800, 1.12, -.022);
  static final title = _t(22, 700, 1.2, -.012);
  static final name = _t(17, 600, 1.3, -.005);
  static final body = _t(17, 400, 1.45);
  static final support = _t(15, 400, 1.4);
  static final label = _t(15, 600, 1.3);
  static final small = _t(13, 500, 1.35);
}

/// Curves with a clear start and a soft landing.
abstract final class Ease {
  static const out = Cubic(.23, 1, .32, 1);
  static const inOut = Cubic(.77, 0, .175, 1);
}

ThemeData ksTheme(Dyes d, Brightness brightness) {
  final scheme = ColorScheme(
    brightness: brightness,
    primary: d.primary,
    onPrimary: d.onPrimary,
    primaryContainer: d.field,
    onPrimaryContainer: d.onField,
    secondary: d.field,
    onSecondary: d.onField,
    secondaryContainer: d.sunk,
    onSecondaryContainer: d.ink,
    tertiary: Dyes.thread,
    onTertiary: Dyes.onThread,
    error: d.fail,
    onError: d.surface,
    surface: d.surface,
    onSurface: d.ink,
    onSurfaceVariant: d.ink2,
    surfaceContainerLowest: d.ground,
    surfaceContainerLow: d.surface,
    surfaceContainer: d.surface,
    surfaceContainerHigh: d.surface,
    surfaceContainerHighest: d.sunk,
    outline: d.ink3,
    outlineVariant: d.line,
    inverseSurface: d.ink,
    onInverseSurface: d.surface,
    surfaceTint: Colors.transparent,
  );
  // What opens over a page is nearer, and in the dark nearer is lighter.
  final over = brightness == Brightness.dark
      ? const Color(0xFF171F4B)
      : d.surface;
  final text = TextTheme(
    displayLarge: Type.giant,
    displayMedium: Type.huge,
    displaySmall: Type.big,
    headlineLarge: Type.big,
    headlineMedium: Type.big,
    headlineSmall: Type.title,
    titleLarge: Type.title,
    titleMedium: Type.name,
    titleSmall: Type.label,
    bodyLarge: Type.body,
    bodyMedium: Type.support,
    bodySmall: Type.small,
    labelLarge: Type.label,
    labelMedium: Type.small,
    labelSmall: Type.small,
  ).apply(bodyColor: d.ink, displayColor: d.ink);
  return ThemeData(
    brightness: brightness,
    colorScheme: scheme,
    extensions: [d],
    fontFamily: 'Onest',
    textTheme: text,
    scaffoldBackgroundColor: d.ground,
    canvasColor: d.surface,
    dividerTheme: DividerThemeData(color: d.line, space: 1, thickness: 1),
    splashFactory: InkSparkle.splashFactory,
    focusColor: d.primary.withValues(alpha: .14),
    hoverColor: d.ink.withValues(alpha: .05),
    pageTransitionsTheme: const PageTransitionsTheme(
      builders: {
        TargetPlatform.android: PredictiveBackPageTransitionsBuilder(),
        TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
        TargetPlatform.macOS: _Fade(),
        TargetPlatform.windows: _Fade(),
        TargetPlatform.linux: _Fade(),
      },
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: d.ground,
      foregroundColor: d.ink,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: Type.title.copyWith(color: d.ink),
    ),
    tabBarTheme: TabBarThemeData(
      labelColor: d.ink,
      unselectedLabelColor: d.ink2,
      labelStyle: Type.label,
      unselectedLabelStyle: Type.label,
      indicatorColor: d.primary,
      dividerColor: d.line,
      tabAlignment: TabAlignment.start,
      labelPadding: const EdgeInsets.symmetric(horizontal: 14),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: over,
      modalBackgroundColor: over,
      showDragHandle: true,
      dragHandleColor: d.ink3.withValues(alpha: .5),
      constraints: const BoxConstraints(maxWidth: 520),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: over,
      titleTextStyle: Type.title.copyWith(color: d.ink),
      contentTextStyle: Type.support.copyWith(color: d.ink2),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: d.ink,
      contentTextStyle: Type.support.copyWith(color: d.surface),
      actionTextColor: d.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: d.sunk,
      hintStyle: Type.body.copyWith(color: d.ink3),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide.none,
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide(color: d.primary, width: 2),
      ),
      errorStyle: Type.small.copyWith(color: d.fail),
    ),
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: d.primary,
      selectionColor: d.primary.withValues(alpha: .25),
      selectionHandleColor: d.primary,
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? d.onPrimary : d.ink3,
      ),
      trackColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? d.primary : d.sunk,
      ),
      trackOutlineColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? d.primary : d.ink3,
      ),
    ),
    tooltipTheme: TooltipThemeData(
      waitDuration: const Duration(milliseconds: 500),
      textStyle: Type.small.copyWith(color: d.surface),
      decoration: BoxDecoration(
        color: d.ink,
        borderRadius: BorderRadius.circular(8),
      ),
    ),
    scrollbarTheme: ScrollbarThemeData(
      thumbColor: WidgetStatePropertyAll(d.ink3.withValues(alpha: .5)),
      radius: const Radius.circular(4),
    ),
  );
}

/// On a desktop a new page should simply be there.
class _Fade extends PageTransitionsBuilder {
  const _Fade();

  @override
  Duration get transitionDuration => const Duration(milliseconds: 160);

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => FadeTransition(
    opacity: CurvedAnimation(parent: animation, curve: Ease.out),
    child: child,
  );
}
