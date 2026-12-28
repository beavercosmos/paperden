import 'dart:io';

import 'package:daily_kit/daily_kit.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import 'docx.dart';
import 'look.dart';
import 'make.dart';
import 'parts.dart';
import 'shelf.dart';

const _self = 'com.beavercosmos.paperden';
const _kinds = {
  Only.pdf: ('PDF files', 'application/pdf'),
  Only.word: ('Word files', 'application/vnd.openxmlformats-officedocument.wordprocessingml.document'),
};

typedef _Opener = ({String package, String label});

/// Helps to make Paperden the app that WhatsApp opens. Goes away when it is.
class OpenerCard extends StatefulWidget {
  const OpenerCard(this.shelf, {super.key});

  final Shelf shelf;

  @override
  State<OpenerCard> createState() => _OpenerCardState();
}

class _OpenerCardState extends State<OpenerCard> with WidgetsBindingObserver {
  Map<Only, _Opener?>? _now;

  /// The open panel shows the same news.
  final _news = ValueNotifier(0);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance
      ..addObserver(this)
      ..addPostFrameCallback((_) => _ask());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _news.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _ask();
  }

  Future<void> _ask() async {
    if (!mounted) return;
    final phone = App.of(context).phone;
    final now = {for (final MapEntry(:key, :value) in _kinds.entries) key: await phone.opener(value.$2)};
    if (!mounted) return;
    setState(() => _now = now);
    _news.value++;
    // Asked once by itself, because a card at the end of the page is easily overlooked. Not before the files can be seen,
    // and never over an open document.
    final settings = widget.shelf.settings;
    if (settings.openerAsked || settings.openerHidden || !widget.shelf.seesAll || _kinds.keys.every(_isSet)) return;
    if (!(ModalRoute.of(context)?.isCurrent ?? false) || !TickerMode.valuesOf(context).enabled) return;
    settings.openerAsked = true;
    widget.shelf.saveSoon();
    await _setUp();
  }

  /// Android often opens the app only once at the first try, and offers Always at the second.
  final _tried = <Only>{};

  bool _isSet(Only kind) => _now?[kind]?.package == _self;

  @override
  Widget build(BuildContext context) {
    if (_now == null || widget.shelf.settings.openerHidden || _kinds.keys.every(_isSet)) return const SizedBox();
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 26, 16, 0),
      child: Sheet(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            const KindTile(Icons.open_in_new, Kind.pen, size: 42),
            const SizedBox(width: 12),
            Expanded(child: Semantics(header: true, child: Text('Open WhatsApp files right here', style: text.titleMedium))),
          ]),
          const SizedBox(height: 10),
          Text('Set it once. After that a tap on a PDF or Word file in WhatsApp opens Paperden.', style: text.bodyMedium),
          const SizedBox(height: 14),
          Wrap(spacing: 10, runSpacing: 8, children: [
            MainButton('Set it up', onPressed: _setUp),
            TextButton(
              onPressed: () {
                widget.shelf.settings.openerHidden = true;
                widget.shelf.save();
              },
              child: const Text('Not now'),
            ),
          ]),
        ]),
      ),
    );
  }

  Future<void> _setUp() => showPanel(
        context,
        title: 'Open files with Paperden',
        builder: (panel) => ValueListenableBuilder(
          valueListenable: _news,
          builder: (panel, _, _) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            for (final kind in _kinds.keys) ...[_step(panel, kind), const SizedBox(height: 22)],
          ]),
        ),
      );

  /// Opens a small page that Paperden writes for this. What the reader has on the phone is not used.
  Future<void> _choose(Only kind) async {
    final app = App.of(context);
    final word = kind == Only.word;
    final file = File(p.join(app.cache, word ? 'Paperden.docx' : 'Paperden.pdf'));
    const title = 'Paperden', line = 'This page only makes Android ask which app opens such files.';
    await file.writeAsBytes(word
        ? DocxWriter().write([
            WordSection(const WordSheet(width: 595.3, height: 841.9), [
              WordParagraph([WordRun(title, bold: true, size: 22)], after: 8),
              WordParagraph([WordRun(line, size: 13)]),
            ]),
          ])
        : textPage(title, line));
    await app.phone.tryOpen(file.path, p.basename(file.path));
    _tried.add(kind);
  }

  Widget _step(BuildContext panel, Only kind) {
    final text = Theme.of(panel).textTheme;
    final c = DailyLook.of(panel);
    final name = _kinds[kind]!.$1;
    final now = _now?[kind];
    final title = Row(children: [
      Icon(_isSet(kind) ? Icons.check_circle : Icons.radio_button_unchecked, color: _isSet(kind) ? c.good : c.edge),
      const SizedBox(width: 10),
      Expanded(child: Text(name, style: text.titleMedium)),
    ]);
    final (words, button) = _isSet(kind)
        ? ('Done. Paperden opens them, also from WhatsApp.', null)
        : _tried.contains(kind)
        ? ('Nearly done. Press once more. Now Paperden is at the top: tap Always.', 'Once more')
        : ('${now == null ? '' : '${now.label} opens them now. '}Press the button. Android asks which app to use: tap Paperden, then Always.', 'Choose for $name');
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      title,
      const SizedBox(height: 6),
      Text(words, style: text.bodyMedium),
      if (button != null) ...[const SizedBox(height: 10), MainButton(button, onPressed: () => _choose(kind))],
    ]);
  }
}
