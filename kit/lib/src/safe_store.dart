import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// The moments in a save where the phone could die. Tests stop at each one.
enum SaveStep { beforeWrite, newFileWritten, oldFileKept, replaced }

/// One JSON file that survives a crash in the middle of a save.
///
/// The new text is first written next to the file, then the old file is kept as
/// a copy, then the new one takes its place in a single step. At every moment
/// there is at least one complete file on the phone.
class SafeStore {
  SafeStore(this.file, {this.onStep});

  final File file;
  final void Function(SaveStep step)? onStep;

  Future<void> _queue = Future.value();

  /// True when the main file was damaged and the kept copy was used.
  bool recovered = false;

  File get _next => File('${file.path}.next');
  File get _kept => File('${file.path}.kept');

  Future<Map<String, dynamic>> read() async {
    recovered = false;
    final main = await _parse(file);
    if (main != null) return main;
    final kept = await _parse(_kept);
    if (kept != null) {
      recovered = true;
      return kept;
    }
    return {};
  }

  static Future<Map<String, dynamic>?> _parse(File file) async {
    try {
      final value = jsonDecode(await file.readAsString());
      return value is Map<String, dynamic> ? value : null;
    } on FileSystemException {
      return null;
    } on FormatException {
      return null;
    }
  }

  /// Saves one after the other, so two quick saves cannot mix.
  Future<void> write(Map<String, dynamic> data) {
    final text = jsonEncode(data);
    final done = _queue.then((_) => _save(text));
    _queue = done.catchError((_) {});
    return done;
  }

  Future<void> _save(String text) async {
    onStep?.call(SaveStep.beforeWrite);
    await file.parent.create(recursive: true);
    await _next.writeAsString(text, flush: true);
    onStep?.call(SaveStep.newFileWritten);
    if (await _parse(file) != null) await file.copy(_kept.path);
    onStep?.call(SaveStep.oldFileKept);
    await _next.rename(file.path);
    onStep?.call(SaveStep.replaced);
  }
}
