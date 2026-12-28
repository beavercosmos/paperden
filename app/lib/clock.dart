import 'package:flutter/foundation.dart';

/// Writes times to the log of the phone, only in a build made for measuring:
/// `flutter build apk --dart-define=CLOCK=true`. In every other build it does nothing.
const _on = bool.fromEnvironment('CLOCK');

final _started = <String, DateTime>{};

void clockStart(String what) {
  if (_on) _started[what] = DateTime.now();
}

void clockEnd(String what) {
  if (!_on) return;
  final from = _started.remove(what);
  if (from != null) debugPrint('CLOCK $what ${DateTime.now().difference(from).inMilliseconds}');
}
