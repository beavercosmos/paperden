import 'dart:async';

import 'package:flutter/foundation.dart';

import 'phone.dart';
import 'reflow.dart';

enum Speaking { off, starting, reading, paused }

/// Reads a document aloud, page after page, and tells the screens where it is.
class Voice extends ChangeNotifier {
  Voice(this.phone) {
    phone.speech.listen(_hear);
  }

  final Phone phone;

  Speaking state = Speaking.off;
  int page = 1;
  int sentence = 0;
  double rate = 1;

  /// What went wrong, in words for the reader. [needsVoice] offers the phone's voice settings.
  String? problem;
  bool needsVoice = false;

  String _title = '';
  Words? _words;
  int _fed = 0;
  int _run = 0;

  bool get on => state != Speaking.off;

  Future<void> start(String title, Words words, int from, {int sentence = 0}) async {
    final run = ++_run;
    _title = title;
    _words = words;
    problem = null;
    needsVoice = false;
    state = Speaking.starting;
    page = from;
    this.sentence = sentence;
    notifyListeners();
    for (var number = from; number <= words.count; number++) {
      final sentences = (await words.page(number)).sentences;
      if (run != _run) return;
      if (sentences.isEmpty) continue;
      final first = number == from ? sentence.clamp(0, sentences.length - 1) : 0;
      _fed = number;
      await phone.speak(_title, _spoken(number, sentences, first), rate);
      return;
    }
    _fail('There are no words to read from here on. These pages are pictures.');
  }

  static List<SpokenSentence> _spoken(int page, List<TextPiece> sentences, [int first = 0]) => [
        for (var i = first; i < sentences.length; i++)
          SpokenSentence('$page:$i', sentences[i].text, sentences[i].language),
      ];

  void _hear(SpeechNews news) {
    if (news.id != null && news.state != 'finished') {
      final parts = news.id!.split(':');
      page = int.parse(parts[0]);
      sentence = int.parse(parts[1]);
    }
    switch (news.state) {
      case 'playing':
        state = Speaking.reading;
        problem = null;
        if (page == _fed) unawaited(_feedNext());
      case 'paused':
        if (on) state = Speaking.paused;
      case 'finished':
        if (_fed < (_words?.count ?? 0)) {
          unawaited(start(_title, _words!, _fed + 1));
        } else {
          stop();
        }
      case 'stopped':
        state = Speaking.off;
      case 'failed':
        switch (news.reason) {
          case 'noVoice':
            needsVoice = true;
            _fail(news.language == 'ur'
                ? 'This phone has no Urdu voice stored on it. Add one in the voice settings, then listen again.'
                : 'This phone has no voice stored on it for this text. Add one in the voice settings, then listen again.');
          case 'busy':
            _fail('Another app is using the sound. End the call or the other sound, then listen again.');
          default:
            needsVoice = true;
            _fail('The voice of this phone did not answer. Check it in the voice settings, then listen again.');
        }
    }
    notifyListeners();
  }

  Future<void> _feedNext() async {
    final run = _run;
    final words = _words;
    if (words == null) return;
    var next = _fed + 1;
    if (next > words.count) return;
    _fed = next;
    var sentences = (await words.page(next)).sentences;
    while (sentences.isEmpty && next < words.count) {
      _fed = ++next;
      sentences = (await words.page(next)).sentences;
    }
    if (run == _run && sentences.isNotEmpty) await phone.speakMore(_spoken(next, sentences));
  }

  void _fail(String words) {
    problem = words;
    state = Speaking.off;
    notifyListeners();
  }

  void dismissProblem() {
    problem = null;
    notifyListeners();
  }

  Future<void> toggle() => phone.speechToggle();

  Future<void> skip(int step) => phone.speechSkip(step);

  Future<void> setRate(double value) async {
    rate = value;
    notifyListeners();
    if (on) await phone.speechRate(value);
  }

  Future<void> stop() async {
    _run++;
    state = Speaking.off;
    notifyListeners();
    await phone.speechStop();
  }
}
