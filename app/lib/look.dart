import 'package:daily_kit/daily_kit.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart';

/// Paper and one highlighter pen. Yellow means "this is yours": how far you
/// have read, your bookmark, your mark, the sentence that is being read.
const paperdenLight = DailyLook(
  brightness: Brightness.light,
  ground: Color(0xFFF5F1E7),
  sheet: Color(0xFFFFFDF8),
  ink: Color(0xFF1B1916),
  inkSoft: Color(0xFF57514A),
  rule: Color(0xFFE3DCCD),
  edge: Color(0xFF7A7267),
  mark: Color(0xFFFFD93B),
  onMark: Color(0xFF1B1916),
  danger: Color(0xFFA8201A),
  good: Color(0xFF1B6B3A),
  soft: Color(0xFFEAE4D6),
);

const paperdenDark = DailyLook(
  brightness: Brightness.dark,
  ground: Color(0xFF171512),
  sheet: Color(0xFF24211C),
  ink: Color(0xFFF3EEE3),
  inkSoft: Color(0xFFBFB7A8),
  rule: Color(0xFF37322A),
  edge: Color(0xFF9A9284),
  mark: Color(0xFFFFD23F),
  onMark: Color(0xFF1B1916),
  danger: Color(0xFFFFB3AB),
  good: Color(0xFF8BD9A6),
  soft: Color(0xFF302C25),
);

/// Every kind of thing has its own colour, the same everywhere: PDF red, Word blue, camera green, your own pen amber.
enum Kind {
  pdf('PDF', Color(0xFFC62F22), Color(0xFFFF9A8E)),
  word('Word', Color(0xFF1D5FBF), Color(0xFF9CC4FF)),
  scan('Scan', Color(0xFF14704F), Color(0xFF86D9B5)),
  pen('Yours', Color(0xFF855F00), Color(0xFFF2CB1D)),
  plain('File', Color(0xFF4C5358), Color(0xFFB3BAB7));

  const Kind(this.label, this.onLight, this.onDark);

  final String label;
  final Color onLight;
  final Color onDark;

  Color on(DailyLook look) => look.isDark ? onDark : onLight;

  /// A light wash of the colour, for the field behind a sign.
  Color wash(DailyLook look) => Color.alphaBlend(on(look).withValues(alpha: look.isDark ? 0.18 : 0.11), look.sheet);
}

/// The colour of the page itself, chosen by the reader and apart from the app.
enum PageTone {
  white('White', desk: Color(0xFFD9DCD5), paper: Color(0xFFFFFFFF), ink: Color(0xFF16181A), soft: Color(0xFF4C5358)),
  sepia('Sepia', desk: Color(0xFFD3C7AC), paper: Color(0xFFF6ECD6), ink: Color(0xFF2B2418), soft: Color(0xFF5B5038)),
  dark('Dark', desk: Color(0xFF0E1012), paper: Color(0xFF1D2124), ink: Color(0xFFD9D7D0), soft: Color(0xFFABB0AC));

  const PageTone(this.label, {required this.desk, required this.paper, required this.ink, required this.soft});

  final String label;
  final Color desk;
  final Color paper;
  final Color ink;
  final Color soft;

  bool get isDark => this == PageTone.dark;

  /// Soft dark: paper stays dark grey and letters stay off-white, because pure
  /// black and white is hard to read for many eyes.
  static final _soft = PdfDarkModeSettings(toneCurve: PdfDarkModeToneCurve((l) => 0.84 - l * (0.84 - 0.128)));

  PdfDarkModeSettings? get darkMode => isDark ? _soft : null;

  ColorFilter? get filter => this == PageTone.sepia ? ColorFilter.mode(paper, BlendMode.multiply) : null;
}

enum MarkColor {
  yellow('Yellow', Color(0xFFFFDD33), Color(0xFFDDBC2C)),
  green('Green', Color(0xFF9BE7A0), Color(0xFF7FC688)),
  pink('Pink', Color(0xFFFFB3CF), Color(0xFFE295B5)),
  blue('Blue', Color(0xFFA9D7FF), Color(0xFF8ABBE6));

  const MarkColor(this.label, this.onLight, this.onDark);

  final String label;
  final Color onLight;
  final Color onDark;

  Color on(PageTone tone) => tone.isDark ? onDark : onLight;
}

/// Letters on a mark are dark on every paper.
const inkOnMark = Color(0xFF14171A);

/// Draws a stroke of the pen. On dark paper the letters are turned dark first,
/// so a mark stands out from the page and the words on it stay easy to read.
void drawMark(Canvas canvas, Rect box, Color color, PageTone tone) {
  if (tone.isDark) {
    canvas.drawRect(box, Paint()..color = const Color(0xFFFFFFFF)..blendMode = BlendMode.difference);
  }
  canvas.drawRect(box, Paint()..color = color..blendMode = BlendMode.multiply);
}

/// The spaces inside do not break, so a number never stands alone on a line.
String pageOf(int page, int pages) => 'Page\u00A0$page of\u00A0$pages';

String sizeWords(int bytes) {
  if (bytes < 1024 * 1024) return '${(bytes / 1024).ceil()}\u00A0KB';
  final mb = bytes / (1024 * 1024);
  return mb < 10 ? '${mb.toStringAsFixed(1)}\u00A0MB' : '${mb.round()}\u00A0MB';
}

String dayWords(DateTime when, DateTime now) {
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  final days = DateTime(now.year, now.month, now.day).difference(DateTime(when.year, when.month, when.day)).inDays;
  if (days == 0) return 'Today';
  if (days == 1) return 'Yesterday';
  final day = '${when.day} ${months[when.month - 1]}';
  return when.year == now.year ? day : '$day ${when.year}';
}
