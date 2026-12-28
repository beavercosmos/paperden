import 'package:flutter/services.dart';

class DocFile {
  const DocFile({
    required this.path,
    required this.name,
    required this.size,
    required this.modified,
    required this.place,
  });

  factory DocFile.from(Map<dynamic, dynamic> map) => DocFile(
        path: map['path'] as String,
        name: map['name'] as String,
        size: map['size'] as int,
        modified: DateTime.fromMillisecondsSinceEpoch(map['modified'] as int),
        place: map['place'] as String,
      );

  final String path;
  final String name;
  final int size;
  final DateTime modified;

  /// Where it came from, in words: "WhatsApp", "Downloads".
  final String place;

  String get ending => name.contains('.') ? name.split('.').last.toLowerCase() : path.split('.').last.toLowerCase();

  bool get isWord => const {'docx', 'docm', 'doc'}.contains(ending);

  String get title => const {'pdf', 'docx', 'docm', 'doc'}.contains(ending) && name.toLowerCase().endsWith('.$ending')
      ? name.substring(0, name.length - ending.length - 1)
      : name;

  Map<String, dynamic> toJson() =>
      {'path': path, 'name': name, 'size': size, 'modified': modified.millisecondsSinceEpoch, 'place': place};
}

/// A photo with the place of the paper in it.
class ScanPhoto {
  const ScanPhoto({required this.path, required this.width, required this.height, this.corners, this.sure = 0, this.card = false});

  factory ScanPhoto.from(Map<dynamic, dynamic> map) => ScanPhoto(
        path: map['path'] as String,
        width: map['width'] as int,
        height: map['height'] as int,
        corners: (map['corners'] as List?)?.cast<double>(),
        sure: (map['sure'] as num?)?.toDouble() ?? 0,
        card: map['card'] as bool? ?? false,
      );

  final String path;
  final int width;
  final int height;

  /// x and y of the four corners, as parts of width and height. Null when no paper was found.
  final List<double>? corners;
  final double sure;

  /// It has the shape of an ID card.
  final bool card;
}

/// A finished picture for a page.
typedef Picture = ({String path, int width, int height});

Picture _picture(Map<dynamic, dynamic> map) => (path: map['path'] as String, width: map['width'] as int, height: map['height'] as int);

class SpokenSentence {
  const SpokenSentence(this.id, this.text, this.language);

  final String id;
  final String text;
  final String language;

  Map<String, String> toMap() => {'id': id, 'text': text, 'language': language};
}

/// News from the voice: playing, paused, finished, stopped or failed.
class SpeechNews {
  const SpeechNews(this.state, {this.id, this.reason, this.language});

  final String state;
  final String? id;
  final String? reason;
  final String? language;
}

/// Everything Paperden asks of the phone. The tests put a pretend phone in its place.
abstract class Phone {
  Future<({String data, String cache})> folders();
  Future<DocFile?> firstOpen();
  void listen({required ValueChanged<DocFile> onOpen, required VoidCallback onCannotOpen});
  Future<bool> seesAllFiles();
  Future<void> askAllFiles();
  Future<List<DocFile>> findPdfs();

  /// Lets the person choose a file. [word] and [pdf] say which kinds fit.
  Future<DocFile?> pickFile({bool pdf = true, bool word = false});

  /// The Word file as PDFs, one for every run of pages with the same size.
  /// An [urgent] file goes before the ones that are only prepared.
  Future<List<String>> wordToPdf(String path, {bool urgent = true});

  Future<List<ScanPhoto>> pickPhotos({bool card = false});

  /// Straightens and cleans a page. [look] is the number of a scan look, [turns] are quarter turns to the right.
  Future<Picture> finishPage(String path, {List<double>? corners, int look = 1, int turns = 0, int longest = 3600, bool card = false});
  Future<bool> cameraAllowed();
  Future<bool> appSettings();
  Future<Uint8List> jpeg(Uint8List bgra, int width, int height, int quality);
  Future<DocFile> rename(String path, String name);
  Future<void> moveFile(String from, String to);

  /// The app that opens this kind of file now, or null when Android asks each time.
  Future<({String package, String label})?> opener(String kind);
  /// Opens a file so that Android asks which app to use, also when one was chosen before.
  Future<bool> tryOpen(String path, String name);
  Future<void> tick(String kind);
  Future<DocFile> publish(String path, String name, {String? folder});
  Future<void> share(String path, String name);
  Future<bool> openLink(String address);
  Future<void> leave();
  Future<void> keepAwake(bool on);
  Stream<SpeechNews> get speech;
  Future<List<String>> voices();
  Future<bool> voiceSettings();
  Future<void> speak(String title, List<SpokenSentence> sentences, double rate);
  Future<void> speakMore(List<SpokenSentence> sentences);
  Future<void> speechRate(double rate);
  Future<void> speechToggle();
  Future<void> speechSkip(int step);
  Future<void> speechStop();
}

class AndroidPhone implements Phone {
  static const _calls = MethodChannel('paperden/phone');
  static const _news = EventChannel('paperden/speech');

  @override
  late final Stream<SpeechNews> speech = _news.receiveBroadcastStream().map((event) {
    final map = event as Map;
    return SpeechNews(map['state'] as String,
        id: map['id'] as String?, reason: map['reason'] as String?, language: map['language'] as String?);
  });

  @override
  Future<({String data, String cache})> folders() async {
    final map = (await _calls.invokeMapMethod<String, String>('folders'))!;
    return (data: map['data']!, cache: map['cache']!);
  }

  static DocFile? _file(Map<dynamic, dynamic>? map) => map == null ? null : DocFile.from(map);

  @override
  Future<DocFile?> firstOpen() async => _file(await _calls.invokeMethod<Map>('firstOpen'));

  @override
  void listen({required ValueChanged<DocFile> onOpen, required VoidCallback onCannotOpen}) {
    _calls.setMethodCallHandler((call) async {
      if (call.method == 'open') onOpen(DocFile.from(call.arguments as Map));
      if (call.method == 'cannotOpen') onCannotOpen();
    });
  }

  @override
  Future<bool> seesAllFiles() async => (await _calls.invokeMethod<bool>('seesAllFiles'))!;

  @override
  Future<void> askAllFiles() => _calls.invokeMethod('askAllFiles');

  @override
  Future<List<DocFile>> findPdfs() async =>
      [for (final map in (await _calls.invokeListMethod<Map>('findPdfs'))!) DocFile.from(map)];

  @override
  Future<DocFile?> pickFile({bool pdf = true, bool word = false}) async => _file(await _calls.invokeMethod<Map>('pickFile', {
        'types': [
          if (pdf) 'application/pdf',
          if (word) ...['application/vnd.openxmlformats-officedocument.wordprocessingml.document', 'application/msword'],
        ],
      }));

  @override
  Future<List<String>> wordToPdf(String path, {bool urgent = true}) async =>
      (await _calls.invokeListMethod<String>('wordToPdf', {'path': path, 'urgent': urgent}))!;

  @override
  Future<List<ScanPhoto>> pickPhotos({bool card = false}) async =>
      [for (final map in await _calls.invokeListMethod<Map>('pickPhotos', card) ?? const <Map>[]) ScanPhoto.from(map)];

  @override
  Future<Picture> finishPage(String path, {List<double>? corners, int look = 1, int turns = 0, int longest = 3600, bool card = false}) async => _picture(
      (await _calls.invokeMethod<Map>('finishPage', {'path': path, 'corners': corners, 'look': look, 'turns': turns, 'longest': longest, 'card': card}))!);

  @override
  Future<bool> cameraAllowed() async => (await _calls.invokeMethod<bool>('cameraAllowed'))!;

  @override
  Future<bool> appSettings() async => (await _calls.invokeMethod<bool>('appSettings'))!;

  @override
  Future<Uint8List> jpeg(Uint8List bgra, int width, int height, int quality) async =>
      (await _calls.invokeMethod<Uint8List>('jpeg', {'pixels': bgra, 'width': width, 'height': height, 'quality': quality}))!;

  @override
  Future<DocFile> rename(String path, String name) async => _file(await _calls.invokeMethod<Map>('rename', {'path': path, 'name': name}))!;

  @override
  Future<void> moveFile(String from, String to) => _calls.invokeMethod('moveFile', {'from': from, 'to': to});

  @override
  Future<({String package, String label})?> opener(String kind) async {
    final map = await _calls.invokeMapMethod<String, String>('opener', kind);
    return map == null ? null : (package: map['package']!, label: map['label']!);
  }

  @override
  Future<bool> tryOpen(String path, String name) async => (await _calls.invokeMethod<bool>('tryOpen', {'path': path, 'name': name}))!;

  @override
  Future<void> tick(String kind) => switch (kind) {
        'photo' => HapticFeedback.mediumImpact(),
        'done' => HapticFeedback.heavyImpact(),
        _ => HapticFeedback.selectionClick(),
      };

  @override
  Future<DocFile> publish(String path, String name, {String? folder}) async =>
      _file(await _calls.invokeMethod<Map>('publish', {'path': path, 'name': name, 'folder': folder}))!;

  @override
  Future<void> share(String path, String name) => _calls.invokeMethod('share', {'path': path, 'name': name});

  @override
  Future<bool> openLink(String address) async => (await _calls.invokeMethod<bool>('openLink', {'address': address}))!;

  @override
  Future<void> leave() => _calls.invokeMethod('leave');

  @override
  Future<void> keepAwake(bool on) => _calls.invokeMethod('keepAwake', on);

  @override
  Future<List<String>> voices() async => await _calls.invokeListMethod<String>('voices') ?? const [];

  @override
  Future<bool> voiceSettings() async => (await _calls.invokeMethod<bool>('voiceSettings'))!;

  @override
  Future<void> speak(String title, List<SpokenSentence> sentences, double rate) => _calls.invokeMethod(
      'speak', {'title': title, 'rate': rate, 'sentences': [for (final s in sentences) s.toMap()]});

  @override
  Future<void> speakMore(List<SpokenSentence> sentences) =>
      _calls.invokeMethod('speakMore', {'sentences': [for (final s in sentences) s.toMap()]});

  @override
  Future<void> speechRate(double rate) => _calls.invokeMethod('speechRate', rate);

  @override
  Future<void> speechToggle() => _calls.invokeMethod('speechToggle');

  @override
  Future<void> speechSkip(int step) => _calls.invokeMethod('speechSkip', step);

  @override
  Future<void> speechStop() => _calls.invokeMethod('speechStop');
}
