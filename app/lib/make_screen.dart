import 'dart:io';

import 'package:daily_kit/daily_kit.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart';

import 'look.dart';
import 'make.dart';
import 'parts.dart';
import 'phone.dart';
import 'run.dart';
import 'shelf.dart';

/// Photos and PDFs become one new PDF. Gives back the file that was made.
class MakeScreen extends StatefulWidget {
  const MakeScreen({this.files = const [], super.key});

  final List<DocFile> files;

  @override
  State<MakeScreen> createState() => _MakeScreenState();
}

class _MakeScreenState extends State<MakeScreen> {
  final _parts = <Part>[];
  final _name = TextEditingController();
  bool _busy = false;
  String? _problem;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      for (final file in widget.files) {
        if (mounted) await _add(file);
      }
    });
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _add(DocFile file) async {
    final app = App.of(context);
    setState(() => _busy = true);
    try {
      final pdf = file.isWord ? await app.shelf.words!.of(file, await fingerprint(File(file.path))) : file.path;
      final document = await PdfDocument.openFile(pdf);
      final pages = document.pages.length;
      await document.dispose();
      _parts.add(FilePart(file, pages, pdf: pdf));
      if (_name.text.isEmpty) _name.text = '${file.title} together';
      _problem = null;
    } on PdfPasswordException {
      _problem = '${file.title} is locked with a password, so it cannot be put into a new PDF.';
    } on Exception {
      _problem = '${file.title} cannot be read. It is damaged, or it is not a real document.';
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _addPhotos() async {
    final phone = App.of(context).phone;
    setState(() {
      _busy = true;
      _problem = null;
    });
    try {
      for (final photo in await phone.pickPhotos()) {
        final picture = await phone.finishPage(photo.path, corners: photo.sure > 0.8 ? photo.corners : null, look: photo.sure > 0.8 ? 1 : 0);
        _parts.add(PhotoPart(photo, picture)..clean = photo.sure > 0.8);
        if (mounted) setState(() {});
      }
      if (_name.text.isEmpty && _parts.isNotEmpty) _name.text = 'Photos ${dayWords(DateTime.now(), DateTime(0))}';
    } on PlatformException {
      _problem = 'The photo could not be read. Try another one.';
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _switch(PhotoPart part) async {
    setState(() => _busy = true);
    final clean = !part.clean;
    part
      ..picture = await App.of(context).phone.finishPage(part.photo.path, corners: clean ? part.photo.corners : null, look: clean ? 1 : 0)
      ..clean = clean;
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _addFile() async {
    final file = await chooseFile(context, title: 'Add a file');
    if (file != null && mounted) await _add(file);
  }

  Future<void> _save() async {
    final app = App.of(context);
    setState(() {
      _busy = true;
      _problem = null;
    });
    try {
      final made = await putTogether(_parts, app.cache);
      final file = await app.phone.publish(made.path, safeName(_name.text));
      if (mounted) Navigator.of(context).pop(file);
    } on Exception {
      if (mounted) {
        setState(() {
          _busy = false;
          _problem = 'The PDF could not be saved. Check if the phone has space left, then save again.';
        });
      }
    }
  }

  int get _pages => _parts.fold(0, (sum, part) => sum + (part is FilePart ? part.pages : 1));

  void _move(int from, int step) => setState(() => _parts.insert(from + step, _parts.removeAt(from)));

  void _remove(int i) {
    final part = _parts[i];
    setState(() => _parts.removeAt(i));
    showUndo(context, 'Taken out', onUndo: () => setState(() => _parts.insert(i.clamp(0, _parts.length), part)));
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final pages = _pages;
    return PopScope(
      canPop: _parts.isEmpty,
      onPopInvokedWithResult: (gone, _) async {
        if (gone) return;
        final navigator = Navigator.of(context);
        if (await askFirst(context,
            title: 'Leave without saving?', body: 'The new PDF is not saved yet.', action: 'Leave without saving', keep: 'Stay here')) {
          navigator.pop();
        }
      },
      child: Scaffold(
        appBar: AppBar(
          leading: IconAction(icon: Icons.arrow_back, name: 'Back', onPressed: () => Navigator.of(context).maybePop()),
          title: const Text('Join'),
        ),
        body: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 24), children: [
          Text('Add files or photos. They become the pages, in this order.', style: text.bodyLarge),
          const SizedBox(height: 14),
          Wrap(spacing: 10, runSpacing: 10, children: [
            SideButton('Add a file', icon: Icons.note_add_outlined, onPressed: _busy ? null : _addFile),
            SideButton('Add photos', icon: Icons.photo_library_outlined, onPressed: _busy ? null : _addPhotos),
          ]),
          const SizedBox(height: 16),
          if (_problem != null) ...[Notice(_problem!, isProblem: true), const SizedBox(height: 16)],
          for (final (i, part) in _parts.indexed) ...[if (i > 0) const Divider(), _row(i, part)],
          if (_parts.isNotEmpty) ...[
            const SizedBox(height: 20),
            TextField(
              controller: _name,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(labelText: 'Name of the new PDF'),
            ),
          ],
          if (_busy) ...[const SizedBox(height: 20), const LinearProgressIndicator(semanticsLabel: 'Working')],
        ]),
        bottomNavigationBar: _parts.isEmpty
            ? null
            : SafeArea(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                  child: MainButton(pages == 1 ? 'Save 1 page as a PDF' : 'Save $pages pages as a PDF', onPressed: _busy ? null : _save),
                ),
              ),
      ),
    );
  }

  Widget _row(int i, Part part) {
    final name = 'part ${i + 1}';
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(
          width: 64,
          child: switch (part) {
            PhotoPart() => AspectRatio(
                aspectRatio: 1 / 1.32,
                child: Image.file(File(part.picture.path), fit: BoxFit.cover, cacheWidth: 200, semanticLabel: 'Photo, $name')),
            FilePart() => PagePicture(part.file, pdf: part.pdf),
          },
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(part.name, style: text.titleMedium),
            Text(part is FilePart ? '${part.pages} ${part.pages == 1 ? 'page' : 'pages'}' : '1 page', style: text.bodySmall),
            Wrap(children: [
              IconAction(icon: Icons.arrow_upward, name: 'Move $name up', onPressed: i == 0 || _busy ? null : () => _move(i, -1)),
              IconAction(icon: Icons.arrow_downward, name: 'Move $name down', onPressed: i == _parts.length - 1 || _busy ? null : () => _move(i, 1)),
              IconAction(icon: Icons.delete_outline, name: 'Take $name out', onPressed: _busy ? null : () => _remove(i)),
              if (part is PhotoPart)
                TextButton(
                  onPressed: _busy ? null : () => _switch(part),
                  child: Text(part.clean ? 'Use it as taken' : 'Clean the page'),
                ),
            ]),
          ]),
        ),
      ]),
    );
  }
}

/// Choose pages of a document and save them as a new PDF.
class TakeOutScreen extends StatefulWidget {
  const TakeOutScreen({required this.document, required this.title, required this.start, super.key});

  final PdfDocument document;
  final String title;
  final int start;

  @override
  State<TakeOutScreen> createState() => _TakeOutScreenState();
}

class _TakeOutScreenState extends State<TakeOutScreen> {
  late final _typed = TextEditingController(text: '${widget.start}');
  late List<int>? _pages = [widget.start];
  bool _busy = false;
  String? _problem;

  @override
  void dispose() {
    _typed.dispose();
    super.dispose();
  }

  void _toggle(int page) {
    final pages = {...?_pages};
    if (!pages.remove(page)) pages.add(page);
    final sorted = pages.toList()..sort();
    setState(() {
      _pages = sorted.isEmpty ? null : sorted;
      _typed.text = _asRanges(sorted);
    });
  }

  static String _asRanges(List<int> pages) {
    final parts = <String>[];
    for (var i = 0; i < pages.length; i++) {
      final first = pages[i];
      while (i + 1 < pages.length && pages[i + 1] == pages[i] + 1) {
        i++;
      }
      parts.add(first == pages[i] ? '$first' : '$first-${pages[i]}');
    }
    return parts.join(', ');
  }

  Future<void> _save() async {
    final app = App.of(context);
    setState(() {
      _busy = true;
      _problem = null;
    });
    try {
      final made = await takeOut(widget.document, _pages!, app.cache);
      final file = await app.phone.publish(made.path, safeName('${widget.title}, pages ${_typed.text.trim()}'));
      if (mounted) Navigator.of(context).pop(file);
    } on Exception {
      if (mounted) {
        setState(() {
          _busy = false;
          _problem = 'The pages could not be saved. Check if the phone has space left, then save again.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final count = widget.document.pages.length;
    final picked = _pages?.length ?? 0;
    return Scaffold(
      appBar: AppBar(
        leading: IconAction(icon: Icons.arrow_back, name: 'Back', onPressed: () => Navigator.of(context).pop()),
        title: const Text('Take out pages'),
      ),
      body: CustomScrollView(slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
          sliver: SliverList.list(children: [
            if (_problem != null) ...[Notice(_problem!, isProblem: true), const SizedBox(height: 16)],
            TextField(
              controller: _typed,
              decoration: InputDecoration(
                labelText: 'Pages',
                helperText: 'For example 1-3, 7. Or tap the pages below.',
                helperMaxLines: 3,
                errorText: _pages == null ? 'Write page numbers from 1 to $count, for example 1-3, 7.' : null,
              ),
              onChanged: (text) => setState(() => _pages = readPages(text, count)),
            ),
          ]),
        ),
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          sliver: SliverGrid.builder(
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: 150, mainAxisSpacing: 12, crossAxisSpacing: 12, childAspectRatio: 0.7),
            itemCount: count,
            itemBuilder: (context, i) => _PageCell(widget.document, i + 1, _pages?.contains(i + 1) ?? false, () => _toggle(i + 1)),
          ),
        ),
        const SliverToBoxAdapter(child: SizedBox(height: 24)),
      ]),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: MainButton(
            picked == 0 ? 'Choose pages first' : (picked == 1 ? 'Save 1 page as a new PDF' : 'Save $picked pages as a new PDF'),
            onPressed: picked == 0 || _busy ? null : _save,
          ),
        ),
      ),
    );
  }
}

class _PageCell extends StatelessWidget {
  const _PageCell(this.document, this.number, this.picked, this.onTap);

  final PdfDocument document;
  final int number;
  final bool picked;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = DailyLook.of(context);
    return Semantics(
      button: true,
      checked: picked,
      label: 'Page $number',
      onTap: onTap,
      child: ExcludeSemantics(
        child: InkWell(
          onTap: onTap,
          child: DecoratedBox(
            decoration: BoxDecoration(border: Border.all(color: picked ? c.ink : c.rule, width: picked ? 3 : 1)),
            child: Stack(children: [
              Positioned.fill(child: Padding(padding: const EdgeInsets.all(4), child: PdfPageView(document: document, pageNumber: number, maximumDpi: 60, decoration: const BoxDecoration()))),
              Align(
                alignment: Alignment.bottomRight,
                child: Container(
                  color: picked ? c.ink : c.ground,
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    if (picked) Icon(Icons.check, size: 18, color: c.ground),
                    Text('$number', style: Theme.of(context).textTheme.labelLarge!.copyWith(color: picked ? c.ground : c.ink)),
                  ]),
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}
