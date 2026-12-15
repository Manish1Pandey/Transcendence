import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Project rule: Riverpod only. No setState, no StatefulWidget, no State subclasses in lib/.
final _forbidden = <String, RegExp>{
  'setState call': RegExp(r'\bsetState\s*\('),
  'StatefulWidget': RegExp(r'\bStatefulWidget\b'),
  'State subclass': RegExp(r'\bextends\s+State\s*<'),
  'StatefulBuilder': RegExp(r'\bStatefulBuilder\b'),
};

/// Returns the rule names violated by `source`. Line comments are ignored so docs can mention the rule.
List<String> violations(String source) {
  final code = source.split('\n').map((l) => l.replaceFirst(RegExp(r'//.*$'), '')).join('\n');
  return [for (final e in _forbidden.entries) if (e.value.hasMatch(code)) e.key];
}

void main() {
  test('the gate itself detects each forbidden pattern', () {
    expect(violations('void f() { setState(() {}); }'), ['setState call']);
    expect(violations('class A extends StatefulWidget {}'), ['StatefulWidget']);
    expect(violations('class S extends State<A> {}'), ['State subclass']);
    expect(violations('StatefulBuilder(builder: (c, s) => x)'), ['StatefulBuilder']);
    expect(violations('// never call setState( here\nfinal x = 1;'), isEmpty, reason: 'comments are ignored');
    expect(violations('class A extends ConsumerWidget {}'), isEmpty);
  });

  test('no file under lib/ uses setState or stateful widgets', () {
    final bad = <String>[];
    for (final f in Directory('lib').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'))) {
      final v = violations(f.readAsStringSync());
      if (v.isNotEmpty) bad.add('${f.path}: ${v.join(', ')}');
    }
    expect(bad, isEmpty, reason: 'Riverpod only; see SPEC §7a-0');
  });
}
