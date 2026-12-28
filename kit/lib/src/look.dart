import 'package:material_ui/material_ui.dart';

/// The colours of one app.
///
/// [mark] is the app's one strong colour and it has one job, which the app
/// decides (in Paperden: "this is yours"). It is never the only sign of a state.
@immutable
class DailyLook extends ThemeExtension<DailyLook> {
  const DailyLook({
    required this.brightness,
    required this.ground,
    required this.sheet,
    required this.ink,
    required this.inkSoft,
    required this.rule,
    required this.edge,
    required this.mark,
    required this.onMark,
    required this.danger,
    required this.good,
    required this.soft,
  });

  final Brightness brightness;

  /// Behind everything.
  final Color ground;

  /// A surface that lies on the ground.
  final Color sheet;

  final Color ink;
  final Color inkSoft;

  /// Thin separators. Decoration only.
  final Color rule;

  /// Borders of things you can use. At least 3 to 1 on [ground] and [sheet].
  final Color edge;

  final Color mark;
  final Color onMark;
  final Color danger;
  final Color good;

  /// The fill of buttons and fields that are not the main one.
  final Color soft;

  bool get isDark => brightness == Brightness.dark;

  /// Lies over selected words. Blue, because everybody knows it, and clearly another thing than a yellow mark.
  Color get selection => selectionEdge.withValues(alpha: isDark ? 0.36 : 0.34);
  Color get selectionEdge => isDark ? const Color(0xFF5AA2FF) : const Color(0xFF1668DC);

  static DailyLook of(BuildContext context) => Theme.of(context).extension<DailyLook>()!;

  @override
  DailyLook copyWith() => this;

  @override
  DailyLook lerp(DailyLook? other, double t) => t < 0.5 || other == null ? this : other;
}

const dailyFont = 'packages/daily_kit/Atkinson';

/// How long something moves. Nothing moves when the phone asks for no animation.
Duration motion(BuildContext context, int milliseconds) =>
    MediaQuery.disableAnimationsOf(context) ? Duration.zero : Duration(milliseconds: milliseconds);

TextStyle _text(DailyLook c, double size, double line, FontWeight weight, {Color? color}) =>
    TextStyle(fontFamily: dailyFont, fontSize: size, height: line / size, fontWeight: weight, color: color ?? c.ink);

ThemeData dailyTheme(DailyLook c) {
  final text = TextTheme(
    headlineMedium: _text(c, 28, 34, FontWeight.w700),
    titleLarge: _text(c, 21, 27, FontWeight.w700),
    titleMedium: _text(c, 17, 23, FontWeight.w600),
    bodyLarge: _text(c, 17, 25, FontWeight.w400),
    bodyMedium: _text(c, 16, 23, FontWeight.w400),
    bodySmall: _text(c, 14.5, 20, FontWeight.w400, color: c.inkSoft),
    labelLarge: _text(c, 16.5, 21, FontWeight.w600),
    labelMedium: _text(c, 13.5, 17, FontWeight.w600),
  );
  const corner = RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(14)));

  WidgetStateProperty<T> states<T>(T normal, {T? disabled}) =>
      WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.disabled) ? disabled ?? normal : normal);
  WidgetStateProperty<BorderSide?> border(Color color, double width) => WidgetStateProperty.resolveWith((s) =>
      s.contains(WidgetState.focused) ? BorderSide(color: c.ink, width: 3) : BorderSide(color: color, width: width));
  final overlay = WidgetStateProperty.resolveWith<Color?>(
      (s) => s.contains(WidgetState.pressed) ? c.inkSoft.withValues(alpha: 0.24) : null);
  final faded = Color.alphaBlend(c.ink.withValues(alpha: 0.12), c.ground);

  final base = ButtonStyle(
    minimumSize: const WidgetStatePropertyAll(Size(64, 52)),
    padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 20, vertical: 12)),
    textStyle: WidgetStatePropertyAll(text.labelLarge),
    shape: const WidgetStatePropertyAll(corner),
    elevation: const WidgetStatePropertyAll(0),
    iconSize: const WidgetStatePropertyAll(22),
    overlayColor: overlay,
  );

  return ThemeData(
    useMaterial3: true,
    brightness: c.brightness,
    fontFamily: dailyFont,
    textTheme: text,
    extensions: [c],
    textSelectionTheme: TextSelectionThemeData(selectionColor: c.selection, selectionHandleColor: c.selectionEdge, cursorColor: c.ink),
    scaffoldBackgroundColor: c.ground,
    materialTapTargetSize: MaterialTapTargetSize.padded,
    visualDensity: VisualDensity.standard,
    colorScheme: ColorScheme(
      brightness: c.brightness,
      primary: c.ink,
      onPrimary: c.ground,
      secondary: c.ink,
      onSecondary: c.ground,
      error: c.danger,
      onError: c.ground,
      surface: c.ground,
      onSurface: c.ink,
      onSurfaceVariant: c.inkSoft,
      outline: c.edge,
      outlineVariant: c.rule,
      surfaceTint: Colors.transparent,
      inverseSurface: c.ink,
      onInverseSurface: c.ground,
    ),
    appBarTheme: AppBarThemeData(
      backgroundColor: c.ground,
      foregroundColor: c.ink,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: text.titleLarge,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: base.copyWith(
        backgroundColor: states(c.ink, disabled: faded),
        foregroundColor: states(c.ground, disabled: c.inkSoft),
        side: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.focused)
            ? BorderSide(color: c.mark, width: 4)
            : BorderSide(color: Colors.transparent, width: 0)),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: base.copyWith(
        backgroundColor: WidgetStatePropertyAll(c.soft),
        foregroundColor: states(c.ink, disabled: c.inkSoft),
        side: border(Colors.transparent, 0),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: base.copyWith(
        minimumSize: const WidgetStatePropertyAll(Size(48, 48)),
        padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 12, vertical: 10)),
        foregroundColor: states(c.ink, disabled: c.inkSoft),
        side: WidgetStateProperty.resolveWith(
            (s) => s.contains(WidgetState.focused) ? BorderSide(color: c.ink, width: 3) : null),
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: ButtonStyle(
        minimumSize: const WidgetStatePropertyAll(Size(48, 48)),
        iconSize: const WidgetStatePropertyAll(25),
        shape: const WidgetStatePropertyAll(corner),
        foregroundColor: states(c.ink, disabled: c.edge),
        overlayColor: overlay,
        side: WidgetStateProperty.resolveWith(
            (s) => s.contains(WidgetState.focused) ? BorderSide(color: c.ink, width: 3) : null),
      ),
    ),
    inputDecorationTheme: InputDecorationThemeData(
      filled: true,
      fillColor: c.soft,
      hintStyle: text.bodyLarge!.copyWith(color: c.inkSoft),
      labelStyle: text.bodyMedium!.copyWith(color: c.inkSoft),
      errorStyle: text.bodySmall!.copyWith(color: c.danger, fontWeight: FontWeight.w600),
      errorMaxLines: 4,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
      focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide(color: c.ink, width: 2)),
      errorBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide(color: c.danger, width: 2)),
      focusedErrorBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide(color: c.danger, width: 3)),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: c.sheet,
      surfaceTintColor: Colors.transparent,
      constraints: const BoxConstraints(maxWidth: 640),
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: c.sheet,
      surfaceTintColor: Colors.transparent,
      titleTextStyle: text.titleLarge,
      contentTextStyle: text.bodyLarge,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(22))),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: c.ink,
      contentTextStyle: text.bodyMedium!.copyWith(color: c.ground),
      actionTextColor: c.ground,
      behavior: SnackBarBehavior.floating,
      shape: corner,
    ),
    sliderTheme: SliderThemeData(
      activeTrackColor: c.ink,
      inactiveTrackColor: c.edge,
      thumbColor: c.ink,
      overlayColor: c.inkSoft.withValues(alpha: 0.2),
      trackHeight: 4,
    ),
    checkboxTheme: CheckboxThemeData(
      side: BorderSide(color: c.edge, width: 2),
      fillColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? c.ink : c.sheet),
      checkColor: WidgetStatePropertyAll(c.ground),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? c.ground : c.edge),
      trackColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? c.ink : c.sheet),
      trackOutlineColor: WidgetStatePropertyAll(c.edge),
    ),
    dividerTheme: DividerThemeData(color: c.rule, thickness: 1, space: 1),
    progressIndicatorTheme: ProgressIndicatorThemeData(color: c.ink, linearTrackColor: c.rule),
  );
}
