import 'package:graphql_parser2/graphql_parser2.dart';
import 'package:test/test.dart';

import 'common.dart';

Object? argumentValue(String source) {
  var parser = parse(source);
  var doc = parser.parseDocument();
  expect(parser.errors, isEmpty);
  var op = doc.definitions.single as OperationDefinitionContext;
  return op.selectionSet.selections.single.field!.arguments.single.value
      .computeValue({});
}

List<String> errorsOf(String source) {
  var parser = parse(source);
  parser.parseDocument();
  return parser.errors.map((e) => e.message).toList();
}

void main() {
  group('document', () {
    test('rejects trailing tokens', () {
      expect(errorsOf('{ a } }}} garbage'), ['Unexpected "}".']);
    });

    test('operation without selection set names the operation', () {
      expect(errorsOf(r'query Q($a: Int)'), [
        'Missing selection set in operation definition.',
      ]);
    });
  });

  test('rejects empty braces and parentheses', () {
    const selections = ['A selection set cannot be empty.'];
    for (var text in [
      '{}',
      'query {}',
      '{ user { } }',
      '{ ... on User {} }',
      'fragment F on User {}',
    ]) {
      expect(errorsOf(text), selections, reason: text);
    }
    expect(errorsOf('{ user() }'), ['An argument list cannot be empty.']);
    expect(errorsOf('query Q() { a }'), [
      'Variable definitions cannot be empty.',
    ]);
    // Values can be empty, and a malformed item is one error.
    expect(errorsOf('{ a(x: {}, y: []) }'), isEmpty);
    expect(errorsOf('{ a(x) }'), ['Missing colon after name in argument.']);
  });

  group('numbers', () {
    test('uppercase and signed exponents', () {
      expect(argumentValue('{ a(x: 1E2) }'), 100);
      expect(argumentValue('{ a(x: 1e+2) }'), 100);
      expect(argumentValue('{ a(x: 15E-1) }'), 1.5);
      expect(argumentValue('{ a(x: -0.5) }'), -0.5);
    });

    test('exponents are exact doubles', () {
      expect(argumentValue('{ a(x: 1e19) }'), 1e19);
      expect(argumentValue('{ a(x: 1.1e2) }'), 110.0);
      expect(argumentValue('{ a(x: 1e3) }'), isA<double>());
      expect(argumentValue('{ a(x: 3) }'), isA<int>());
    });

    test('an integer too large for an int is a double', () {
      expect(argumentValue('{ a(x: 99999999999999999999) }'), 1e20);
    });

    test('rejects leading zeros and incomplete numbers', () {
      for (var bad in ['007', '1E', '1.', '1.5.5', '1x']) {
        expect(
          () => parse('{ a(x: $bad) }').parseDocument(),
          throwsA(isA<SyntaxError>()),
          reason: bad,
        );
      }
    });
  });

  group('block strings', () {
    test('may contain quotes and escaped triple quotes', () {
      expect(argumentValue('{ a(x: """say "hi" """) }'), 'say "hi" ');
      expect(argumentValue(r'{ a(x: """a \""" b""") }'), 'a """ b');
    });

    test('keep backslashes and remove common indentation', () {
      expect(argumentValue(r'{ a(x: """C:\new""") }'), r'C:\new');
      expect(
        argumentValue(
          '{ a(x: """\n    Hello,\n      World!\n\n    Yours\n  """) }',
        ),
        'Hello,\n  World!\n\nYours',
      );
    });

    test('only spaces and tabs are indentation', () {
      expect(argumentValue('{ a(x: """\n   a\n  b\n   \n""") }'), ' a\nb\n ');
    });
  });

  group('strings', () {
    test('cannot hold a line break', () {
      expect(
        () => parse('{ a(x: "foo\n") }').parseDocument(),
        throwsA(
          isA<SyntaxError>().having(
            (e) => e.message,
            'message',
            'Unterminated string.',
          ),
        ),
      );
    });

    test('report a bad escape in a closed string, at its quote', () {
      for (var bad in [r'"\q"', r'"a\u12"']) {
        expect(
          () => parse('{ a(x: $bad) }').parseDocument(),
          throwsA(
            isA<SyntaxError>()
                .having(
                  (e) => e.message,
                  'message',
                  'Invalid escape sequence or character in string.',
                )
                .having((e) => e.span?.start.column, 'column', 7),
          ),
          reason: bad,
        );
      }
    });

    test('report an unterminated block string', () {
      expect(
        () => parse('{ a(x: """open) }').parseDocument(),
        throwsA(
          isA<SyntaxError>().having(
            (e) => e.message,
            'message',
            'Unterminated block string.',
          ),
        ),
      );
    });

    test('allow a tab', () {
      expect(argumentValue('{ a(x: "a\tb") }'), 'a\tb');
    });
  });

  test('a fragment cannot be named "on"', () {
    expect(errorsOf('fragment on on User { id }'), isNotEmpty);
  });

  test('a default value cannot use a variable', () {
    expect(errorsOf(r'query($a: Int = $b) { f(x: $a) }'), [
      'A default value cannot use a variable.',
    ]);
    expect(errorsOf(r'query($a: [Int] = [1, $b]) { f(x: $a) }'), [
      'A default value cannot use a variable.',
    ]);
    expect(errorsOf(r'query($a: Int = 1) { f(x: $a) }'), isEmpty);
  });

  test('an empty merged selection set has no span', () {
    expect(SelectionSetContext.merged([]).span, isNull);
  });

  test('directive with several arguments', () {
    var parser = parse('{ a @dir(x: 1, y: 2) }');
    var doc = parser.parseDocument();
    expect(parser.errors, isEmpty);
    var op = doc.definitions.single as OperationDefinitionContext;
    var directive = op.selectionSet.selections.single.field!.directives.single;
    expect(directive.arguments.map((a) => a.name), ['x', 'y']);
    expect(directive.argument!.name, 'x');
  });

  test('inline fragment without type condition', () {
    var parser = parse('{ ... @include(if: true) { a } ... { b } }');
    var doc = parser.parseDocument();
    expect(parser.errors, isEmpty);
    var op = doc.definitions.single as OperationDefinitionContext;
    var fragments = op.selectionSet.selections.map((s) => s.inlineFragment!);
    expect(fragments.map((f) => f.typeCondition), [null, null]);
    expect(fragments.first.directives.single.nameToken!.text, 'include');
  });

  test('fragment spread backtracking restores current token', () {
    var parser = parse('{ ... on A { a } }');
    parser.next(TokenType.LBRACE);
    var before = parser.current;
    expect(parser.parseFragmentSpread(), isNull);
    expect(parser.current, same(before));
  });

  group('a document nested too deep', () {
    const message = 'The document is nested more than 500 levels deep.';
    var documents = {
      'selection sets': (int n) => '${'{a' * n}${'}' * n}',
      'fragments': (int n) => '{${'...{' * (n - 1)}a${'}' * (n - 1)}}',
      'lists': (int n) => '{a(b: ${'[' * (n - 1)}${']' * (n - 1)})}',
      'objects': (int n) => '{a(b: ${'{c: ' * (n - 1)}1${'}' * (n - 1)})}',
      'types': (int n) => 'query(\$a: ${'[' * n}Int${']' * n}) {a}',
    };
    for (var MapEntry(key: name, value: document) in documents.entries) {
      test('is a single error: $name', () {
        for (var n in [501, 20000]) {
          var parser = Parser(scan(document(n)))..parseDocument();
          expect(parser.errors.map((e) => e.message), [message], reason: '$n');
          expect(parser.errors.single.span, isNotNull);
        }
      });

      test('can have as many levels as the limit: $name', () {
        var parser = Parser(scan(document(500)))..parseDocument();
        expect(parser.errors, isEmpty);
      });
    }

    test('has the limit of maxDepth', () {
      Parser parse(String text) =>
          Parser(scan(text), maxDepth: 2)..parseDocument();
      expect(parse('{a{b} c{d}}').errors, isEmpty);
      expect(parse('{a{b{c}}}').errors, hasLength(1));
    });
  });

  group('the span of a node', () {
    test('goes from its opening to its closing bracket', () {
      const text = r'query ($v: [Int] = [1 , 2 ]) { a(o: { k: [ 1 ] }) { b } }';
      var query =
          Parser(scan(text)).parseDocument().definitions.single
              as OperationDefinitionContext;
      var definition = query.variableDefinitions!.variableDefinitions.single;
      var field = query.selectionSet.selections.single.field!;
      expect(definition.type.span.text, '[Int]');
      expect(definition.defaultValue!.value.span!.text, '[1 , 2 ]');
      expect(query.selectionSet.span!.text, text.substring(29));
      expect(field.arguments.single.value.span!.text, '{ k: [ 1 ] }');
      expect(field.span!.text, 'a(o: { k: [ 1 ] }) { b }');
    });

    // Its cost was that of its depth times its size.
    var many = '1 ' * 50000;
    for (var (name, document) in [
      ('lists', (int n) => '{a(b: ${'[' * n}$many${']' * n})}'),
      ('objects', (int n) => '{a(b: ${'{c: ' * n}[$many]${'}' * n})}'),
      ('selection sets', (int n) => '${'{a' * n}{${'b ' * 50000}}${'}' * n}'),
    ]) {
      test('does not make deep documents slow: $name', () {
        Duration time(int depth) {
          var tokens = scan(document(depth));
          var watch = Stopwatch()..start();
          var parser = Parser(tokens);
          var parsed = parser.parseDocument();
          expect(parser.errors, isEmpty);
          void visit(SelectionSetContext? set) {
            if (set == null) return;
            set.span;
            for (var selection in set.selections) {
              visit(selection.field?.selectionSet);
            }
          }

          visit(
            (parsed.definitions.single as OperationDefinitionContext)
                .selectionSet,
          );
          return watch.elapsed;
        }

        time(1); // Warms up.
        // The best of three, as other programs may be running.
        Duration best(int depth) =>
            [for (var i = 0; i < 3; i++) time(depth)]
                .reduce((a, b) => a < b ? a : b);
        var flat = best(1), deep = best(480);
        expect(deep, lessThan(flat * 5 + const Duration(milliseconds: 100)));
      });
    }
  });
}
