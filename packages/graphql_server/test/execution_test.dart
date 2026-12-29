import 'dart:async';

import 'package:graphql_schema2/graphql_schema2.dart';
import 'package:graphql_server2/graphql_server2.dart';
import 'package:test/test.dart';

enum _Color { red }

class _Pet {
  _Pet(this.name);
  final String name;
}

class _Dog extends _Pet {
  _Dog(super.name);
}

class _Cat extends _Pet {
  _Cat(super.name);
}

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

  test('a fragment that spreads itself is rejected', () async {
    var node = objectType('Node');
    node.fields.add(field('self', node));
    var data = <String, dynamic>{};
    data['self'] = data;
    var calls = 0;
    Future<dynamic> query(String text) => run([
      field(
        'node',
        node,
        resolve: (_, _) {
          calls++;
          return data;
        },
      ),
    ], text);

    for (var text in [
      '{ node { ...F } } fragment F on Node { self { ...F } }',
      '{ node { ...F } } fragment F on Node { ...G } '
          'fragment G on Node { ... { self { ...F } } }',
    ]) {
      await expectLater(
        query(text),
        throwsA(
          isA<GraphQLException>().having(
            (e) => e.errors.single.message,
            'message',
            'Cannot spread fragment "F" within itself.',
          ),
        ),
      );
    }
    expect(calls, 0);

    // A fragment spread twice, but not within itself, is fine.
    expect(
      await query(
        '{ node { ...F self { ...F } } } '
        'fragment F on Node { self { __typename } }',
      ),
      {
        'node': {
          'self': {
            '__typename': 'Node',
            'self': {'__typename': 'Node'},
          },
        },
      },
    );
  });

  test('an ID takes an integer, and a list a single value', () async {
    var input = inputObjectType(
      'In',
      inputFields: [
        inputField('id', graphQLId),
        inputField('tags', listOf(graphQLString)),
      ],
    );
    Future<dynamic> echoed(GraphQLType type, String text, [Object? value]) =>
        run(
          [echo(GraphQLFieldInput('v', type))],
          text,
          variables: {'v': ?value},
        );

    expect(await echoed(graphQLId, '{ echo(v: 1) }'), {'echo': '{v: 1}'});
    expect(await echoed(graphQLId, r'query ($v: ID) { echo(v: $v) }', 1), {
      'echo': '{v: 1}',
    });
    var tags = listOf(graphQLString);
    expect(await echoed(tags, '{ echo(v: "a") }'), {'echo': '{v: [a]}'});
    expect(await echoed(tags, r'query ($v: [String]) { echo(v: $v) }', 'a'), {
      'echo': '{v: [a]}',
    });
    expect(await echoed(input, '{ echo(v: {id: 1, tags: "a"}) }'), {
      'echo': '{v: {id: 1, tags: [a]}}',
    });
  });

  group('variables within a literal', () {
    var color = enumType<_Color>('Color', {'RED': _Color.red});
    var input = inputObjectType(
      'In',
      inputFields: [
        inputField('c', color),
        inputField('d', graphQLDate),
        inputField('cs', listOf(color)),
      ],
    );

    test('are converted once', () async {
      expect(
        await run(
          [echo(GraphQLFieldInput('i', input))],
          r'query ($c: Color, $d: Date, $e: Color = RED) '
          r'{ echo(i: {c: $c, d: $d, cs: [$c, $e]}) }',
          variables: {'c': 'RED', 'd': '2020-01-01'},
        ),
        {
          'echo':
              '{i: {c: _Color.red, d: 2020-01-01 00:00:00.000, '
              'cs: [_Color.red, _Color.red]}}',
        },
      );
    });

    test('can be an input object', () async {
      var outer = inputObjectType('Out', inputFields: [inputField('i', input)]);
      expect(
        await run(
          [echo(GraphQLFieldInput('o', outer))],
          r'query ($i: In) { echo(o: {i: $i}) }',
          variables: {
            'i': {'c': 'RED'},
          },
        ),
        {'echo': '{o: {i: {c: _Color.red}}}'},
      );
    });

    test('are still validated', () {
      expect(
        run(
          [echo(GraphQLFieldInput('i', input))],
          r'query ($n: Int) { echo(i: {c: $n}) }',
          variables: {'n': 1},
        ),
        throwsA(isA<GraphQLException>()),
      );
    });

    test('are read by @jsonpath', () async {
      expect(
        await run([
          field('d', graphQLDate, resolve: (_, _) => DateTime(2020)),
          echo(GraphQLFieldInput('i', input)),
        ], r'query ($d: Date @jsonpath(path: "$.d")) { d echo(i: {d: $d}) }'),
        containsPair('echo', '{i: {d: 2020-01-01 00:00:00.000}}'),
      );
    });
  });

  group('abstract types', () {
    GraphQLObjectField name() => field<dynamic, dynamic>(
      'name',
      graphQLString,
      resolve: (obj, _) => (obj as _Pet).name,
    );
    final named = objectType(
      'Named',
      isInterface: true,
      fields: [field('name', graphQLString)],
    );
    final dog = objectType(
      'Dog',
      interfaces: [named],
      isTypeOf: instanceOf<_Dog>(),
      fields: [name()],
    );
    final cat = objectType(
      'Cat',
      interfaces: [named],
      isTypeOf: (obj) => obj is _Cat,
      fields: [
        name(),
        field('lives', graphQLInt, resolve: (_, _) => 9),
      ],
    );
    final union = GraphQLUnionType('Pet', [dog, cat]);

    const text =
        '{ pets { __typename ... on Dog { dog: name } '
        '... on Cat { cat: name } ...N } } fragment N on Named { name }';

    for (var type in [union, named]) {
      test('take model objects, for ${type.name}', () async {
        expect(
          await run([
            field<dynamic, dynamic>(
              'pets',
              listOf<dynamic, dynamic>(type),
              resolve: (_, _) => [_Dog('Rex'), _Cat('Tom')],
            ),
          ], text),
          {
            'pets': [
              {'__typename': 'Dog', 'dog': 'Rex', 'name': 'Rex'},
              {'__typename': 'Cat', 'cat': 'Tom', 'name': 'Tom'},
            ],
          },
        );
      });

      test('take maps, for ${type.name}', () async {
        expect(
          await run([
            field<dynamic, dynamic>(
              'pets',
              listOf<dynamic, dynamic>(type),
              resolve: (_, _) => [
                {'name': 'Tom', 'lives': 9},
              ],
            ),
          ], text),
          {
            'pets': [
              {'__typename': 'Cat', 'cat': 'Tom', 'name': 'Tom'},
            ],
          },
        );
      });
    }

    test('prefer a subclass, in any order', () async {
      GraphQLObjectType of<T>(String type) =>
          objectType(type, isTypeOf: instanceOf<T>(), fields: [name()]);
      var pet = of<_Pet>('AnyPet'), dog = of<_Dog>('Dog');
      for (var types in [
        [pet, dog],
        [dog, pet],
      ]) {
        expect(
          await run([
            field<dynamic, dynamic>(
              'pets',
              listOf<dynamic, dynamic>(GraphQLUnionType('U', types)),
              resolve: (_, _) => [_Dog('Rex'), _Cat('Tom')],
            ),
          ], '{ pets { __typename } }'),
          {
            'pets': [
              {'__typename': 'Dog'},
              {'__typename': 'AnyPet'},
            ],
          },
        );
      }
    });

    test('name an object of no known type in an error', () {
      expect(
        run([
          field<dynamic, dynamic>('pets', union, resolve: (_, _) => _Pet('?')),
        ], '{ pets { __typename } }'),
        throwsA(
          isA<GraphQLException>().having(
            (e) => e.errors.single.message,
            'message',
            contains('isTypeOf'),
          ),
        ),
      );
    });

    test('a fragment on the query type applies', () async {
      expect(
        await run([
          field('a', graphQLString, resolve: (_, _) => 'a'),
        ], '{ ...F ... on Query { b: a } } fragment F on Query { a }'),
        {'a': 'a', 'b': 'a'},
      );
    });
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
    var received = <Map<String, dynamic>>[];
    Future<dynamic> query(String text) => run(
      [
        field(
          'echo',
          graphQLString,
          inputs: [GraphQLFieldInput('s', graphQLString)],
          resolve: (_, args) {
            received.add(args);
            return '${args['s']}';
          },
        ),
      ],
      text,
      globals: {'__secret': 'hidden'},
    );
    await query('{ echo }');
    await expectLater(
      query(r'{ echo(s: $__secret) }'),
      throwsA(isA<GraphQLException>()),
    );
    // Declared, it is a variable of the client's own.
    expect(await query(r'query ($__secret: String) { echo(s: $__secret) }'), {
      'echo': 'null',
    });
    expect(received, [
      {'__secret': 'hidden'},
      {'__secret': 'hidden'},
    ]);
  });

  test('an undefined variable is rejected, wherever it is', () async {
    var input = inputObjectType(
      'In',
      inputFields: [inputField('n', graphQLInt)],
    );
    for (var text in [
      r'{ echo(i: $x) }',
      r'{ echo(i: {n: $x}) }',
      r'{ echo @include(if: $x) }',
      r'{ ...F } fragment F on Query { echo(i: $x) }',
    ]) {
      await expectLater(
        run([echo(GraphQLFieldInput('i', input))], text),
        throwsA(
          isA<GraphQLException>()
              .having((e) => e.hasData, 'hasData', isFalse)
              .having(
                (e) => e.errors.single.message,
                'message',
                r'Variable "$x" is not defined.',
              ),
        ),
        reason: text,
      );
    }
  });

  test('an omitted variable leaves its input field out', () async {
    var input = inputObjectType(
      'In',
      inputFields: [
        inputField('n', graphQLInt.nonNullable(), defaultValue: 5),
        inputField('m', graphQLInt, defaultValue: 6),
      ],
    );
    Future<dynamic> query([Map<String, dynamic> variables = const {}]) => run(
      [echo(GraphQLFieldInput('i', input))],
      r'query ($n: Int, $m: Int) { echo(i: {n: $n, m: $m}) }',
      variables: variables,
    );
    expect(await query(), {'echo': '{i: {n: 5, m: 6}}'});
    expect(await query({'n': 1, 'm': null}), {'echo': '{i: {n: 1, m: null}}'});
  });

  test('a @jsonpath value that does not fit fails the field using it', () async {
    GraphQLException? error;
    try {
      await run(
        [field('a', graphQLString)],
        r'mutation ($v: String @jsonpath(path: "$.n")) { n use(s: $v) after }',
        mutations: [
          field('n', graphQLInt, resolve: (_, _) => 7),
          field(
            'use',
            graphQLString,
            inputs: [GraphQLFieldInput('s', graphQLString)],
            resolve: (_, _) => fail('Resolved'),
          ),
          field('after', graphQLString, resolve: (_, _) => 'done'),
        ],
      );
    } on GraphQLException catch (e) {
      error = e;
    }
    expect(error!.data, {'n': 7, 'use': null, 'after': 'done'});
    expect(error.errors.single.message, 'Expected "v" to be a string.');
    expect(error.errors.single.path, ['use']);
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

  group('a Map', () {
    test('has its fields read by name, and the others resolved', () async {
      var user = objectType(
        'User',
        fields: [
          field('first', graphQLString, resolve: (_, _) => 'resolved'),
          field('empty', graphQLString, resolve: (_, _) => 'resolved'),
          field('plain', graphQLString),
          field<dynamic, dynamic>(
            'full',
            graphQLString,
            inputs: [GraphQLFieldInput('end', graphQLString)],
            resolve: (user, args) => '${user['first']}${args['end']}',
          ),
        ],
      );
      expect(
        await run([
          field<dynamic, dynamic>(
            'user',
            user,
            resolve: (_, _) => {'first': 'A', 'empty': null},
          ),
        ], '{ user { first empty plain full(end: "!") } }'),
        {
          'user': {'first': 'A', 'empty': null, 'plain': null, 'full': 'A!'},
        },
      );
    });

    test('that is an event does not call the resolver again', () async {
      var calls = 0;
      var graphQL = GraphQL(
        graphQLSchema(
          queryType: objectType('Query', fields: [field('a', graphQLString)]),
          subscriptionType: objectType(
            'Subscription',
            fields: [
              field<dynamic, dynamic>(
                'tick',
                graphQLInt,
                resolve: (_, _) {
                  calls++;
                  return Stream.value({'other': 1});
                },
              ),
            ],
          ),
        ),
      );
      var events =
          await graphQL.parseAndExecute('subscription { tick }') as Stream;
      expect(await events.toList(), [
        {
          'data': {'tick': null},
        },
      ]);
      expect(calls, 1);
    });

    test('can have an integer as an ID, and the name of an enum', () async {
      var item = objectType(
        'Item',
        fields: [
          field('id', graphQLId.nonNullable()),
          field('ids', listOf(graphQLId)),
          field('color', enumType('Color', {'RED': 'r', 'GREEN': 'g'})),
        ],
      );
      for (var type in [
        item,
        GraphQLUnionType('Any', [item]),
      ]) {
        expect(
          await run([
            field<dynamic, dynamic>(
              'item',
              type,
              resolve: (_, _) => {
                'id': 5,
                'ids': [1, 2],
                'color': 'RED',
              },
            ),
          ], '{ item { ... on Item { id ids color } } }'),
          {
            'item': {
              'id': '5',
              'ids': ['1', '2'],
              'color': 'RED',
            },
          },
        );
      }
    });
  });

  test('an integer is an Int of a union rather than an ID', () async {
    var union = GraphQLUnionType('Any', [
      objectType('WithId', fields: [field('id', graphQLId)]),
      objectType('WithInt', fields: [field('id', graphQLInt)]),
    ]);
    for (var (id, type) in [(1, 'WithInt'), ('1', 'WithId')]) {
      expect(
        await run([
          field<dynamic, dynamic>('any', union, resolve: (_, _) => {'id': id}),
        ], '{ any { __typename } }'),
        {
          'any': {'__typename': type},
        },
      );
    }
  });

  group('a Map of a union or interface', () {
    final owner = objectType(
      'Owner',
      isTypeOf: instanceOf<_Pet>(),
      fields: [
        field<dynamic, dynamic>(
          'name',
          graphQLString,
          resolve: (obj, _) => (obj as _Pet).name,
        ),
      ],
    );
    final animal = objectType(
      'Animal',
      isInterface: true,
      fields: [field('name', graphQLString)],
    );
    final dog = objectType(
      'Dog',
      interfaces: [animal],
      fields: [
        field('name', graphQLString),
        field('bark', graphQLString),
        field('owner', owner),
      ],
    );
    final cat = objectType(
      'Cat',
      interfaces: [animal],
      fields: [
        field('name', graphQLString),
        field('meow', graphQLString),
        field('owner', owner),
      ],
    );
    final union = GraphQLUnionType('Pet', [dog, cat]);
    dog.fields.add(field('friends', listOf(union)));

    Future<Object?> pet(GraphQLType type, Object? value, String fields) => run([
      field<dynamic, dynamic>('pet', type, resolve: (_, _) => value),
    ], '{ pet { $fields } }');

    test('can hold model objects, and Maps with a __typename', () async {
      for (var type in [union, animal]) {
        expect(
          await pet(
            type,
            {
              'bark': 'w',
              'owner': _Dog('Ann'),
              'friends': [
                {'__typename': 'Cat', 'name': 'Tom'},
                {'meow': 'm', 'owner': _Dog('Bob')},
              ],
            },
            '... on Dog { bark owner { name } friends { __typename '
            '... on Cat { name owner { name } } } }',
          ),
          {
            'pet': {
              'bark': 'w',
              'owner': {'name': 'Ann'},
              'friends': [
                {'__typename': 'Cat', 'name': 'Tom', 'owner': null},
                {
                  '__typename': 'Cat',
                  'name': null,
                  'owner': {'name': 'Bob'},
                },
              ],
            },
          },
        );
      }
      // Its fields must still be those of a type.
      await expectLater(
        pet(union, {'bark': 1, 'owner': _Dog('Ann')}, '__typename'),
        throwsA(isA<GraphQLException>()),
      );
      await expectLater(
        pet(union, {'bark': 'w', 'owner': 'Ann'}, '__typename'),
        throwsA(isA<GraphQLException>()),
      );
    });

    test('never has the name of the interface as __typename', () async {
      expect(await pet(animal, {'name': 'x'}, 'name'), {
        'pet': {'name': 'x'},
      });
      await expectLater(
        pet(animal, {'name': 'x'}, 'name __typename'),
        throwsA(
          isA<GraphQLException>()
              .having((e) => e.data, 'data', {'pet': null})
              .having(
                (e) => e.errors.single.message,
                'message',
                startsWith('Cannot tell which type of "Animal"'),
              )
              .having((e) => e.errors.single.path, 'path', [
                'pet',
                '__typename',
              ]),
        ),
      );
      expect(
        await pet(animal, {'__typename': 'Cat', 'name': 'x'}, '__typename'),
        {
          'pet': {'__typename': 'Cat'},
        },
      );
    });
  });

  group('a Map of a union or interface', () {
    var loud = field(
      'loud',
      graphQLString.nonNullable(),
      resolve: (_, _) => 'WOOF',
    );
    var dog = objectType('Dog', fields: [field('name', graphQLString), loud]);
    var cat = objectType(
      'Cat',
      fields: [
        field('tags', listOf(graphQLString)),
        field('lives', graphQLInt.nonNullable()),
      ],
    );
    Future<Object?> pet(Map<String, Object?> value, [GraphQLType? type]) =>
        GraphQL(
          graphQLSchema(
            queryType: objectType(
              'Query',
              fields: [
                field(
                  'pet',
                  type ?? GraphQLUnionType('Pet', [dog, cat]),
                  resolve: (_, _) => value,
                ),
              ],
            ),
          ),
        ).parseAndExecute(
          type == null
              ? '{ pet { __typename ... on Dog { name loud } '
                    '... on Cat { tags } } }'
              : '{ pet { __typename ... on Dog { name loud } } }',
        );

    test('can lack a non-null field that has a resolver', () async {
      const result = {
        'pet': {'__typename': 'Dog', 'name': 'Rex', 'loud': 'WOOF'},
      };
      expect(await pet({'name': 'Rex'}), result);
      var animal = objectType(
        'Animal',
        isInterface: true,
        fields: [field('name', graphQLString)],
      );
      var terrier = objectType(
        'Dog',
        fields: [field('name', graphQLString), loud],
        interfaces: [animal],
      );
      expect(terrier.interfaces, [animal]);
      expect(await pet({'name': 'Rex'}, animal), result);
    });

    test('cannot lack one without a resolver, or have it as null', () async {
      for (var value in [
        {
          'tags': ['a'],
        },
        {'name': 'Rex', 'loud': null},
      ]) {
        await expectLater(
          pet(value),
          throwsA(isA<GraphQLException>()),
          reason: '$value',
        );
      }
    });

    test('is of the type that has all its fields, if there is one', () async {
      var puppy = objectType('Puppy', fields: [field('name', graphQLString)]);
      expect(
        await pet({'name': 'Rex'}, GraphQLUnionType('Pet', [dog, puppy])),
        {
          'pet': {'__typename': 'Puppy'},
        },
      );
    });

    test('can have null items in its lists', () async {
      expect(
        await pet({
          'tags': ['a', null],
          'lives': 9,
        }),
        {
          'pet': {
            '__typename': 'Cat',
            'tags': ['a', null],
          },
        },
      );
    });
  });

  test('null list items are read alike however they are sent', () async {
    Object? got;
    var input = inputObjectType(
      'In',
      inputFields: [inputField('l', listOf(graphQLInt))],
    );
    GraphQLObjectField echo(String name, GraphQLType type) => field(
      name,
      graphQLBoolean,
      inputs: [GraphQLFieldInput('v', type)],
      resolve: (_, args) {
        got = args['v'];
        return true;
      },
    );
    var graphQL = GraphQL(
      graphQLSchema(
        queryType: objectType(
          'Query',
          fields: [
            echo('all', listOf(graphQLInt)),
            echo('some', listOf(graphQLInt.nonNullable())),
            echo('positive', listOf(graphQLPositiveInt)),
            echo('object', input),
          ],
        ),
      ),
      customTypes: [input],
    );
    Future<Object?> run(
      String text, [
      Map<String, Object?> variables = const {},
    ]) {
      got = null;
      return graphQL.parseAndExecute(text, variableValues: variables);
    }

    const variables = {
      'v': [1, null],
    };
    for (var name in ['all', 'positive']) {
      await run('{ $name(v: [1, null]) }');
      expect(got, allOf(equals([1, null]), isA<List<int?>>()), reason: name);
      await run('query (\$v: [Int]) { $name(v: \$v) }', variables);
      expect(got, allOf(equals([1, null]), isA<List<int?>>()), reason: name);
      await run('query (\$v: [Int] = [1, null]) { $name(v: \$v) }');
      expect(got, [1, null], reason: name);
      await run('query (\$n: Int) { $name(v: [1, \$n]) }', {'n': null});
      expect(got, [1, null], reason: name);
      await run('{ $name(v: [1]) }');
      expect(got, isA<List<int>>(), reason: name);
    }

    const object = {
      'l': [1, null],
    };
    await run('{ object(v: {l: [1, null]}) }');
    expect(got, object);
    await run(r'query ($v: In) { object(v: $v) }', {'v': object});
    expect(got, object);

    for (var (text, given) in [
      ('{ some(v: [1, null]) }', const <String, Object?>{}),
      (r'query ($v: [Int]) { some(v: $v) }', variables),
    ]) {
      await expectLater(
        run(text, given),
        throwsA(isA<GraphQLException>()),
        reason: text,
      );
    }
  });

  test('a request nested too deep is an error', () async {
    var input = inputObjectType('In');
    input.inputFields.add(inputField('i', input));
    var graphQL = GraphQL(
      graphQLSchema(
        queryType: objectType(
          'Query',
          fields: [
            field(
              'a',
              graphQLString,
              inputs: [GraphQLFieldInput('v', input)],
              resolve: (_, _) => 'x',
            ),
          ],
        ),
      ),
      customTypes: [input],
    );
    Matcher fails(String message) => throwsA(
      isA<GraphQLException>().having(
        (e) => e.errors.single.message,
        'message',
        message,
      ),
    );
    const tooDeep = 'The document is nested more than 500 levels deep.';

    await expectLater(
      () => graphQL.parseAndExecute('{${'...{' * 4000}a${'}' * 4000}}'),
      fails(tooDeep),
    );

    // Fragments, each a level, in either order.
    String chain(int n, {bool reversed = false}) {
      var fragments = [
        for (var i = 1; i < n - 1; i++)
          'fragment F$i on Query { ...F${i + 1} }',
        'fragment F${n - 1} on Query { a }',
      ];
      return '{ ...F1 } ${(reversed ? fragments.reversed : fragments).join(' ')}';
    }

    for (var reversed in [false, true]) {
      expect(await graphQL.parseAndExecute(chain(500, reversed: reversed)), {
        'a': 'x',
      });
      for (var n in [501, 10000]) {
        await expectLater(
          () => graphQL.parseAndExecute(chain(n, reversed: reversed)),
          fails(tooDeep),
          reason: '$n $reversed',
        );
      }
    }

    Future<Object?> variable(int n) {
      Object? value;
      for (var i = 0; i < n; i++) {
        value = {'i': value};
      }
      return graphQL.parseAndExecute(
        r'query ($v: In) { a(v: $v) }',
        variableValues: {'v': value},
      );
    }

    expect(await variable(500), {'a': 'x'});
    for (var n in [501, 10000]) {
      await expectLater(
        () => variable(n),
        fails('The value of variable "v" is nested more than 500 levels deep.'),
      );
    }
  });
}
