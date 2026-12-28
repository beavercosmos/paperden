import 'dart:io';

import 'package:daily_kit/daily_kit.dart';
import 'package:flutter_test/flutter_test.dart';

class PhoneDied implements Exception {}

void main() {
  late Directory folder;
  late File file;

  setUp(() {
    folder = Directory.systemTemp.createTempSync('store');
    file = File('${folder.path}/library.json');
  });
  tearDown(() => folder.deleteSync(recursive: true));

  test('what was saved comes back', () async {
    await SafeStore(file).write({'page': 41, 'name': 'کرایہ نامہ'});
    expect(await SafeStore(file).read(), {'page': 41, 'name': 'کرایہ نامہ'});
  });

  test('a missing file is an empty start, not an error', () async {
    expect(await SafeStore(file).read(), isEmpty);
  });

  for (final step in SaveStep.values) {
    test('the phone dies at "${step.name}": old or new data, never nothing', () async {
      await SafeStore(file).write({'page': 1});
      final dying = SafeStore(file, onStep: (now) {
        if (now == step) throw PhoneDied();
      });
      await expectLater(dying.write({'page': 2}), throwsA(isA<PhoneDied>()));
      final after = await SafeStore(file).read();
      expect(after['page'], step == SaveStep.replaced ? 2 : 1);
    });
  }

  test('a damaged file falls back to the kept copy and says so', () async {
    final store = SafeStore(file);
    await store.write({'page': 1});
    await store.write({'page': 2});
    file.writeAsStringSync('{"page": 2'); // cut off in the middle
    final after = SafeStore(file);
    expect(await after.read(), {'page': 1});
    expect(after.recovered, isTrue);
  });

  test('a damaged file never replaces the good copy', () async {
    final store = SafeStore(file);
    await store.write({'page': 1});
    await store.write({'page': 2});
    file.writeAsStringSync('');
    final dying = SafeStore(file, onStep: (now) {
      if (now == SaveStep.oldFileKept) throw PhoneDied();
    });
    await expectLater(dying.write({'page': 3}), throwsA(isA<PhoneDied>()));
    expect(await SafeStore(file).read(), {'page': 1});
  });

  test('fifty quick saves end with the last one', () async {
    final store = SafeStore(file);
    await Future.wait([for (var i = 0; i < 50; i++) store.write({'page': i})]);
    expect(await store.read(), {'page': 49});
  });

  test('one failed save does not block the next', () async {
    var fail = true;
    final store = SafeStore(file, onStep: (_) {
      if (fail) throw PhoneDied();
    });
    await expectLater(store.write({'page': 1}), throwsA(isA<PhoneDied>()));
    fail = false;
    await store.write({'page': 2});
    expect(await store.read(), {'page': 2});
  });
}
