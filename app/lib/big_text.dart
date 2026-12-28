import 'dart:async';

import 'package:daily_kit/daily_kit.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart';

import 'look.dart';
import 'parts.dart';
import 'reflow.dart';

/// The words of the document in big letters that fit the screen. Gives back the page it was closed on.
class BigTextScreen extends StatefulWidget {
  const BigTextScreen({required this.words, required this.start, required this.title, super.key});

  final Words words;
  final int start;
  final String title;

  @override
  State<BigTextScreen> createState() => _BigTextScreenState();
}

class _BigTextScreenState extends State<BigTextScreen> {
  static const _smallest = 16.0, _largest = 60.0;

  late final _app = App.of(context);
  late int _page = widget.start;
  final _center = GlobalKey();
  final _shown = <int, GlobalKey>{};
  final _spoken = GlobalKey();
  (int, int)? _followed;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _app.voice.addListener(_follow));
  }

  @override
  void dispose() {
    _app.voice.removeListener(_follow);
    super.dispose();
  }

  double get _size =>
      _app.shelf.settings.textSize ?? MediaQuery.textScalerOf(context).scale(21).clamp(_smallest, _largest);

  void _resize(double step) {
    setState(() => _app.shelf.settings.textSize = (_size + step).clamp(_smallest, _largest));
    _app.shelf.saveSoon();
  }

  /// Keeps the sentence that is being read on the screen.
  void _follow() {
    if (!mounted) return;
    final voice = _app.voice;
    final now = (voice.page, voice.sentence);
    setState(() {});
    if (!voice.on || now == _followed) return;
    _followed = now;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final sentence = _spoken.currentContext;
      if (sentence == null || !mounted) return;
      Scrollable.ensureVisible(sentence, alignment: 0.25, duration: motion(context, 250));
    });
  }

  bool _scrolled(ScrollNotification _) {
    for (final MapEntry(key: page, value: key) in _shown.entries) {
      final box = key.currentContext?.findRenderObject() as RenderBox?;
      if (box == null || !box.attached) continue;
      final top = box.localToGlobal(Offset.zero).dy;
      if (top <= 160 && top + box.size.height > 160) {
        if (page != _page) setState(() => _page = page);
        break;
      }
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final tone = toneOf(context, _app.shelf.settings);
    final settings = _app.shelf.settings;
    return Theme(
      data: dailyTheme(tone.isDark ? paperdenDark : paperdenLight),
      child: Builder(builder: (context) {
        final c = DailyLook.of(context);
        final text = Theme.of(context).textTheme;
        return PopScope(
          canPop: false,
          onPopInvokedWithResult: (gone, _) {
            if (!gone) Navigator.of(context).pop(_page);
          },
          child: Scaffold(
            backgroundColor: tone.paper,
            appBar: AppBar(
              leading: IconAction(icon: Icons.arrow_back, name: 'Back to the page', onPressed: () => Navigator.of(context).pop(_page)),
              title: Text(pageOf(_page, widget.words.count), style: text.titleMedium),
              shape: Border(bottom: BorderSide(color: c.rule)),
            ),
            body: NotificationListener<ScrollNotification>(
              onNotification: _scrolled,
              child: SelectionArea(
                child: CustomScrollView(center: _center, slivers: [
                  SliverList.builder(itemCount: widget.start - 1, itemBuilder: (_, i) => _pageAt(widget.start - 1 - i, tone)),
                  SliverList.builder(
                      key: _center,
                      itemCount: widget.words.count - widget.start + 1,
                      itemBuilder: (_, i) => _pageAt(widget.start + i, tone)),
                ]),
              ),
            ),
            bottomNavigationBar: Material(
              color: c.ground,
              shape: Border(top: BorderSide(color: c.rule)),
              child: SafeArea(
                top: false,
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  const VoiceBar(),
                  ToolRow([
                    Tool(Icons.text_decrease, 'Smaller', _size <= _smallest ? null : () => _resize(-3)),
                    Tool(Icons.text_increase, 'Bigger', _size >= _largest ? null : () => _resize(3)),
                    Tool(Icons.volume_up_outlined, 'Listen', () => _app.voice.start(widget.title, widget.words, _page)),
                    Tool(Icons.contrast, 'Appearance', () => _look(settings.lineSpace)),
                  ]),
                ]),
              ),
            ),
          ),
        );
      }),
    );
  }

  Future<void> _look(double space) => showPanel(
        context,
        title: 'Text appearance',
        builder: (context) => StatefulBuilder(builder: (context, refresh) {
          final settings = _app.shelf.settings;
          void change(void Function() job) {
            setState(job);
            _app.shelf.saveSoon();
            refresh(() {});
          }

          return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            ChoiceRow(
              label: 'Paper',
              options: {for (final tone in PageTone.values) tone: tone.label},
              picked: toneOf(context, settings),
              onPicked: (tone) => change(() => settings.tone = tone),
            ),
            const SizedBox(height: 20),
            ChoiceRow(
              label: 'Space between lines',
              options: {1.3: 'Small', 1.5: 'Middle', 1.9: 'Wide'},
              picked: settings.lineSpace,
              onPicked: (space) => change(() => settings.lineSpace = space),
            ),
          ]);
        }),
      );

  Widget _pageAt(int number, PageTone tone) {
    final key = _shown[number] ??= GlobalKey();
    return FutureBuilder(
      key: key,
      future: widget.words.page(number),
      builder: (context, words) {
        final small = TextStyle(fontFamily: dailyFont, fontSize: 14.5, color: tone.soft, fontWeight: FontWeight.w600);
        return Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (number != widget.start) ...[Text('Page $number', style: small), const SizedBox(height: 10)],
            if (words.hasError)
              const Notice('The words of this page cannot be read.', isProblem: true)
            else if (!words.hasData)
              const SizedBox(height: 600)
            else if (words.data!.isEmpty)
              ..._picture(number)
            else
              ..._blocks(words.data!, number, tone),
          ]),
        );
      },
    );
  }

  List<Widget> _picture(int number) => [
        AspectRatio(
          aspectRatio: widget.words.document.pages[number - 1].width / widget.words.document.pages[number - 1].height,
          child: PdfPageView(document: widget.words.document, pageNumber: number),
        ),
        const SizedBox(height: 10),
        const Notice('This page is a picture, so its words cannot be made bigger or read aloud. Go back to the page to zoom in.'),
      ];

  List<Widget> _blocks(PageWords words, int page, PageTone tone) {
    final voice = _app.voice;
    var index = 0;
    return [
      for (final block in words.blocks)
        () {
          final first = index;
          index += block.sentences.length;
          final heading = block.kind == BlockKind.heading;
          final style = TextStyle(
            fontFamily: block.rtl ? null : dailyFont,
            fontSize: heading ? _size * 1.18 : _size,
            height: block.rtl ? _app.shelf.settings.lineSpace + 0.35 : _app.shelf.settings.lineSpace,
            fontWeight: heading ? FontWeight.w700 : FontWeight.w400,
            color: tone.ink,
          );
          final reads = voice.on && voice.page == page && voice.sentence >= first && voice.sentence < index;
          return Padding(
            key: reads ? _spoken : null,
            padding: EdgeInsetsDirectional.only(top: heading ? _size * 0.5 : 0, bottom: _size * 0.8, start: block.kind == BlockKind.item ? 12 : 0),
            child: Semantics(
              header: heading,
              child: Text.rich(
                TextSpan(children: [
                  for (final (i, sentence) in block.sentences.indexed)
                    TextSpan(
                      text: i == block.sentences.length - 1 ? sentence.text : '${sentence.text} ',
                      style: reads && voice.sentence == first + i
                          ? TextStyle(backgroundColor: MarkColor.yellow.on(tone), color: inkOnMark)
                          : null,
                    ),
                ]),
                style: style,
                textScaler: TextScaler.noScaling,
                textDirection: block.rtl ? TextDirection.rtl : TextDirection.ltr,
                textAlign: TextAlign.start,
              ),
            ),
          );
        }(),
    ];
  }
}
