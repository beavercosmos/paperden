import 'dart:async';
import 'dart:io';

import 'package:daily_kit/daily_kit.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:pdfrx/pdfrx.dart';

import 'clock.dart';
import 'home.dart';
import 'look.dart';
import 'office.dart';
import 'parts.dart';
import 'phone.dart';
import 'run.dart';
import 'shelf.dart';
import 'voice.dart';

Future<void> main() async {
  clockStart('app');
  WidgetsFlutterBinding.ensureInitialized();
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks(
        ['Atkinson Hyperlegible Next'], await rootBundle.loadString('packages/daily_kit/fonts/OFL.txt'));
  });
  LicenseRegistry.addLicense(() async* {
    for (final (name, file) in const [
      ('docx-preview', 'LICENSE-docx-preview.txt'),
      ('JSZip', 'LICENSE-jszip.md'),
      ('pako', 'LICENSE-pako.txt'),
      ('Carlito', 'fonts/LICENSE-Carlito.txt'),
      ('Liberation', 'fonts/LICENSE-Liberation.txt'),
      ('OpenCV', 'LICENSE-opencv.txt'),
    ]) {
      yield LicenseEntryWithLineBreaks([name], await rootBundle.loadString('assets/word/$file'));
    }
  });
  final phone = AndroidPhone();
  final (:data, :cache) = await phone.folders();
  Pdfrx.cacheDirectoryPath = cache;
  final shelf = Shelf(phone, SafeStore(File(p.join(data, 'shelf.json'))), words: WordPages(phone, p.join(data, 'word'), cache));
  await shelf.load();
  WidgetsBinding.instance.addPostFrameCallback((_) {
    clockEnd('app');
    startEngine();
  });
  runApp(PaperdenApp(phone: phone, shelf: shelf, cache: cache, data: data));
}

class PaperdenApp extends StatefulWidget {
  const PaperdenApp({required this.phone, required this.shelf, required this.cache, required this.data, super.key});

  final Phone phone;
  final Shelf shelf;
  final String cache;
  final String data;

  @override
  State<PaperdenApp> createState() => _PaperdenAppState();
}

class _PaperdenAppState extends State<PaperdenApp> with WidgetsBindingObserver {
  final _navigator = GlobalKey<NavigatorState>();
  final _messages = GlobalKey<ScaffoldMessengerState>();
  late final _voice = Voice(widget.phone)..rate = widget.shelf.settings.rate;
  late final _pictures = PagePictures(p.join(widget.cache, 'pages'));

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    GestureBinding.instance.pointerRouter.addGlobalRoute(_onTouch);
    widget.phone.listen(onOpen: _openFromOutside, onCannotOpen: _cannotOpen);
    WidgetsBinding.instance.addPostFrameCallback((_) => _begin());
  }

  Future<void> _begin() async {
    try {
      final file = await widget.phone.firstOpen();
      if (file != null) _openFromOutside(file);
    } on PlatformException {
      _cannotOpen();
    }
    await widget.shelf.look();
    unawaited(_tidy());
    unawaited(widget.shelf.prepareWord(quiet: _quiet));
  }

  DateTime _touched = DateTime.now();
  bool _seen = true;

  void _onTouch(PointerEvent _) => _touched = DateTime.now();

  /// Nobody is doing anything: the first screen is open and was not touched for some seconds.
  bool _quiet() => _seen && !(_navigator.currentState?.canPop() ?? true) && DateTime.now().difference(_touched) > const Duration(seconds: 6);

  /// Deleted files could be brought back until now, and old scan photos are not needed any more.
  Future<void> _tidy() async {
    for (final (folder, days) in [(p.join(widget.data, 'bin'), 7), (p.join(widget.cache, 'scan'), 2)]) {
      if (!await Directory(folder).exists()) continue;
      await for (final file in Directory(folder).list()) {
        if (file is File && DateTime.now().difference((await file.stat()).changed).inDays >= days) await file.delete();
      }
    }
  }

  void _openFromOutside(DocFile file) {
    _navigator.currentState!.popUntil((route) => route.isFirst);
    openBook(_navigator.currentState!.overlay!.context, file, fromOutside: true);
  }

  void _cannotOpen() => _messages.currentState?.showSnackBar(const SnackBar(
        content: Text('The other app did not hand over the file. Save it there first, then open it here.'),
      ));

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _seen = state == AppLifecycleState.resumed;
    if (_seen) {
      _touched = DateTime.now();
      widget.shelf.look().then((_) => widget.shelf.prepareWord(quiet: _quiet));
    }
    if (state == AppLifecycleState.paused || state == AppLifecycleState.inactive) widget.shelf.save();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_onTouch);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => App(
        phone: widget.phone,
        shelf: widget.shelf,
        voice: _voice,
        pictures: _pictures,
        cache: widget.cache,
        data: widget.data,
        child: MaterialApp(
          title: 'Paperden',
          navigatorKey: _navigator,
          scaffoldMessengerKey: _messages,
          debugShowCheckedModeBanner: false,
          theme: dailyTheme(paperdenLight),
          darkTheme: dailyTheme(paperdenDark),
          home: const HomeScreen(),
        ),
      );
}
