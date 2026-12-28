import 'dart:async';

import 'package:daily_kit/daily_kit.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'files.dart';
import 'look.dart';
import 'opener.dart';
import 'parts.dart';
import 'pictures.dart';
import 'run.dart';
import 'shelf.dart';
import 'tools.dart';

/// The frame of the app: three places and the camera, always in reach of the thumb.
class HomeScreen extends StatefulWidget {
  const HomeScreen({this.start = 0, super.key});

  final int start;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  late int _at = widget.start;
  late final _seen = {_at};
  final _files = GlobalKey<FilesTabState>();
  Where? _where;

  void _go(int at) => setState(() {
        _at = at;
        _seen.add(at);
      });

  void _show({Where? where, bool search = false}) {
    _where = where;
    _go(1);
    WidgetsBinding.instance.addPostFrameCallback((_) => _files.currentState?.show(where, search: search));
  }

  @override
  Widget build(BuildContext context) {
    final dark = DailyLook.of(context).isDark;
    final icons = dark ? Brightness.light : Brightness.dark;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        systemNavigationBarColor: Colors.transparent,
        statusBarIconBrightness: icons,
        systemNavigationBarIconBrightness: icons,
      ),
      child: PopScope(
        canPop: _at == 0,
        onPopInvokedWithResult: (gone, _) {
          if (gone) return;
          if (_at == 1 && (_files.currentState?.back() ?? false)) return;
          _go(0);
        },
        child: Scaffold(
          body: IndexedStack(index: _at, children: [
            HomeTab(onShow: _show),
            _seen.contains(1) ? FilesTab(key: _files, where: _where) : const SizedBox(),
            _seen.contains(2) ? const ToolsScreen() : const SizedBox(),
          ]),
          bottomNavigationBar: _Places(at: _at, onGo: _go, onScan: () => Tools.scan(context)),
        ),
      ),
    );
  }
}

class _Places extends StatelessWidget {
  const _Places({required this.at, required this.onGo, required this.onScan});

  final int at;
  final ValueChanged<int> onGo;
  final VoidCallback onScan;

  @override
  Widget build(BuildContext context) {
    final c = DailyLook.of(context);
    // Very large words need the whole width, so Scan gets its word under the sign like the others.
    final large = MediaQuery.textScalerOf(context).scale(10) > 13;
    return DecoratedBox(
      decoration: BoxDecoration(color: c.sheet, border: Border(top: BorderSide(color: c.rule))),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
          child: Row(children: [
            _Place(Icons.home_outlined, Icons.home, 'Home', at == 0, () => onGo(0)),
            _Place(Icons.folder_outlined, Icons.folder, 'Files', at == 1, () => onGo(1)),
            _Place(Icons.handyman_outlined, Icons.handyman, 'Tools', at == 2, () => onGo(2)),
            if (large) _Place(Icons.document_scanner_outlined, Icons.document_scanner, 'Scan', false, onScan) else Expanded(
              flex: 4,
              child: Padding(
                padding: const EdgeInsets.only(left: 6),
                child: _ScanButton(onScan),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}

class _Place extends StatelessWidget {
  const _Place(this.icon, this.iconOn, this.name, this.on, this.onTap);

  final IconData icon;
  final IconData iconOn;
  final String name;
  final bool on;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = DailyLook.of(context);
    return Expanded(
      flex: 3,
      child: Semantics(
        button: true,
        selected: on,
        label: name,
        onTap: onTap,
        child: ExcludeSemantics(
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(14),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 56),
              child: Column(mainAxisAlignment: MainAxisAlignment.center, mainAxisSize: MainAxisSize.min, children: [
                AnimatedContainer(
                  duration: motion(context, 160),
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
                  decoration: BoxDecoration(color: on ? c.soft : c.soft.withValues(alpha: 0), borderRadius: BorderRadius.circular(14)),
                  child: Icon(on ? iconOn : icon, size: 25, color: on ? c.ink : c.inkSoft),
                ),
                const SizedBox(height: 5),
                Text(name,
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.labelMedium!.copyWith(color: on ? c.ink : c.inkSoft)),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

/// What you need now: the document you were in, the newest files, and where the others are.
class HomeTab extends StatelessWidget {
  const HomeTab({required this.onShow, super.key});

  final void Function({Where? where, bool search}) onShow;

  @override
  Widget build(BuildContext context) {
    final app = App.of(context);
    final shelf = app.shelf;
    final text = Theme.of(context).textTheme;
    return SafeArea(
      bottom: false,
      child: ListenableBuilder(
        listenable: shelf,
        builder: (context, _) {
          final current = shelf.current;
          final newest = shelf.newest.where((e) => e.book == null || e.book != current).take(8).toList();
          final empty = shelf.all.isEmpty;
          return ListView(padding: const EdgeInsets.only(bottom: 28), children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 8, 10),
              child: Row(children: [
                Expanded(child: Semantics(header: true, child: Text('Paperden', style: text.headlineMedium))),
                IconAction(icon: Icons.search, name: 'Search your files', onPressed: () => onShow(search: true)),
                IconAction(icon: Icons.info_outline, name: 'About Paperden', onPressed: () => _about(context)),
              ]),
            ),
            if (shelf.recovered)
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 0, 16, 12),
                child: Notice('The last save was damaged, so Paperden went back to the one before it.'),
              ),
            if (!shelf.seesAll && !shelf.looking)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                child: Notice(
                  'To show the PDF and Word files on your phone, also those from WhatsApp, Paperden needs the '
                  'permission to access your files. You can allow this in the Android settings.',
                  action: 'Open the settings',
                  onAction: app.phone.askAllFiles,
                ),
              ),
            if (current != null) Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 8), child: _Continue(current)),
            if (!empty) _Wheres(wheres(shelf), onShow),
            if (empty)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Semantics(
                    liveRegion: true,
                    child: Text(shelf.looking ? 'Looking for your files.' : 'There is nothing here yet. Scan a paper or open a file.', style: text.bodyLarge),
                  ),
                  const SizedBox(height: 16),
                  if (!shelf.looking) SideButton('Open a file', icon: Icons.folder_open, onPressed: () => pickAndOpen(context)),
                ]),
              ),
            if (newest.isNotEmpty) ...[
              SectionTitle('Newest', action: 'All files', onAction: onShow),
              for (final entry in newest)
                FileRow(entry, lines: 1, onTap: () => openBook(context, entry.file), onHold: () => showFileMenu(context, entry), onMore: () => showFileMenu(context, entry)),
            ],
            OpenerCard(shelf),
          ]);
        },
      ),
    );
  }

  Future<void> _about(BuildContext context) => showPanel(
        context,
        title: 'About Paperden',
        builder: (context) {
          final text = Theme.of(context).textTheme;
          return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Paperden has no internet permission and no account. You choose when to share a file.',
                style: text.bodyLarge),
            const SizedBox(height: 12),
            Text('Tools never change your original files. New files are saved in Download, Paperden.', style: text.bodyLarge),
            const SizedBox(height: 12),
            Text('If you delete Paperden, your highlights, notes and folders go with it. The files stay.', style: text.bodyLarge),
            const SizedBox(height: 20),
            SideButton('Licences of the parts used', onPressed: () => showLicensePage(context: context, applicationName: 'Paperden')),
          ]);
        },
      );
}

Future<void> pickAndOpen(BuildContext context) async {
  final file = await App.of(context).phone.pickFile(word: true);
  if (file != null && context.mounted) await openBook(context, file);
}

/// The document you were in, one tap away.
class _Continue extends StatelessWidget {
  const _Continue(this.book);

  final Book book;

  @override
  Widget build(BuildContext context) {
    final c = DailyLook.of(context);
    final text = Theme.of(context).textTheme;
    return MergeSemantics(
      child: Semantics(
        button: true,
        child: Sheet(
          padding: const EdgeInsets.fromLTRB(12, 12, 14, 12),
          onTap: () => openBook(context, book.file),
          child: Row(children: [
            FileSign(book.file, pdf: book.pdf),
            const SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(breakable(book.file.title), style: text.titleMedium, maxLines: 1, overflow: TextOverflow.ellipsis),
                const SizedBox(height: 2),
                Text('Read on, ${pageOf(book.page, book.pages).replaceFirst('P', 'p')}', style: text.bodySmall),
              ]),
            ),
            const SizedBox(width: 8),
            Icon(Icons.arrow_forward, color: c.ink),
          ]),
        ),
      ),
    );
  }
}

/// The places in one line, to jump straight to the files from WhatsApp or the scans.
class _Wheres extends StatelessWidget {
  const _Wheres(this.all, this.onShow);

  final List<Where> all;
  final void Function({Where? where, bool search}) onShow;

  @override
  Widget build(BuildContext context) {
    final c = DailyLook.of(context);
    final text = Theme.of(context).textTheme;
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
      child: Row(spacing: 8, children: [
        for (final where in all)
          Semantics(
            button: true,
            label: '${where.name}, ${where.count == 1 ? '1 file' : '${where.count} files'}',
            onTap: () => onShow(where: where),
            child: ExcludeSemantics(
              child: Material(
                color: c.sheet,
                borderRadius: BorderRadius.circular(14),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () => onShow(where: where),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 48),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        Icon(where.icon, size: 20, color: where.kind.on(c)),
                        const SizedBox(width: 8),
                        Text(where.name, style: text.labelLarge),
                        const SizedBox(width: 8),
                        Text('${where.count}', style: text.bodySmall),
                      ]),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ]),
    );
  }
}

/// The word stays in one piece, however narrow the phone is.
class _ScanButton extends StatelessWidget {
  const _ScanButton(this.onPressed);

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => FilledButton(
        onPressed: onPressed,
        style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 12)),
        child: const FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.document_scanner_outlined, size: 23),
            SizedBox(width: 8),
            Text('Scan', maxLines: 1, softWrap: false),
          ]),
        ),
      );
}
