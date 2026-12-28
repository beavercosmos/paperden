import 'dart:async';
import 'dart:io';

import 'package:daily_kit/daily_kit.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart';

import 'clock.dart';
import 'look.dart';
import 'office.dart';
import 'parts.dart';
import 'phone.dart';
import 'pictures.dart';
import 'reader.dart';
import 'shelf.dart';

/// Opens a document from anywhere in the app. Word files get their pages first.
Future<void> openBook(BuildContext context, DocFile file, {bool fromOutside = false}) async {
  final app = App.of(context);
  final navigator = Navigator.of(context);
  final messages = ScaffoldMessenger.of(context);
  final slow = file.isWord ? Timer(const Duration(milliseconds: 250), () => _showOpening(navigator, file)) : null;
  void close() {
    slow?.cancel();
    if (_opening) navigator.pop();
  }

  clockStart(file.isWord ? 'word' : 'pdf');
  final Book book;
  try {
    final engine = startEngine();
    book = await app.shelf.open(file);
    await engine;
  } on WordProblem catch (problem) {
    close();
    messages.showSnackBar(SnackBar(content: Text(problem.words)));
    return;
  } on Exception {
    close();
    messages.showSnackBar(SnackBar(content: Text('${file.title} is not on this phone any more.')));
    return app.shelf.look();
  }
  close();
  await navigator.push(_grow((_) => ReaderScreen(book, fromOutside: fromOutside)));
  if (app.shelf.inUse == book) app.shelf.inUse = null;
  await app.shelf.save();
  await app.shelf.look();
}

bool _opening = false;

void _showOpening(NavigatorState navigator, DocFile file) {
  _opening = true;
  navigator
      .push(PageRouteBuilder<void>(
        opaque: false,
        barrierColor: const Color(0x55000000),
        pageBuilder: (context, _, _) => PopScope(
          canPop: false,
          child: Center(child: _Working('Opening ${file.title}', null)),
        ),
      ))
      .whenComplete(() => _opening = false);
}

/// The page rises a little and grows into place.
Route<T> _grow<T>(WidgetBuilder builder) => PageRouteBuilder<T>(
      transitionDuration: const Duration(milliseconds: 230),
      reverseTransitionDuration: const Duration(milliseconds: 180),
      pageBuilder: (context, _, _) => builder(context),
      transitionsBuilder: (context, animation, _, child) {
        if (MediaQuery.disableAnimationsOf(context)) return child;
        final soft = CurvedAnimation(parent: animation, curve: Curves.easeOutCubic, reverseCurve: Curves.easeIn);
        return FadeTransition(opacity: soft, child: ScaleTransition(scale: Tween(begin: 0.94, end: 1.0).animate(soft), child: child));
      },
    );

Future<T?> goTo<T>(BuildContext context, Widget screen) => Navigator.of(context).push<T>(_grow((_) => screen));

class _Working extends StatelessWidget {
  const _Working(this.words, this.part);

  final String words;
  final double? part;

  @override
  Widget build(BuildContext context) => Material(
        type: MaterialType.transparency,
        child: Container(
          margin: const EdgeInsets.all(32),
          padding: const EdgeInsets.all(24),
          constraints: const BoxConstraints(maxWidth: 420),
          decoration: BoxDecoration(color: DailyLook.of(context).sheet, borderRadius: BorderRadius.circular(24)),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Semantics(liveRegion: true, child: Text(words, style: Theme.of(context).textTheme.titleMedium, maxLines: 3, overflow: TextOverflow.ellipsis)),
            const SizedBox(height: 18),
            ClipRRect(borderRadius: BorderRadius.circular(4), child: LinearProgressIndicator(value: part, minHeight: 6)),
          ]),
        ),
      );
}

/// Runs a tool, shows how far it is, and then the finished file.
Future<DocFile?> runTool(BuildContext context, String words, Future<DocFile> Function(void Function(double? part) say) job, {bool showIt = true}) async {
  final app = App.of(context);
  final navigator = Navigator.of(context);
  final part = ValueNotifier<double?>(null);
  var open = true;
  unawaited(navigator
      .push(PageRouteBuilder<void>(
        opaque: false,
        barrierColor: const Color(0x55000000),
        pageBuilder: (context, _, _) => PopScope(
          canPop: false,
          child: Center(child: ValueListenableBuilder(valueListenable: part, builder: (_, value, _) => _Working(words, value))),
        ),
      ))
      .whenComplete(() => open = false));
  DocFile? made;
  String? problem;
  try {
    made = await job((value) => part.value = value);
    app.shelf.add(made);
  } on WordProblem catch (error) {
    problem = error.words;
  } on PdfPasswordException {
    problem = 'This PDF is locked with a password, so it cannot be changed.';
  } on PdfException {
    problem = 'This PDF is damaged, or it is not a real PDF.';
  } on FileSystemException {
    problem = 'The file could not be saved. Check if the phone has space left.';
  } on Exception {
    problem = 'That did not work. Check if the phone has space left, then try again.';
  }
  if (open) navigator.pop();
  if (!context.mounted) return made;
  if (problem != null) {
    showUndo(context, problem);
    return null;
  }
  unawaited(app.phone.tick('done'));
  if (showIt) await showResult(context, made!);
  return made;
}

Future<void> showResult(BuildContext context, DocFile made, {String? note}) => showPanel(
      context,
      title: 'Done',
      builder: (panel) {
        final app = App.of(context);
        final text = Theme.of(panel).textTheme;
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SizedBox(width: 74, child: PagePicture(made)),
            const SizedBox(width: 16),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(made.title, style: text.titleMedium),
                const SizedBox(height: 4),
                Text('${sizeWords(made.size)}, saved in Download, Paperden${made.place == 'Scans' ? ', Scans' : ''}', style: text.bodySmall),
                if (note != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(note, style: text.bodyMedium)),
              ]),
            ),
          ]),
          const SizedBox(height: 20),
          Row(children: [
            Expanded(
              child: SideButton('Share', icon: Icons.share_outlined, onPressed: () {
                Navigator.pop(panel);
                app.phone.share(made.path, made.name);
              }),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: MainButton('Open', onPressed: () {
                Navigator.pop(panel);
                openBook(context, made);
              }),
            ),
          ]),
        ]);
      },
    );

/// Lets the reader choose one of the files on the phone.
Future<DocFile?> chooseFile(BuildContext context, {required String title, Only only = Only.all}) async {
  final app = App.of(context);
  final typed = TextEditingController();
  final picked = await showPanel<Object>(
    context,
    title: title,
    builder: (panel) => StatefulBuilder(builder: (panel, refresh) {
      final entries = app.shelf.entries(search: typed.text, only: only);
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        TextField(
          controller: typed,
          onChanged: (_) => refresh(() {}),
          decoration: const InputDecoration(hintText: 'Search', prefixIcon: Icon(Icons.search)),
        ),
        const SizedBox(height: 8),
        for (final entry in entries.take(30))
          PanelRow(null, entry.file.title,
              leading: FileSign(entry.file, pdf: app.shelf.pagesOf(entry)),
              detail: '${entry.file.place}, ${dayWords(entry.file.modified, DateTime.now())}, ${sizeWords(entry.file.size)}',
              onTap: () => Navigator.pop(panel, entry.file)),
        if (entries.isEmpty) const Padding(padding: EdgeInsets.all(12), child: Text('No file fits here.')),
        const SizedBox(height: 8),
        SideButton('Look somewhere else on the phone', icon: Icons.folder_open, onPressed: () => Navigator.pop(panel, true)),
      ]);
    }),
  );
  if (picked is DocFile) return picked;
  if (picked == true) return app.phone.pickFile(pdf: only != Only.word, word: only != Only.pdf);
  return null;
}
