import 'dart:async';

import 'package:graphql_schema2/graphql_schema2.dart';
import 'package:graphql_server2/graphql_server2.dart';
import 'package:test/test.dart';

enum _Color { red }

void main() {
  final itemType = objectType(
    'Item',
    fields: [field('x', graphQLString), field('y', graphQLString)],
  );

  Future<dynamic> run(
    List<GraphQLObjectField> fields,
    String text, {
    List<GraphQLObjectField>? mutations,
    Map<String, dynamic> variables = const {},
    Map<String, dynamic> globals = const {},
  }) async => GraphQL(
    graphQLSchema(
      queryType: objectType('Query', fields: fields),
      mutationType: mutations == null
          ? null
          : objectType('Mutation', fields: mutations),
    ),
  ).parseAndExecute(text, variableValues: variables, globalVariables: globals);

  /// A field `echo`, which returns its argument [input] as text.
  GraphQLObjectField echo(GraphQLFieldInput input) => field(
    'echo',
    graphQLString,
    inputs: [input],
    resolve: (_, args) => '$args',
  );

  test('a field selected twice is resolved once', () async {
    var calls = 0;
    var result = await run(
      [field('a', graphQLString)],
      'mutation { make { x } make { y } }',
      mutations: [
        field(
          'make',
          itemType,
          resolve: (_, _) {
            calls++;
            return {'x': '1', 'y': '2'};
          },
        ),
      ],
    );
    expect(result, {
      'make': {'x': '1', 'y': '2'},
    });
    expect(calls, 1);
  });

  test('several invalid list items leave no uncaught error', () async {
    var uncaught = <Object>[];
    Object? thrown;
    await runZonedGuarded(() async {
      try {
        await run([
          field(
            'list',
            listOf<dynamic, dynamic>(graphQLInt),
            resolve: (_, _) => ['a', 'b', 'c'],
          ),
        ], '{ list }');
      } catch (e) {
        thrown = e;
      }
      await Future<void>.delayed(Duration.zero);
    }, (e, _) => uncaught.add(e));
    expect(thrown, isA<GraphQLException>());
    expect(uncaught, isEmpty);
  });

  test('fragments that spread each other end', () async {
    var result = await run(
      [field('a', graphQLString, resolve: (_, _) => 'a')],
      '{ ...F } '
      'fragment F on Query { a ...G } '
      'fragment G on Query { ... { ...F } }',
    );
    expect(result, {'a': 'a'});
  });

  test('null is accepted for a nullable argument only', () async {
    expect(
      await run([
        echo(GraphQLFieldInput('s', graphQLString)),
      ], '{ echo(s: null) }'),
      {'echo': '{s: null}'},
    );
    expect(
      run([
        echo(GraphQLFieldInput('s', graphQLString.nonNullable())),
      ], '{ echo(s: null) }'),
      throwsA(isA<GraphQLException>()),
    );
  });

  test('a null item of a [Int!] variable is rejected', () {
    expect(
      run(
        [echo(GraphQLFieldInput('ids', listOf(graphQLInt.nonNullable())))],
        r'query ($ids: [Int!]) { echo(ids: $ids) }',
        variables: {
          'ids': [1, null],
        },
      ),
      throwsA(isA<GraphQLException>()),
    );
  });

  test('an omitted input field takes its default', () async {
    var input = inputObjectType(
      'In',
      inputFields: [inputField('n', graphQLInt.nonNullable(), defaultValue: 5)],
    );
    expect(
      await run([echo(GraphQLFieldInput('i', input))], '{ echo(i: {}) }'),
      {'echo': '{i: {n: 5}}'},
    );
  });

  test('@jsonpath reads through a non-null field', () async {
    var result = await run(
      [field('a', graphQLString)],
      r'mutation ($s: String @jsonpath(path: "$.make.x")) '
      r'{ make { x } use(s: $s) }',
      mutations: [
        field('make', itemType.nonNullable(), resolve: (_, _) => {'x': 'made'}),
        field(
          'use',
          graphQLString,
          inputs: [GraphQLFieldInput('s', graphQLString)],
          resolve: (_, args) => args['s'] as String?,
        ),
      ],
    );
    expect(result['use'], 'made');
  });

  test('global variables reach resolvers, but not the client', () async {
    Map<String, dynamic>? received;
    var result = await run(
      [
        field(
          'echo',
          graphQLString,
          inputs: [GraphQLFieldInput('s', graphQLString)],
          resolve: (_, args) {
            received = args;
            return '${args['s']}';
          },
        ),
      ],
      r'{ echo(s: $__secret) }',
      globals: {'__secret': 'hidden'},
    );
    expect(result, {'echo': 'null'});
    expect(received, {'__secret': 'hidden', 's': null});
  });

  group('a variable', () {
    /// Runs `echo(v: $v)` with `$v` declared as [declared].
    Future<dynamic> use(String declared, GraphQLType type, [Object? value]) =>
        run(
          [echo(GraphQLFieldInput('v', type))],
          'query (\$v: $declared) { echo(v: \$v) }',
          variables: {'v': ?value},
        );
    final fails = throwsA(isA<GraphQLException>());

    test('of another type than its argument is rejected', () async {
      await expectLater(
        use('Int', graphQLString, 1),
        throwsA(
          isA<GraphQLException>().having(
            (e) => e.errors.single.message,
            'message',
            r'Variable "$v" of type "Int" cannot be used for argument "v" of '
                'type "String".',
          ),
        ),
      );
      await expectLater(use('Int', graphQLString), fails);
      await expectLater(use('Int', graphQLFloat, 1), fails);
      await expectLater(use('[Int]', listOf(graphQLString), [1]), fails);
      await expectLater(use('Int', listOf(graphQLInt), 1), fails);
      await expectLater(use('[Int]', graphQLInt, [1]), fails);
    });

    test('of the same type is accepted', () async {
      expect(await use('Int!', graphQLInt, 1), {'echo': '{v: 1}'});
      expect(await use('Int', graphQLInt.nonNullable(), 1), {'echo': '{v: 1}'});
      expect(await use('ID!', graphQLString, 'a'), {'echo': '{v: a}'});
      expect(await use('String', graphQLId, 'a'), {'echo': '{v: a}'});
      expect(await use('DateTime', graphQLDate, '2020-01-01'), {
        'echo': '{v: 2020-01-01 00:00:00.000}',
      });
      expect(await use('[Int]', listOf(graphQLInt.nonNullable()), [1, 2]), {
        'echo': '{v: [1, 2]}',
      });
    });

    test('with a null item for a list of non-null items is rejected', () {
      expect(use('[Int]', listOf(graphQLInt.nonNullable()), [1, null]), fails);
    });

    test('is held to the limits of its argument', () async {
      await expectLater(use('Int', graphQLPositiveInt, -1), fails);
      await expectLater(use('[Int]', listOf(graphQLPositiveInt), [-1]), fails);
      expect(await use('Int', graphQLPositiveInt, 1), {'echo': '{v: 1}'});
    });

    test('has its default validated and converted', () async {
      await expectLater(use('String = 5', graphQLString), fails);
      var color = enumType<_Color>('Color', {'RED': _Color.red});
      expect(await use('Color = RED', color), {'echo': '{v: _Color.red}'});
    });

    test('read by @jsonpath is validated', () {
      expect(
        run([
          field('n', graphQLInt, resolve: (_, _) => 1),
          echo(GraphQLFieldInput('v', graphQLString)),
        ], r'query ($v: String @jsonpath(path: "$.n")) { n echo(v: $v) }'),
        fails,
      );
    });
  });

  group('introspection', () {
    test('__type of an unknown name is null', () async {
      expect(
        await run([
          field('a', graphQLString),
        ], '{ __type(name: "Nope") { name } }'),
        {'__type': null},
      );
    });

    test('default values are GraphQL literals', () async {
      var color = enumType<_Color>('Color', {'RED': _Color.red});
      var input = inputObjectType(
        'In',
        inputFields: [inputField('c', color), inputField('s', graphQLString)],
      );
      var result = await run([
        field(
          'a',
          graphQLString,
          inputs: [
            GraphQLFieldInput('s', graphQLString, defaultValue: 'a "b"'),
            GraphQLFieldInput('n', graphQLInt, defaultValue: 3),
            GraphQLFieldInput('c', color, defaultValue: _Color.red),
            GraphQLFieldInput(
              'l',
              listOf(graphQLString),
              defaultValue: ['x', 'y'],
            ),
            GraphQLFieldInput(
              'i',
              input,
              defaultValue: {'c': _Color.red, 's': 'z'},
            ),
            GraphQLFieldInput('none', graphQLString),
          ],
        ),
      ], '{ __type(name: "Query") { fields { name args { defaultValue } } } }');
      var a = (result['__type']['fields'] as List).firstWhere(
        (f) => f['name'] == 'a',
      );
      expect(
        [for (var arg in a['args']) arg['defaultValue']],
        [r'"a \"b\""', '3', 'RED', '["x", "y"]', '{c: RED, s: "z"}', null],
      );
    });
  });
}
