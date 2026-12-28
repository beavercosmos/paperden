import 'dart:async';

import 'package:daily_kit/daily_kit.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import 'look.dart';
import 'parts.dart';
import 'phone.dart';
import 'pictures.dart';
import 'run.dart';
import 'shelf.dart';
import 'tools.dart';

/// A place where files are: an app they came from, a folder of yours, or the starred ones.
class Where {
  const Where(this.name, this.icon, this.kind, this.count, this.has, {this.own = false});

  final String name;
  final IconData icon;
  final Kind kind;
  final int count;
  final bool Function(Entry) has;

  /// A folder that the reader made.
  final bool own;
}

Where _folder(Shelf shelf, String name) => Where(
  name,
  Icons.folder,
  Kind.pen,
  shelf.all.where((e) => shelf.folders[name]!.contains(e.file.path)).length,
  (e) => shelf.folders[name]?.contains(e.file.path) ?? false,
  own: true,
);

List<Where> wheres(Shelf shelf) {
  final starred = shelf.all.where((e) => e.book?.starred ?? false).length;
  return [
    if (starred > 0) Where('Starred', Icons.star, Kind.pen, starred, (e) => e.book?.starred ?? false),
    for (final name in shelf.folders.keys) _folder(shelf, name),
    for (final (place, count) in shelf.places)
      Where(
        place,
        switch (place) {
          'WhatsApp' || 'WhatsApp Business' || 'Telegram' => Icons.chat_outlined,
          'Downloads' => Icons.download_outlined,
          'Scans' => Icons.document_scanner_outlined,
          'Made in Paperden' => Icons.auto_stories_outlined,
          'Opened from another app' => Icons.input,
          _ => Icons.folder_outlined,
        },
        switch (place) {
          'WhatsApp' || 'WhatsApp Business' || 'Scans' => Kind.scan,
          'Downloads' || 'Telegram' => Kind.word,
          'Made in Paperden' => Kind.pdf,
          _ => Kind.plain,
        },
        count,
        (e) => e.file.place == place,
      ),
  ];
}

class FilesTab extends StatefulWidget {
  const FilesTab({this.where, super.key});

  final Where? where;

  @override
  State<FilesTab> createState() => FilesTabState();
}

class FilesTabState extends State<FilesTab> {
  final _typed = TextEditingController();
  final _field = FocusNode();
  final _scroll = ScrollController();
  late Where? _where = widget.where;
  Only _only = Only.all;
  final _picked = <String>{};

  @override
  void dispose() {
    _typed.dispose();
    _field.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void show(Where? where, {bool search = false}) {
    setState(() {
      _where = where;
      _only = Only.all;
      _typed.clear();
      _picked.clear();
    });
    if (_scroll.hasClients) _scroll.jumpTo(0);
    if (search) _field.requestFocus();
  }

  /// Undoes one step inside this place. False when there is none.
  bool back() {
    if (_picked.isEmpty && _typed.text.isEmpty && _where == null) return false;
    setState(() {
      if (_picked.isNotEmpty) {
        _picked.clear();
      } else if (_typed.text.isNotEmpty) {
        _typed.clear();
      } else {
        _where = null;
      }
    });
    return true;
  }

  void _pick(Entry entry) => setState(() => _picked.remove(entry.file.path) || _picked.add(entry.file.path));

  static const _orders = {Order.newest: 'Newest first', Order.name: 'By name', Order.size: 'Largest first'};

  @override
  Widget build(BuildContext context) {
    final shelf = App.of(context).shelf;
    return SafeArea(
      bottom: false,
      child: ListenableBuilder(
        listenable: shelf,
        builder: (context, _) {
          final entries = shelf.entries(search: _typed.text, only: _only, where: _where?.has);
          final groups = shelf.settings.order == Order.newest ? _byDay(entries) : [(null, entries)];
          return Column(
            children: [
              _picked.isEmpty ? _head(shelf) : _pickedBar(shelf, entries),
              Expanded(
                child: Scrollbar(
                  controller: _scroll,
                  child: CustomScrollView(
                    controller: _scroll,
                    slivers: [
                      SliverToBoxAdapter(child: _filters(shelf, entries.length)),
                      if (entries.isEmpty)
                        SliverPadding(
                          padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
                          sliver: SliverToBoxAdapter(
                            child: Semantics(liveRegion: true, child: Text(_empty(shelf), style: Theme.of(context).textTheme.bodyLarge)),
                          ),
                        ),
                      for (final (day, group) in groups) ...[
                        if (day != null && group.isNotEmpty) SliverToBoxAdapter(child: _DayTitle(day)),
                        _list(shelf, group, dated: day != 'Today' && day != 'Yesterday'),
                      ],
                      const SliverToBoxAdapter(child: SizedBox(height: 24)),
                    ],
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  static List<(String?, List<Entry>)> _byDay(List<Entry> entries) {
    const months = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final groups = <String, List<Entry>>{};
    for (final entry in entries) {
      final when = entry.file.modified;
      final days = today.difference(DateTime(when.year, when.month, when.day)).inDays;
      final name = days <= 0
          ? 'Today'
          : days == 1
          ? 'Yesterday'
          : days < 7
          ? 'Last 7 days'
          : when.year == now.year
          ? months[when.month - 1]
          : '${months[when.month - 1]} ${when.year}';
      (groups[name] ??= []).add(entry);
    }
    return [for (final MapEntry(:key, :value) in groups.entries) (key, value)];
  }

  String _empty(Shelf shelf) {
    if (_typed.text.trim().isNotEmpty) return 'No file has "${_typed.text.trim()}" in its name.';
    if (shelf.looking) return 'Looking for your files.';
    if (_where != null) return 'There is nothing in ${_where!.name}.';
    return switch (_only) {
      Only.word => 'There is no Word file on this phone.',
      Only.pdf => 'There is no PDF on this phone.',
      Only.all => 'There is no file here yet.',
    };
  }

  Widget _head(Shelf shelf) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 12, 4, 8),
    child: Row(
      children: [
        Expanded(
          child: TextField(
            controller: _typed,
            focusNode: _field,
            onChanged: (_) => setState(() {}),
            textInputAction: TextInputAction.search,
            decoration: InputDecoration(
              hintText: 'Search your files',
              prefixIcon: const Icon(Icons.search),
              suffixIcon: _typed.text.isEmpty ? null : IconAction(icon: Icons.close, name: 'Clear the search', onPressed: () => setState(_typed.clear)),
            ),
          ),
        ),
        IconAction(
          icon: Icons.folder_open,
          name: 'Open a file from somewhere else',
          onPressed: () async {
            final file = await App.of(context).phone.pickFile(word: true);
            if (file != null && mounted) await openBook(context, file);
          },
        ),
      ],
    ),
  );

  Widget _filters(Shelf shelf, int count) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 4, 4, 0),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            spacing: 8,
            children: [
              ChoiceRow(options: const {Only.all: 'All', Only.pdf: 'PDF', Only.word: 'Word'}, picked: _only, onPicked: (only) => setState(() => _only = only)),
              _WhereButton(_where, onPick: _choosePlace, onClear: () => setState(() => _where = null)),
            ],
          ),
        ),
        Row(
          children: [
            Expanded(
              child: Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 2,
                children: [
                  Text(count == 1 ? '1 file' : '$count files', style: Theme.of(context).textTheme.bodySmall),
                  TextButton.icon(onPressed: () => _order(shelf), icon: const Icon(Icons.sort, size: 20), label: Text(_orders[shelf.settings.order]!)),
                ],
              ),
            ),
          ],
        ),
      ],
    ),
  );

  Widget _pickedBar(Shelf shelf, List<Entry> entries) {
    final files = [
      for (final e in shelf.all)
        if (_picked.contains(e.file.path)) e.file,
    ];
    void done(void Function() job) {
      setState(_picked.clear);
      job();
    }

    return ColoredBox(
      color: DailyLook.of(context).soft,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(4, 4, 4, 6),
        child: Column(
          children: [
            Row(
              children: [
                IconAction(icon: Icons.close, name: 'Stop choosing', onPressed: () => setState(_picked.clear)),
                Expanded(
                  child: Semantics(liveRegion: true, child: Text('${files.length} chosen', style: Theme.of(context).textTheme.titleMedium)),
                ),
                TextButton(onPressed: () => setState(() => _picked.addAll([for (final e in entries) e.file.path])), child: const Text('Choose all')),
              ],
            ),
            ToolRow([
              Tool(Icons.library_add_outlined, 'Join', () => done(() => Tools.join(context, files))),
              Tool(Icons.create_new_folder_outlined, 'Folder', () => done(() => putInFolder(context, files))),
              Tool(Icons.delete_outline, 'Delete', () => done(() => deleteFiles(context, files))),
            ]),
          ],
        ),
      ),
    );
  }

  Future<void> _choosePlace() async {
    final shelf = App.of(context).shelf;
    final picked = await showPanel<Where>(
      context,
      title: 'Where to look',
      builder: (panel) => ListenableBuilder(
        listenable: shelf,
        builder: (panel, _) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final where in wheres(shelf))
              Row(
                children: [
                  Expanded(
                    child: PanelRow(
                      null,
                      where.name,
                      leading: KindTile(where.icon, where.kind, size: 42),
                      detail: where.count == 1 ? '1 file' : '${where.count} files',
                      onTap: () => Navigator.pop(panel, where),
                    ),
                  ),
                  if (where.own)
                    IconAction(
                      icon: Icons.folder_off_outlined,
                      name: 'Remove the folder ${where.name}, its files stay',
                      onPressed: () {
                        shelf.folders.remove(where.name);
                        shelf.save();
                      },
                    ),
                ],
              ),
          ],
        ),
      ),
    );
    if (!mounted) return;
    if (picked != null) return setState(() => _where = picked);
    if (_where?.own ?? false) {
      if (!shelf.folders.containsKey(_where!.name)) setState(() => _where = null);
    }
  }

  Future<void> _order(Shelf shelf) => showPanel(
    context,
    title: 'Order',
    builder: (panel) => ChoiceRow(
      options: _orders,
      picked: shelf.settings.order,
      onPicked: (order) {
        shelf.settings.order = order;
        shelf.save();
        Navigator.pop(panel);
      },
    ),
  );

  void _tap(Entry entry) => _picked.isEmpty ? openBook(context, entry.file) : _pick(entry);

  void _more(Entry entry) => showFileMenu(context, entry, onChoose: () => _pick(entry));

  Widget _list(Shelf shelf, List<Entry> entries, {required bool dated}) => SliverList.builder(
    itemCount: entries.length,
    itemBuilder: (context, i) => FileRow(
      entries[i],
      dated: dated,
      choosing: _picked.isNotEmpty,
      picked: _picked.contains(entries[i].file.path),
      onTap: () => _tap(entries[i]),
      onHold: () => _pick(entries[i]),
      onMore: () => _more(entries[i]),
    ),
  );
}

class _Tick extends StatelessWidget {
  const _Tick();

  @override
  Widget build(BuildContext context) {
    final c = DailyLook.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(color: c.mark.withValues(alpha: 0.35), borderRadius: BorderRadius.circular(12)),
      child: Center(
        child: CircleAvatar(
          radius: 14,
          backgroundColor: c.ink,
          child: Icon(Icons.check, size: 20, color: c.ground),
        ),
      ),
    );
  }
}

class _DayTitle extends StatelessWidget {
  const _DayTitle(this.words);

  final String words;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
    child: Semantics(header: true, child: Text(words, style: Theme.of(context).textTheme.titleMedium)),
  );
}

class _WhereButton extends StatelessWidget {
  const _WhereButton(this.where, {required this.onPick, required this.onClear});

  final Where? where;
  final VoidCallback onPick;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final c = DailyLook.of(context);
    final on = where != null;
    final style = Theme.of(context).textTheme.labelLarge!.copyWith(color: on ? c.ground : c.ink);
    return Material(
      color: on ? c.ink : c.soft,
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: Semantics(
              button: true,
              label: on ? 'Place: ${where!.name}. Change' : 'All places. Change',
              onTap: onPick,
              child: ExcludeSemantics(
                child: InkWell(
                  onTap: onPick,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 48),
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(14, 10, on ? 4 : 8, 10),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(child: Text(where?.name ?? 'All places', style: style)),
                          if (!on) Icon(Icons.expand_more, color: style.color),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          if (on)
            IconButton(
              icon: Icon(Icons.close, color: c.ground),
              tooltip: 'Show all places',
              onPressed: onClear,
            ),
        ],
      ),
    );
  }
}

class FileRow extends StatelessWidget {
  const FileRow(
    this.entry, {
    required this.onTap,
    required this.onMore,
    this.onHold,
    this.dated = true,
    this.lines = 2,
    this.choosing = false,
    this.picked = false,
    super.key,
  });

  final Entry entry;
  final VoidCallback onTap;
  final VoidCallback onMore;
  final VoidCallback? onHold;

  /// The day is written on the row. Not needed under a heading that says it.
  final bool dated;

  /// How many lines the name may take.
  final int lines;
  final bool choosing;
  final bool picked;

  @override
  Widget build(BuildContext context) {
    final c = DailyLook.of(context);
    final text = Theme.of(context).textTheme;
    final file = entry.file, book = entry.book;
    final facts = [
      if (file.isWord) 'Word',
      if (book != null && book.pages > 0) book.read >= 1 ? 'Read' : 'Page\u00A0${book.page}/${book.pages}',
      file.place,
      if (dated) dayWords(file.modified, DateTime.now()).replaceFirst('Today', 'today').replaceFirst('Yesterday', 'yesterday'),
      if (lines > 1) sizeWords(file.size),
    ].where((w) => w.isNotEmpty).join(', ');
    return ColoredBox(
      color: picked ? c.soft : c.soft.withValues(alpha: 0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: MergeSemantics(
              child: Semantics(
                button: true,
                selected: choosing ? picked : null,
                child: InkWell(
                  onTap: onTap,
                  onLongPress: onHold,
                  child: Padding(
                    padding: const EdgeInsetsDirectional.fromSTEB(16, 6, 8, 6),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Stack(
                          children: [
                            FileSign(file, pdf: App.of(context).shelf.pagesOf(entry)),
                            if (picked) const Positioned.fill(child: _Tick()),
                          ],
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(breakable(file.title), style: text.titleMedium, maxLines: lines, overflow: TextOverflow.ellipsis),
                              const SizedBox(height: 1),
                              Row(
                                children: [
                                  if (book?.starred ?? false)
                                    Padding(
                                      padding: const EdgeInsets.only(right: 4),
                                      child: Icon(Icons.star, size: 16, color: Kind.pen.on(c), semanticLabel: 'Starred'),
                                    ),
                                  Expanded(
                                    child: Text(facts, style: text.bodySmall, maxLines: 1, overflow: TextOverflow.ellipsis),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          if (!choosing)
            Padding(
              padding: const EdgeInsetsDirectional.only(top: 2, end: 4),
              child: IconAction(icon: Icons.more_vert, name: 'More for ${file.title}', onPressed: onMore),
            ),
        ],
      ),
    );
  }
}

/// Everything that can be done with one file.
Future<void> showFileMenu(BuildContext context, Entry entry, {VoidCallback? onChoose}) {
  final app = App.of(context);
  final file = entry.file;
  final starred = entry.book?.starred ?? false;
  return showPanel(
    context,
    title: file.title,
    builder: (panel) {
      void then(void Function() job) {
        Navigator.pop(panel);
        job();
      }

      final c = DailyLook.of(panel);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PanelRow(Icons.share_outlined, 'Share', onTap: () => then(() => app.phone.share(file.path, file.name))),
          ..._toolRows(context, file, then),
          const Divider(height: 20),
          PanelRow(
            starred ? Icons.star : Icons.star_outline,
            starred ? 'Take the star away' : 'Give it a star',
            onTap: () => then(() => _star(app.shelf, entry, !starred)),
          ),
          PanelRow(Icons.create_new_folder_outlined, 'Put it in a folder', onTap: () => then(() => putInFolder(context, [file]))),
          PanelRow(Icons.drive_file_rename_outline, 'Rename', onTap: () => then(() => _rename(context, file))),
          if (onChoose != null) PanelRow(Icons.check_box_outlined, 'Choose several files', onTap: () => then(onChoose)),
          PanelRow(
            null,
            'Delete',
            leading: Icon(Icons.delete_outline, size: 25, color: c.danger),
            onTap: () => then(() => deleteFiles(context, [file])),
          ),
          const Divider(height: 20),
          Text('${file.place}, ${dayWords(file.modified, DateTime.now())}, ${sizeWords(file.size)}', style: Theme.of(panel).textTheme.bodyMedium),
          const SizedBox(height: 4),
          Text(_where(file.path), style: Theme.of(panel).textTheme.bodySmall),
        ],
      );
    },
  );
}

/// The folder in words that a person knows from the file list of the phone.
String _where(String path) => p.dirname(path).replaceFirst(RegExp(r'^/storage/emulated/0/?'), 'Phone/').split('/').where((part) => part.isNotEmpty).join(', ');

List<Widget> _toolRows(BuildContext context, DocFile file, void Function(void Function()) then) => [
  if (file.isWord)
    PanelRow(Icons.picture_as_pdf_outlined, 'Save as PDF', onTap: () => then(() => Tools.wordToPdf(context, file)))
  else
    PanelRow(Icons.edit_document, 'Save as Word', onTap: () => then(() => Tools.pdfToWordFile(context, file))),
  PanelRow(Icons.draw_outlined, 'Sign', onTap: () => then(() => Tools.sign(context, file))),
  if (!file.isWord) PanelRow(Icons.compress, 'Make it smaller', onTap: () => then(() => Tools.smaller(context, file))),
  PanelRow(Icons.library_add_outlined, 'Join with other files or photos', onTap: () => then(() => Tools.join(context, [file]))),
];

Future<void> _star(Shelf shelf, Entry entry, bool on) async {
  final book = entry.book ?? await shelf.know(entry.file);
  book.starred = on;
  await shelf.save();
}

Future<void> _rename(BuildContext context, DocFile file) async {
  final shelf = App.of(context).shelf;
  String? problem;
  final typed = TextEditingController(text: file.title);
  typed.selection = TextSelection(baseOffset: 0, extentOffset: typed.text.length);
  await showPanel<void>(
    context,
    title: 'Rename',
    builder: (panel) => StatefulBuilder(
      builder: (panel, refresh) {
        Future<void> save() async {
          final name = typed.text.trim().replaceAll(RegExp(r'[\\/:*?"<>|]'), ' ').trim();
          if (name.isEmpty) return refresh(() => problem = 'Write a name first.');
          if (name == file.title) return Navigator.pop(panel);
          try {
            await shelf.rename(file, name);
            if (panel.mounted) Navigator.pop(panel);
          } on PlatformException catch (error) {
            refresh(() => problem = error.message == 'exists' ? 'A file with this name is already there.' : 'Android does not allow this file to be renamed.');
          }
        }

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: typed,
              autofocus: true,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => save(),
              decoration: InputDecoration(labelText: 'Name', errorText: problem),
            ),
            const SizedBox(height: 16),
            MainButton('Save', onPressed: save),
          ],
        );
      },
    ),
  );
}

Future<void> putInFolder(BuildContext context, List<DocFile> files) async {
  final shelf = App.of(context).shelf;
  final paths = [for (final file in files) file.path];
  final typed = TextEditingController();
  final name = await showPanel<String>(
    context,
    title: files.length == 1 ? 'Put it in a folder' : 'Put ${files.length} files in a folder',
    builder: (panel) => StatefulBuilder(
      builder: (panel, refresh) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final MapEntry(key: name, value: inside) in shelf.folders.entries)
            PanelRow(
              null,
              name,
              leading: const KindTile(Icons.folder, Kind.pen, size: 42),
              detail: paths.every(inside.contains) ? 'Already in here. Tap to take it out' : null,
              onTap: () => Navigator.pop(panel, name),
            ),
          const SizedBox(height: 8),
          TextField(
            controller: typed,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(labelText: 'New folder', hintText: 'For example Rent, or Exams'),
            onChanged: (_) => refresh(() {}),
          ),
          const SizedBox(height: 12),
          MainButton('Make the folder', onPressed: typed.text.trim().isEmpty ? null : () => Navigator.pop(panel, typed.text.trim())),
        ],
      ),
    ),
  );
  if (name == null) return;
  final inside = shelf.folders[name] ??= {};
  final out = paths.every(inside.contains);
  out ? inside.removeAll(paths) : inside.addAll(paths);
  if (out && inside.isEmpty) shelf.folders.remove(name);
  await shelf.save();
  if (!context.mounted) return;
  showUndo(
    context,
    out ? 'Taken out of $name' : 'Now in $name',
    onUndo: () {
      final now = shelf.folders[name] ??= {};
      out ? now.addAll(paths) : now.removeAll(paths);
      if (now.isEmpty) shelf.folders.remove(name);
      shelf.save();
    },
  );
}

Future<void> deleteFiles(BuildContext context, List<DocFile> files) async {
  final app = App.of(context);
  final back = <Future<void> Function()>[];
  String? stuck;
  for (final file in files) {
    try {
      back.add(await app.shelf.remove(file, p.join(app.data, 'bin')));
    } on PlatformException {
      stuck = file.title;
    }
  }
  if (!context.mounted) return;
  if (back.isEmpty) return showUndo(context, 'Android does not allow $stuck to be deleted.');
  showUndo(
    context,
    back.length == 1 ? '${files.first.title} deleted' : '${back.length} files deleted',
    onUndo: () async {
      for (final undo in back.reversed) {
        await undo();
      }
    },
  );
}
