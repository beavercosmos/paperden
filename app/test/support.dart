import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:pdfrx/pdfrx.dart';
import 'package:paperden/phone.dart';

const files = '../testfiles';
final out = Directory('build/test-out');

/// The real PDF engine, the same one as on the phone.
Future<void> startEngine() async {
  TestWidgetsFlutterBinding.ensureInitialized();
  out.createSync(recursive: true);
  Pdfrx.cacheDirectoryPath = out.absolute.path;
  await pdfrxFlutterInitialize();
}

DocFile testFile(String name, {String place = 'WhatsApp', int daysOld = 0}) {
  final file = File(p.absolute(files, '$name.pdf'));
  return DocFile(
    path: file.path,
    name: '$name.pdf',
    size: file.lengthSync(),
    modified: DateTime.now().subtract(Duration(days: daysOld)),
    place: place,
  );
}

/// A pretend phone. It remembers what the app asked for.
class PretendPhone implements Phone {
  PretendPhone({this.found = const [], this.sees = true});

  List<DocFile> found;
  bool sees;
  final asked = <String>[];
  final spoken = <SpokenSentence>[];
  final news = StreamController<SpeechNews>.broadcast(sync: true);

  @override
  Stream<SpeechNews> get speech => news.stream;
  @override
  Future<({String data, String cache})> folders() async => (data: out.path, cache: out.path);
  @override
  Future<DocFile?> firstOpen() async => null;
  @override
  void listen({required ValueChanged<DocFile> onOpen, required VoidCallback onCannotOpen}) {}
  @override
  Future<bool> seesAllFiles() async => sees;
  @override
  Future<void> askAllFiles() async => asked.add('askAllFiles');
  @override
  Future<List<DocFile>> findPdfs() async => found;
  @override
  Future<DocFile?> pickFile({bool pdf = true, bool word = false}) async => null;
  @override
  Future<List<String>> wordToPdf(String path, {bool urgent = true}) async {
    asked.add('wordToPdf $urgent');
    final made = '${out.path}/word-${asked.length}.pdf';
    await File(testFile('Two columns').path).copy(made);
    return [made];
  }
  @override
  Future<List<ScanPhoto>> pickPhotos({bool card = false}) async => const [];
  @override
  Future<Picture> finishPage(String path, {List<double>? corners, int look = 1, int turns = 0, int longest = 3600, bool card = false}) async =>
      (path: path, width: 1240, height: 1754);
  @override
  Future<bool> cameraAllowed() async => true;
  @override
  Future<bool> appSettings() async => true;
  @override
  Future<Uint8List> jpeg(Uint8List bgra, int width, int height, int quality) async => Uint8List(0);
  @override
  Future<DocFile> rename(String path, String name) async {
    final file = File(path).renameSync(p.join(p.dirname(path), name));
    return DocFile(path: file.path, name: name, size: file.lengthSync(), modified: DateTime.now(), place: 'Downloads');
  }

  @override
  Future<void> moveFile(String from, String to) async => File(from).renameSync(to);
  @override
  Future<({String package, String label})?> opener(String kind) async => const (package: 'com.adobe.reader', label: 'Acrobat');
  @override
  Future<bool> tryOpen(String path, String name) async {
    asked.add('tryOpen $name ${File(path).lengthSync() > 200}');
    return true;
  }
  @override
  Future<void> tick(String kind) async => asked.add('tick $kind');
  @override
  Future<DocFile> publish(String path, String name, {String? folder}) async => DocFile(
      path: path, name: name, size: File(path).lengthSync(), modified: DateTime.now(), place: 'Made in Paperden');
  @override
  Future<void> share(String path, String name) async => asked.add('share $name');
  @override
  Future<bool> openLink(String address) async {
    asked.add('link $address');
    return true;
  }

  @override
  Future<void> leave() async => asked.add('leave');
  @override
  Future<void> keepAwake(bool on) async => asked.add('awake $on');
  @override
  Future<List<String>> voices() async => const ['en'];
  @override
  Future<bool> voiceSettings() async => true;
  @override
  Future<void> speak(String title, List<SpokenSentence> sentences, double rate) async {
    spoken
      ..clear()
      ..addAll(sentences);
    news.add(SpeechNews('playing', id: sentences.first.id));
  }

  @override
  Future<void> speakMore(List<SpokenSentence> sentences) async => spoken.addAll(sentences);
  @override
  Future<void> speechRate(double rate) async => asked.add('rate $rate');
  @override
  Future<void> speechToggle() async => asked.add('toggle');
  @override
  Future<void> speechSkip(int step) async => asked.add('skip $step');
  @override
  Future<void> speechStop() async => asked.add('stop');
}
