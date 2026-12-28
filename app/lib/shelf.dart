import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:daily_kit/daily_kit.dart';
import 'package:flutter/foundation.dart';
import 'package:pdfrx/pdfrx.dart';

import 'look.dart';
import 'office.dart';
import 'phone.dart';
import 'sign.dart';

/// Words that the reader marked. The boxes are kept, so a mark shows at once.
class Mark {
  Mark({
    required this.id,
    required this.page,
    required this.text,
    required this.boxes,
    this.color = MarkColor.yellow,
    this.note = '',
  });

  factory Mark.fromJson(Map<String, dynamic> map) => Mark(
        id: map['id'] as String,
        page: map['page'] as int,
        text: map['text'] as String,
        color: MarkColor.values.asNameMap()[map['color']] ?? MarkColor.yellow,
        note: map['note'] as String,
        boxes: [
          for (final box in (map['boxes'] as List).cast<List>())
            PdfRect((box[0] as num).toDouble(), (box[1] as num).toDouble(), (box[2] as num).toDouble(),
                (box[3] as num).toDouble()),
        ],
      );

  final String id;
  final int page;
  final String text;
  final List<PdfRect> boxes;
  MarkColor color;
  String note;

  Map<String, dynamic> toJson() => {
        'id': id,
        'page': page,
        'text': text,
        'color': color.name,
        'note': note,
        'boxes': [for (final b in boxes) [b.left, b.top, b.right, b.bottom]],
      };
}

/// A document that was opened at least once, and everything that is yours in it.
class Book {
  Book({
    required this.id,
    required this.file,
    this.pages = 0,
    this.page = 1,
    this.at = 0,
    this.zoom = 1,
    required this.opened,
    this.starred = false,
    Iterable<int> bookmarks = const [],
    List<Mark>? marks,
    this.pdf,
  })  : bookmarks = {...bookmarks},
        marks = marks ?? [];

  factory Book.fromJson(String id, Map<String, dynamic> map) => Book(
        id: id,
        file: DocFile.from(map['file'] as Map),
        pages: map['pages'] as int,
        page: map['page'] as int,
        at: (map['at'] as num).toDouble(),
        zoom: (map['zoom'] as num).toDouble(),
        opened: DateTime.fromMillisecondsSinceEpoch(map['opened'] as int),
        starred: map['starred'] as bool,
        bookmarks: (map['bookmarks'] as List).cast<int>(),
        marks: [for (final m in map['marks'] as List) Mark.fromJson(m as Map<String, dynamic>)],
        pdf: map['pdf'] as String?,
      );

  /// Comes from the content, so moving or renaming the file changes nothing.
  final String id;
  DocFile file;
  int pages;

  /// The page that is shown as the current one.
  int page;

  /// The exact place at the top of the screen: 40.37 is 37 % down page 41.
  double at;

  /// 1 is the full width of the page.
  double zoom;
  DateTime opened;
  bool starred;
  final Set<int> bookmarks;
  final List<Mark> marks;

  /// Where the pages of a Word file are. Null for a PDF, which has them itself.
  String? pdf;

  String get pagesPath => pdf ?? file.path;

  /// The document as a PDF, for tools that work on pages.
  DocFile get pagesFile => pdf == null
      ? file
      : DocFile(path: pdf!, name: '${file.title}.pdf', size: File(pdf!).lengthSync(), modified: file.modified, place: file.place);

  double get read => pages == 0
      ? 0
      : page >= pages
          ? 1
          : (at / pages).clamp(0, 1);

  Map<String, dynamic> toJson() => {
        'file': file.toJson(),
        'pages': pages,
        'page': page,
        'at': at,
        'zoom': zoom,
        'opened': opened.millisecondsSinceEpoch,
        'starred': starred,
        'bookmarks': bookmarks.toList()..sort(),
        'marks': [for (final m in marks) m.toJson()],
        if (pdf != null) 'pdf': pdf,
      };
}

/// Which files to list.
enum Only { all, pdf, word }

enum Order { newest, name, size }

class Settings {
  /// Null until the reader chooses: then the page is dark when the phone is dark.
  PageTone? tone;

  /// Letter size in the big text view. Null until the reader changes it.
  double? textSize;
  double lineSpace = 1.5;
  double rate = 1;
  Order order = Order.newest;
  Signature? signature;

  /// "Open with Paperden" was put away by the reader.
  bool openerHidden = false;

  /// Paperden has asked once by itself.
  bool openerAsked = false;

  /// The scanner begins where it was left: with a card or with paper.
  bool lastWasCard = false;

  Map<String, dynamic> toJson() => {
        'tone': tone?.name,
        'textSize': textSize,
        'lineSpace': lineSpace,
        'rate': rate,
        'order': order.name,
        'signature': signature?.toJson(),
        'openerHidden': openerHidden,
        'lastWasCard': lastWasCard,
        'openerAsked': openerAsked,
      };

  void read(Map<String, dynamic> map) {
    tone = PageTone.values.asNameMap()[map['tone']];
    textSize = (map['textSize'] as num?)?.toDouble();
    lineSpace = (map['lineSpace'] as num?)?.toDouble() ?? lineSpace;
    rate = (map['rate'] as num?)?.toDouble() ?? rate;
    order = Order.values.asNameMap()[map['order']] ?? order;
    signature = map['signature'] == null ? null : Signature.fromJson(map['signature'] as Map<String, dynamic>);
    openerHidden = map['openerHidden'] as bool? ?? openerHidden;
    lastWasCard = map['lastWasCard'] as bool? ?? lastWasCard;
    openerAsked = map['openerAsked'] as bool? ?? openerAsked;
  }
}

typedef Entry = ({DocFile file, Book? book});

/// Same content, same fingerprint, whatever the file is called and wherever it lies.
Future<String> fingerprint(File file) async {
  const piece = 65536;
  final size = await file.length();
  final handle = await file.open();
  try {
    final first = await handle.read(piece);
    var last = Uint8List(0);
    if (size > piece) {
      await handle.setPosition(max(piece, size - piece));
      last = await handle.read(piece);
    }
    return sha256.convert([...utf8.encode('$size:'), ...first, ...last]).toString().substring(0, 32);
  } finally {
    await handle.close();
  }
}

/// All documents on the phone and everything the reader did with them.
class Shelf extends ChangeNotifier {
  Shelf(this.phone, this._store, {this.words});

  final Phone phone;

  /// Turns Word files into pages.
  final WordPages? words;
  final SafeStore _store;
  final settings = Settings();
  final books = <String, Book>{};
  List<DocFile> _found = const [];

  /// The reader's own folders: name and the paths in it.
  final folders = <String, Set<String>>{};

  /// Files that were deleted and can still be brought back.
  Set<String> _missing = const {};
  Timer? _soon;

  /// The document that is open on the screen. Its file has to stay where it is.
  Book? inUse;

  bool seesAll = false;
  bool looking = false;
  bool _again = false;

  /// The saved file was damaged and the copy before it was used.
  bool get recovered => _store.recovered;

  Future<void> load() async {
    final data = await _store.read();
    settings.read((data['settings'] as Map<String, dynamic>?) ?? const {});
    final saved = (data['books'] as Map<String, dynamic>?) ?? const {};
    for (final MapEntry(:key, :value) in saved.entries) {
      books[key] = Book.fromJson(key, value as Map<String, dynamic>);
    }
    // The list of the last time is shown at once. The phone is searched behind it.
    _found = [for (final file in data['found'] as List? ?? const []) DocFile.from(file as Map)];
    seesAll = _found.isNotEmpty;
    for (final MapEntry(:key, :value) in ((data['folders'] as Map<String, dynamic>?) ?? const {}).entries) {
      folders[key] = {...(value as List).cast<String>()};
    }
    notifyListeners();
  }

  Future<void> look() async {
    if (looking) return;
    looking = true;
    seesAll = await phone.seesAllFiles();
    if (_found.isEmpty) notifyListeners();
    try {
      final now = seesAll ? await phone.findPdfs() : const <DocFile>[];
      if (now.isEmpty && _found.isNotEmpty && !_again) {
        // Right after the phone was switched on its storage is not there yet. The old list stays, and Paperden looks once more.
        _again = true;
        Timer(const Duration(seconds: 4), look);
        return;
      }
      _again = false;
      _found = now;
      await _returnCopies();
      final missing = <String>{};
      for (final book in books.values) {
        if (!await File(book.file.path).exists()) missing.add(book.file.path);
      }
      _missing = missing;
    } finally {
      looking = false;
      saveSoon();
      notifyListeners();
    }
  }

  static const _lent = 'Opened from another app';

  /// The file on the phone that another app lent us a copy of.
  Future<DocFile?> _original(String id, int size) async {
    for (final file in _found.where((file) => file.size == size)) {
      try {
        if (await fingerprint(File(file.path)) == id) return file;
      } on FileSystemException {
        continue;
      }
    }
    return null;
  }

  /// A document must not stand on the shelf twice, as the file and as a lent copy.
  Future<void> _returnCopies() async {
    var changed = false;
    for (final book in books.values.toList()) {
      if (book == inUse || book.file.place != _lent) continue;
      final original = await _original(book.id, book.file.size);
      if (original == null) continue;
      final copy = File(book.file.path);
      if (copy.existsSync()) await copy.delete();
      book.file = original;
      changed = true;
    }
    if (changed) await save();
  }

  static String _key(DocFile file) => '${file.size}|${file.path}';

  /// Every file once, newest first, with what is known about it.
  List<Entry> get all {
    final byFile = {for (final book in books.values) _key(book.file): book};
    final all = <Entry>[for (final file in _found) (file: file, book: byFile.remove(_key(file)))];
    for (final book in byFile.values) {
      if (!_missing.contains(book.file.path)) all.add((file: book.file, book: book));
    }
    return all;
  }

  List<Entry> entries({String search = '', Only only = Only.all, bool Function(Entry)? where}) {
    final words = search.toLowerCase().split(RegExp(r'\s+')).where((w) => w.isNotEmpty);
    final wanted = all.where((e) {
      if (only == Only.pdf && e.file.isWord || only == Only.word && !e.file.isWord) return false;
      if (where != null && !where(e)) return false;
      final name = e.file.name.toLowerCase();
      return words.every(name.contains);
    }).toList();
    wanted.sort((a, b) => switch (settings.order) {
          Order.newest => b.file.modified.compareTo(a.file.modified),
          Order.name => a.file.name.toLowerCase().compareTo(b.file.name.toLowerCase()),
          Order.size => b.file.size.compareTo(a.file.size),
        });
    return wanted;
  }

  /// Newest first, whatever order the list has.
  List<Entry> get newest => all..sort((a, b) => b.file.modified.compareTo(a.file.modified));

  final _made = <String, String>{};

  /// Where the pages of a Word file are, when they are made already.
  String? pagesOf(Entry entry) => entry.file.isWord ? entry.book?.pdf ?? _made[_key(entry.file)] : null;

  /// Where files come from and how many there are, the fullest first.
  List<(String, int)> get places {
    final counts = <String, int>{};
    for (final entry in all) {
      counts[entry.file.place] = (counts[entry.file.place] ?? 0) + 1;
    }
    return [for (final MapEntry(:key, :value) in counts.entries) (key, value)]..sort((a, b) => b.$2.compareTo(a.$2));
  }

  /// What was open last, newest first.
  List<Book> get recent =>
      books.values.where((b) => b.pages > 0 && !_missing.contains(b.file.path)).toList()..sort((a, b) => b.opened.compareTo(a.opened));

  /// The document to go on with: the last one opened that is not finished.
  Book? get current => recent.where((b) => b.read < 1).firstOrNull;

  /// Word files that came in lately get their pages before anybody asks, so they open at once.
  ///
  /// The engine for it holds up the screen for a moment when it starts. So [quiet] is asked before every file, and
  /// nothing starts when there is nothing to do.
  Future<void> prepareWord({required bool Function() quiet, Duration pause = const Duration(seconds: 1)}) async {
    final pages = words;
    if (pages == null || _preparing) return;
    _preparing = true;
    try {
      for (final entry in entries(only: Only.word).take(4)) {
        if (DateTime.now().difference(entry.file.modified).inDays > 14) continue;
        try {
          final id = await fingerprint(File(entry.file.path));
          if (!pages.has(id)) {
            while (!quiet() || inUse != null) {
              await Future<void>.delayed(pause);
            }
          }
          _made[_key(entry.file)] = await pages.of(entry.file, id, urgent: false);
        } on Exception {
          continue;
        }
      }
    } finally {
      _preparing = false;
    }
  }

  bool _preparing = false;

  // Keeping order

  Future<DocFile> rename(DocFile file, String title) async {
    final made = await phone.rename(file.path, '$title.${file.ending}');
    _change(file, made);
    await save();
    return made;
  }

  void _change(DocFile old, DocFile now) {
    _found = [for (final f in _found) f.path == old.path ? now : f];
    for (final book in books.values.where((b) => b.file.path == old.path)) {
      book.file = now;
    }
    for (final folder in folders.values) {
      if (folder.remove(old.path)) folder.add(now.path);
    }
  }

  /// Moves a file out of the way. The answer brings it back.
  Future<Future<void> Function()> remove(DocFile file, String bin) async {
    final there = '$bin/${DateTime.now().microsecondsSinceEpoch}.${file.ending}';
    await phone.moveFile(file.path, there);
    final before = _found;
    final inFolders = [for (final MapEntry(:key, :value) in folders.entries) if (value.contains(file.path)) key];
    _found = [for (final f in _found) if (f.path != file.path) f];
    _missing = {..._missing, file.path};
    for (final name in inFolders) {
      folders[name]!.remove(file.path);
    }
    await save();
    return () async {
      await phone.moveFile(there, file.path);
      _found = before;
      _missing = {..._missing}..remove(file.path);
      for (final name in inFolders) {
        (folders[name] ??= {}).add(file.path);
      }
      await save();
    };
  }

  /// A file that a tool has made is on the shelf at once.
  void add(DocFile file) {
    _found = [file, for (final f in _found) if (f.path != file.path) f];
    saveSoon();
    notifyListeners();
  }

  /// Remembers a file that was never opened, for a star.
  Future<Book> know(DocFile file) async {
    final id = await fingerprint(File(file.path));
    return books[id] ??= Book(id: id, file: file, opened: file.modified);
  }

  /// Opens a file and finds what was saved for the same content before.
  Future<Book> open(DocFile file) async {
    final id = await fingerprint(File(file.path));
    final known = books[id];
    if (known != null && known.file.path != file.path) {
      final borrowed = file.place == _lent;
      if (borrowed && File(known.file.path).existsSync()) {
        await File(file.path).delete();
      } else {
        known.file = file;
      }
    }
    final book = books[id] ??= Book(id: id, file: file, opened: DateTime.now());
    book.opened = DateTime.now();
    // From here on its file stays where it is, also while the pages of a Word file are being made.
    inUse = book;
    try {
      if (file.isWord) book.pdf = await words!.of(book.file, id);
    } catch (_) {
      inUse = null;
      rethrow;
    }
    unawaited(save());
    return book;
  }

  /// For things that change all the time, like the place on the page.
  void saveSoon() {
    _soon ??= Timer(const Duration(milliseconds: 700), save);
  }

  Future<void> save() {
    _soon?.cancel();
    _soon = null;
    notifyListeners();
    return _store.write({
      'settings': settings.toJson(),
      'books': {for (final MapEntry(:key, :value) in books.entries) key: value.toJson()},
      'found': [for (final file in _found) file.toJson()],
      'folders': {for (final MapEntry(:key, :value) in folders.entries) key: value.toList()},
    });
  }
}
