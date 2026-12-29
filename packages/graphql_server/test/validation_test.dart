import 'package:graphql_schema2/graphql_schema2.dart';
import 'package:graphql_server2/graphql_server2.dart';
import 'package:test/test.dart';

/// The validation rules of the specification, and what valid requests give:
/// https://spec.graphql.org/October2021/#sec-Validation
void main() {
  var calls = <String>[];
  Map<String, dynamic>? received;
  setUp(() {
    calls.clear();
    received = null;
  });

  var named = objectType(
    'Named',
    isInterface: true,
    fields: [field('name', graphQLString)],
  );
  var user = objectType('User', fields: [field('name', graphQLString)]);
  var cat = objectType('Cat', fields: [field('meow', graphQLString)]);
  var inner = GraphQLInputObjectType(
    'Inner',
    inputFields: [
      inputField('a', graphQLInt),
      inputField('b', graphQLInt, defaultValue: 2),
    ],
  );
  var outer = GraphQLInputObjectType(
    'Outer',
    inputFields: [
      inputField('inner', inner, defaultValue: {'a': 1}),
      inputField('n', graphQLInt),
    ],
  );
  // A scalar whose conversion fails with an error of its own.
  var fragile = _Fragile();

  var graphQL = GraphQL(
    graphQLSchema(
      queryType: objectType(
        'Query',
        interfaces: [named],
        fields: [
          field('name', graphQLString, resolve: (_, _) => 'root'),
          field('user', user, resolve: (_, _) => {'name': 'a'}),
          field('users', listOf(user), resolve: (_, _) => []),
          field('pet', GraphQLUnionType('Pet', [cat]), resolve: (_, _) => null),
          field('whole', graphQLFloat, resolve: (_, _) => 10),
          field('wholes', listOf(graphQLFloat), resolve: (_, _) => [1, 2.5]),
          field('infinite', graphQLFloat, resolve: (_, _) => double.infinity),
          field(
            'echo',
            graphQLString,
            inputs: [
              GraphQLFieldInput('s', graphQLString, defaultValue: 'default'),
              GraphQLFieldInput('n', graphQLInt),
              GraphQLFieldInput('f', graphQLFloat),
              GraphQLFieldInput('list', listOf(graphQLInt)),
              GraphQLFieldInput('outer', outer, defaultValue: {'n': 3}),
              GraphQLFieldInput('fragile', fragile),
            ],
            resolve: (_, args) {
              received = args;
              return 'echo';
            },
          ),
          field(
            'required',
            graphQLString,
            inputs: [GraphQLFieldInput('id', graphQLId.nonNullable())],
            resolve: (_, args) => '${args['id']}',
          ),
        ],
      ),
      mutationType: objectType(
        'Mutation',
        fields: [
          field(
            'wipe',
            graphQLBoolean,
            resolve: (_, _) {
              calls.add('wipe');
              return true;
            },
          ),
        ],
      ),
      directiveTypes: [
        GraphQLDirectiveType(
          'cache',
          locations: {DirectiveLocation.field},
          inputFields: [inputField('seconds', graphQLInt.nonNullable())],
        ),
      ],
    ),
  );

  Future<Map<String, dynamic>> run(
    String text, [
    Map<String, dynamic> variables = const {},
  ]) async => await graphQL.parseAndExecute(text, variableValues: variables);

  Future<GraphQLException> failure(
    String text, [
    Map<String, dynamic> variables = const {},
  ]) async {
    Object? result;
    try {
      result = await run(text, variables);
    } on GraphQLException catch (e) {
      return e;
    }
    fail('Succeeded with $result');
  }

  /// The rules, each with invalid requests and what their only error has.
  const rules = {
    'known argument names': [
      ('{ echo(nope: 1) }', 'Unknown argument "nope" of field "echo".'),
      ('{ __typename(a: 1) }', 'Unknown argument "a" of field "__typename".'),
      (
        '{ name @include(if: true, a: 1) }',
        'Unknown argument "a" of directive "@include".',
      ),
    ],
    'unique argument names': [
      ('{ echo(n: 1, n: 2) }', 'only one argument named "n"'),
    ],
    'provided required arguments': [
      ('{ required }', 'Missing value for argument "id" of field "required".'),
      (
        '{ name @skip }',
        'Missing value for argument "if" of directive "@skip".',
      ),
      (
        '{ name @cache }',
        'Missing value for argument "seconds" of directive "@cache".',
      ),
    ],
    'values of correct type': [
      ('{ echo(n: "a") }', 'argument "n"'),
      ('{ echo(f: 1e999) }', 'argument "f"'),
      ('{ required(id: null) }', 'argument "id"'),
      ('{ name @skip(if: 1) }', 'argument "if"'),
    ],
    'unique input field names': [
      ('{ echo(outer: {n: 1, n: 2}) }', 'only one input field named "n"'),
      (
        '{ echo(outer: {inner: {a: 1, a: 2}}) }',
        'only one input field named "a"',
      ),
    ],
    'known directives': [
      ('{ name @nope }', 'Unknown directive "@nope".'),
      ('{ ... @nope { name } }', 'Unknown directive "@nope".'),
      ('query @nope { name }', 'Unknown directive "@nope".'),
      ('{ ...F @nope } fragment F on Query { name }', 'Unknown directive'),
      (r'query($n: Int @nope) { echo(n: $n) }', 'Unknown directive "@nope".'),
      (
        'query @skip(if: true) { name }',
        'Directive "@skip" cannot be used here.',
      ),
      (
        r'query($n: Int @skip(if: true)) { echo(n: $n) }',
        'Directive "@skip" cannot be used here.',
      ),
      (
        '{ ... @cache(seconds: 1) { name } }',
        'Directive "@cache" cannot be used here.',
      ),
      (
        r'{ name @jsonpath(path: "$.a") }',
        'Directive "@jsonpath" cannot be used here.',
      ),
    ],
    'unique directives per location': [
      ('{ name @skip(if: false) @skip(if: false) }', 'only once'),
    ],
    'leaf field selections': [
      (
        '{ user }',
        'Field "user" must have a selection of the fields of type "User".',
      ),
      ('{ users }', 'Field "users" must have a selection'),
      ('{ pet }', 'Field "pet" must have a selection'),
      ('{ name { a } }', 'Field "name" cannot have a selection'),
      ('{ __typename { id } }', 'Field "__typename" cannot have a selection'),
    ],
    'fragments on composite types': [
      ('{ ... on String { a } }', 'A fragment cannot be on type "String".'),
      (
        '{ ...F } fragment F on Int { a }',
        'A fragment cannot be on type "Int".',
      ),
    ],
    'no fragment cycles': [
      ('{ ...F } fragment F on Query { ...F }', 'within itself'),
    ],
    'unique variable names': [
      (
        r'query($n: Int, $n: Int) { echo(n: $n) }',
        r'There can be only one variable named "$n".',
      ),
    ],
    'variables are input types': [
      (
        r'query($u: User) { name }',
        r'Variable "$u" cannot be of type "User", which is not an input type.',
      ),
      (r'query($u: [User!]!) { name }', 'which is not an input type'),
      (r'query($u: Named) { name }', 'which is not an input type'),
    ],
    'known type names': [
      (r'query($n: Nope) { name }', 'Unknown type "Nope".'),
      (r'query($n: [Nope!]) { name }', 'Unknown type "[Nope!]".'),
    ],
    'no undefined variables': [
      (r'{ echo(n: $n) }', r'Variable "$n" is not defined.'),
      (r'{ echo(list: [$n]) }', r'Variable "$n" is not defined.'),
      (r'{ name @skip(if: $n) }', r'Variable "$n" is not defined.'),
    ],
    'variables in allowed positions': [
      (
        r'query($s: String) { echo(n: $s) }',
        r'Variable "$s" of type "String" cannot be used for argument "n"',
      ),
      (
        r'query($l: [Int]) { echo(n: $l) }',
        r'Variable "$l" of type "[Int]" cannot be used',
      ),
      (
        r'query($s: String) { name @skip(if: $s) }',
        r'Variable "$s" of type "String" cannot be used for argument "if"',
      ),
    ],
  };
  for (var MapEntry(key: rule, value: requests) in rules.entries) {
    group('$rule:', () {
      for (var (text, message) in requests) {
        test(text, () async {
          var e = await failure(text);
          expect(e.hasData, isFalse);
          expect(e.errors.first.locations, isNotEmpty);
          expect(e.errors.first.message, contains(message));
          expect(received, isNull);
        });
      }
    });
  }

  test('a variable cannot run the resolvers of a mutation', () async {
    for (var type in ['Mutation', 'Mutation!', '[Mutation]']) {
      var value = type.startsWith('[') ? '[{wipe: true}]' : '{wipe: true}';
      var e = await failure('query(\$m: $type = $value) { __typename }');
      expect(e.errors.single.message, contains('not an input type'));
      await failure('query(\$m: $type) { __typename }', {
        'm': {'wipe': true},
      });
    }
    expect(calls, isEmpty);
  });

  test('directives of the schema can be used', () async {
    expect(await run('{ name @cache(seconds: 1) }'), {'name': 'root'});
  });

  test('the error of a custom type is that of its field', () async {
    var e = await failure('{ name echo(fragile: "a") }');
    expect(e.data, {'name': 'root', 'echo': null});
    expect(e.errors.single.path, ['echo']);
  });

  test('introspection lists the directives', () async {
    var result = await run(
      '{ __schema { directives { name args { name type { kind } } } } }',
    );
    var directives = {
      for (var d in result['__schema']['directives'] as List)
        d['name']: d['args'],
    };
    expect(directives.keys, containsAll(['skip', 'include', 'cache']));
    for (var name in ['skip', 'include']) {
      expect(directives[name], [
        {
          'name': 'if',
          'type': {'kind': 'NON_NULL'},
        },
      ]);
    }
  });

  group('null', () {
    test('for a variable is not replaced by a default', () async {
      await run(r'query($s: String) { echo(s: $s) }', {'s': null});
      expect(received, containsPair('s', null));
      await run(r'query($s: String = "x") { echo(s: $s) }', {'s': null});
      expect(received, containsPair('s', null));
    });

    test('for an omitted variable is', () async {
      await run(r'query($s: String) { echo(s: $s) }');
      expect(received, containsPair('s', 'default'));
      await run(r'query($s: String = "x") { echo(s: $s) }');
      expect(received, containsPair('s', 'x'));
      await run(r'query($s: String = null) { echo(s: $s) }');
      expect(received, containsPair('s', null));
    });

    test('is rejected for a non-null variable with a default', () async {
      await failure(r'query($n: Int! = 1) { echo(n: $n) }', {'n': null});
    });
  });

  group('defaults of input objects have those of their fields', () {
    test('as the default of an argument', () async {
      await run('{ echo }');
      expect(received!['outer'], {
        'n': 3,
        'inner': {'a': 1, 'b': 2},
      });
    });

    test('as the default of a field', () async {
      await run('{ echo(outer: {}) }');
      expect(received!['outer'], {
        'inner': {'a': 1, 'b': 2},
      });
    });
  });

  test('whole numbers are Floats', () async {
    var result = await run('{ whole wholes }');
    expect(result, {
      'whole': 10.0,
      'wholes': [1.0, 2.5],
    });
    expect(result['whole'], isA<double>());
  });

  test('infinity is an error of its field', () async {
    var e = await failure('{ name infinite }');
    expect(e.data, {'name': 'root', 'infinite': null});
    expect(e.errors.single.message, contains('cannot represent Infinity'));
  });

  test('a fragment can be on an interface of the query type', () async {
    expect(await run('{ ... on Named { name } }'), {'name': 'root'});
    expect(await run('{ ...F } fragment F on Named { name }'), {
      'name': 'root',
    });
    expect(await run('{ ... on Query { name } }'), {'name': 'root'});
  });

  test('fragments can be on the polymorphicName of the query type', () async {
    var schema = graphQLSchema(
      queryType: objectType(
        'Query',
        description: 'All of it.',
        polymorphicName: 'RootQ',
        fields: [field('a', graphQLString, resolve: (_, _) => 'x')],
      ),
    );
    for (var introspect in [true, false]) {
      var graphQL = GraphQL(schema, introspect: introspect);
      for (var text in [
        '{ ...F } fragment F on RootQ { a }',
        '{ ... on RootQ { a } }',
        '{ ... on Query { a } }',
      ]) {
        expect(await graphQL.parseAndExecute(text), {'a': 'x'}, reason: text);
      }
    }
    expect(
      await GraphQL(schema).parseAndExecute(
        '{ __schema { queryType { name description } types { name } } }',
      ),
      {
        '__schema': allOf(
          containsPair('queryType', {
            'name': 'Query',
            'description': 'All of it.',
          }),
          containsPair(
            'types',
            predicate<Object?>(
              (types) =>
                  (types as List).where((t) => t['name'] == 'Query').length ==
                  1,
              'lists Query once',
            ),
          ),
        ),
      },
    );
  });

  test('fragments can be on a polymorphicName', () async {
    var dog = GraphQLObjectType('Dog', null, polymorphicName: 'dog')
      ..fields.add(field('bark', graphQLString));
    var pet = GraphQLUnionType('Pet', [dog]);
    var pets = GraphQL(
      graphQLSchema(
        queryType: objectType(
          'Query',
          fields: [
            field('dog', dog, resolve: (_, _) => {'bark': 'woof'}),
            field('pet', pet, resolve: (_, _) => {'bark': 'woof'}),
          ],
        ),
      ),
    );
    for (var text in [
      '{ dog { ... on dog { bark } } }',
      '{ dog { ...F } } fragment F on dog { bark }',
      '{ dog { ... { ...F } } } fragment F on dog { ... on dog { bark } }',
    ]) {
      expect(await pets.parseAndExecute(text), {
        'dog': {'bark': 'woof'},
      }, reason: text);
      var ofPet = text.replaceFirst('{ dog', '{ pet');
      expect(await pets.parseAndExecute(ofPet), {
        'pet': {'bark': 'woof'},
      }, reason: ofPet);
    }
  });

  test(
    'a polymorphicName does not apply to other types of its union',
    () async {
      var dog = GraphQLObjectType('Dog', null, polymorphicName: 'D')
        ..fields.add(field('bark', graphQLString));
      var pets = GraphQL(
        graphQLSchema(
          queryType: objectType(
            'Query',
            fields: [
              field(
                'pets',
                listOf<dynamic, dynamic>(GraphQLUnionType('Pet', [dog, cat])),
                resolve: (_, _) => [
                  {'bark': 'woof'},
                  {'meow': 'purr'},
                ],
              ),
            ],
          ),
        ),
      );
      for (var text in [
        '{ pets { ... on D { bark } ... on Cat { meow } } }',
        '{ pets { ...F ... on Cat { meow } } } fragment F on D { bark }',
      ]) {
        expect(await pets.parseAndExecute(text), {
          'pets': [
            {'bark': 'woof'},
            {'meow': 'purr'},
          ],
        }, reason: text);
      }
    },
  );

  test('a bad path of @jsonpath is told to the client', () async {
    var e = await failure(
      r'query($n: Int @jsonpath(path: "a")) { echo(n: $n) }',
    );
    expect(e.errors.single.message, startsWith('Bad JSON path "a"'));
  });

  test('many fragments are checked and run in little time', () async {
    const n = 20000;
    var text = StringBuffer('{');
    for (var i = 0; i < n; i++) {
      text.write(' ...F$i');
    }
    text.write(' }');
    for (var i = 0; i < n; i++) {
      text.write(' fragment F$i on Query { name }');
    }
    var watch = Stopwatch()..start();
    expect(await run('$text'), {'name': 'root'});
    // It took more than 20 seconds when it grew with the square of [n].
    expect(watch.elapsed, lessThan(const Duration(seconds: 10)));
  });

  group('an interface that extends another', () {
    var node = objectType(
      'Node',
      isInterface: true,
      fields: [field('id', graphQLString)],
    );
    var animal = objectType(
      'Animal',
      isInterface: true,
      interfaces: [node],
      fields: [field('id', graphQLString)],
    );
    objectType(
      'Dog',
      interfaces: [animal],
      fields: [field('id', graphQLString), field('bark', graphQLString)],
    );
    var nodes = GraphQL(
      graphQLSchema(
        queryType: objectType(
          'Query',
          fields: [
            field<dynamic, dynamic>(
              'node',
              node,
              resolve: (_, _) => {'id': '1', 'bark': 'woof'},
            ),
          ],
        ),
      ),
    );

    test('is not the type of a value', () async {
      expect(
        await nodes.parseAndExecute(
          '{ node { __typename id ... on Dog { bark } ... on Animal { a: id } '
          '} }',
        ),
        {
          'node': {'__typename': 'Dog', 'id': '1', 'bark': 'woof', 'a': '1'},
        },
      );
    });

    test('is not a possible type in introspection', () async {
      expect(
        await nodes.parseAndExecute(
          '{ __type(name: "Node") { possibleTypes { name } } }',
        ),
        {
          '__type': {
            'possibleTypes': [
              {'name': 'Dog'},
            ],
          },
        },
      );
    });
  });

  test('types of the arguments of directives are known', () async {
    var color = enumTypeFromStrings('Color', ['RED']);
    var graphQL = GraphQL(
      graphQLSchema(
        queryType: objectType(
          'Query',
          fields: [field('a', graphQLString, resolve: (_, _) => 'a')],
        ),
        directiveTypes: [
          GraphQLDirectiveType(
            'paint',
            locations: {DirectiveLocation.field},
            inputFields: [inputField('c', color.nonNullable())],
          ),
        ],
      ),
    );
    expect(
      await graphQL.parseAndExecute(
        r'query($c: Color!) { a @paint(c: $c) __type(name: "Color") { kind } }',
        variableValues: {'c': 'RED'},
      ),
      {
        'a': 'a',
        '__type': {'kind': 'ENUM'},
      },
    );
  });

  test('introspection lists one type of each name', () async {
    var graphQL = GraphQL(
      graphQLSchema(
        queryType: objectType(
          'Query',
          fields: [
            field(
              'a',
              graphQLNonEmptyString,
              inputs: [GraphQLFieldInput('n', graphQLPositiveInt)],
            ),
          ],
        ),
      ),
    );
    var result = await graphQL.parseAndExecute(
      '{ __schema { types { name } } __type(name: "Int") { description } }',
    );
    var names = [for (var t in result['__schema']['types']) t['name']];
    expect(names, hasLength(names.toSet().length));
    expect(names, containsAll(['Int', 'String', 'Query', '__Type']));
    expect(result['__type']['description'], graphQLInt.description);
  });

  test('a scalar of the schema can be named DateTime', () async {
    GraphQL of(GraphQLType<dynamic, dynamic> type) => GraphQL(
      graphQLSchema(
        queryType: objectType(
          'Query',
          fields: [
            field(
              'at',
              graphQLString,
              inputs: [GraphQLFieldInput<dynamic, dynamic>('t', type)],
              resolve: (_, args) => '${args['t']}',
            ),
          ],
        ),
      ),
    );
    const query = r'query($t: DateTime) { at(t: $t) }';
    expect(
      await of(_DateTime()).parseAndExecute(query, variableValues: {'t': '@5'}),
      {'at': 'mine @5'},
    );
    // Without one, it is another name of Date.
    expect(
      await of(graphQLDate).parseAndExecute(
        query,
        variableValues: {'t': '2020-01-02T00:00:00.000Z'},
      ),
      {'at': '2020-01-02 00:00:00.000Z'},
    );
  });

  group('a request that selects too much', () {
    late GraphQLObjectType deep;
    deep = objectType(
      'Deep',
      fields: [field('n', graphQLInt, resolve: (_, _) => 1)],
    );
    deep.fields.add(field('self', deep, resolve: (_, _) => Object()));
    GraphQL of({int? maxFields = 50000}) => GraphQL(
      graphQLSchema(
        queryType: objectType(
          'Query',
          fields: [field('deep', deep, resolve: (_, _) => Object())],
        ),
      ),
      maxFields: maxFields,
    );

    /// Doubles the selected fields with each of [levels].
    String doubling(int levels) => [
      '{ deep { ...F0 } }',
      for (var i = 0; i < levels; i++)
        'fragment F$i on Deep { a: self { ...F${i + 1} } '
            'b: self { ...F${i + 1} } }',
      'fragment F$levels on Deep { n }',
    ].join(' ');

    Matcher fails(String message) => throwsA(
      isA<GraphQLException>().having(
        (e) => e.errors.single.message,
        'message',
        contains(message),
      ),
    );

    test('through fragments, is rejected at once', () async {
      // More levels than an int could count.
      for (var levels in [18, 100]) {
        var watch = Stopwatch()..start();
        await expectLater(
          of().parseAndExecute(doubling(levels)),
          fails('selects more than 50000 fields'),
        );
        expect(watch.elapsed, lessThan(const Duration(seconds: 2)));
      }
      expect(await of().parseAndExecute(doubling(5)), isMap);
    });

    test('has a limit that can be changed', () async {
      // `deep`, `a` and `b`, and `n` in each.
      var query = doubling(1);
      expect(await of(maxFields: 5).parseAndExecute(query), {
        'deep': {
          'a': {'n': 1},
          'b': {'n': 1},
        },
      });
      await expectLater(
        of(maxFields: 4).parseAndExecute(query),
        fails('selects more than 4 fields'),
      );
      expect(await of(maxFields: null).parseAndExecute(doubling(8)), isMap);
    });

    test('counts fields that are merged once', () async {
      const query =
          '{ deep { ...A ...B n } deep { ...A } } '
          'fragment A on Deep { n } fragment B on Deep { ...A n }';
      expect(await of(maxFields: 2).parseAndExecute(query), {
        'deep': {'n': 1},
      });
    });

    test('by nesting the lists of introspection, is rejected', () async {
      const nested = 'fields { type { ofType { fields { name } } } }';
      expect(
        await of().parseAndExecute(
          '{ __type(name: "Deep") { fields { type { ofType { name } } } '
          'interfaces { name } } }',
        ),
        isMap,
      );
      for (var query in [
        '{ __type(name: "Deep") { $nested } }',
        '{ __schema { types { ...T } } } '
            'fragment T on __Type { possibleTypes { ofType { ...U } } } '
            'fragment U on __Type { x: interfaces { name } }',
      ]) {
        await expectLater(
          of().parseAndExecute(query),
          fails('nests a list of introspection'),
        );
      }
    });

    test('of introspection, is rejected', () async {
      String names(int count) =>
          [for (var i = 0; i < count; i++) 'a$i: name'].join(' ');
      expect(
        await of().parseAndExecute(
          '{ __schema { types { fields { ${names(300)} } } } }',
        ),
        isMap,
      );
      for (var query in [
        '{ __schema { types { fields { ${names(600)} } } } }',
        // Together, though each has fewer.
        '{ a: __schema { types { ...N } } b: __schema { types { ...N } } } '
            'fragment N on __Type { ${names(300)} }',
      ]) {
        await expectLater(
          of(maxFields: null).parseAndExecute(query),
          fails('more than 500 fields of introspection'),
        );
      }
      // Others are not limited to that.
      expect(
        await of().parseAndExecute(
          '{ deep { ${[for (var i = 0; i < 600; i++) 'a$i: n'].join(' ')} } }',
        ),
        isMap,
      );
    });

    test('does not include fields of the schema named so', () async {
      late GraphQLObjectType form;
      form = objectType(
        'Form',
        fields: [field('id', graphQLString, resolve: (_, _) => 'f')],
      );
      form.fields.add(
        field('fields', listOf(form), resolve: (_, _) => [Object()]),
      );
      var graphQL = GraphQL(
        graphQLSchema(
          queryType: objectType(
            'Query',
            fields: [field('form', form, resolve: (_, _) => Object())],
          ),
        ),
      );
      expect(
        await graphQL.parseAndExecute(
          '{ form { fields { fields { fields { id } } } } }',
        ),
        isMap,
      );
    });
  });

  group('a Map that fits several types of a union', () {
    var cat = objectType(
      'Cat',
      fields: [field('name', graphQLString), field('lives', graphQLInt)],
    );
    var dog = objectType(
      'Dog',
      fields: [field('name', graphQLString), field('tricks', graphQLInt)],
    );
    Future<Object?> pet(Map<String, Object?> value) => GraphQL(
      graphQLSchema(
        queryType: objectType(
          'Query',
          fields: [
            field(
              'pet',
              GraphQLUnionType('Pet', [cat, dog]),
              resolve: (_, _) => value,
            ),
          ],
        ),
      ),
    ).parseAndExecute('{ pet { __typename ... on Dog { name } } }');

    test('is of the type that its __typename names', () async {
      expect(await pet({'__typename': 'Dog', 'name': 'Rex'}), {
        'pet': {'__typename': 'Dog', 'name': 'Rex'},
      });
      expect(await pet({'__typename': 'Cat', 'name': 'Tom'}), {
        'pet': {'__typename': 'Cat'},
      });
    });

    test('is a clear error without one', () async {
      await expectLater(
        pet({'name': 'Rex'}),
        throwsA(
          isA<GraphQLException>().having(
            (e) => e.errors.single.message,
            'message',
            allOf(contains('fits "Cat" and "Dog"'), contains('__typename')),
          ),
        ),
      );
    });
  });

  test('types that differ only in polymorphicName are kept apart', () async {
    var node = objectType(
      'Node',
      isInterface: true,
      fields: [field('name', graphQLString)],
    );
    for (var name in ['A', 'B']) {
      GraphQLObjectType('Thing', null, polymorphicName: name)
        ..fields.add(field('name', graphQLString))
        ..inheritFrom(node);
    }
    var graphQL = GraphQL(
      graphQLSchema(
        queryType: objectType(
          'Query',
          fields: [
            field(
              'node',
              node,
              resolve: (_, _) => {'__typename': 'B', 'name': 'x'},
            ),
          ],
        ),
      ),
      customTypes: node.possibleTypes,
    );
    expect(
      await graphQL.parseAndExecute(
        '{ node { ... on A { a: name } ... on B { b: name } } }',
      ),
      {
        'node': {'b': 'x'},
      },
    );
  });

  test('a repeated argument with a number too large is an error', () async {
    var input = inputObjectType(
      'In',
      inputFields: [inputField('f', graphQLFloat), inputField('c', graphQLInt)],
    );
    var graphQL = GraphQL(
      graphQLSchema(
        queryType: objectType(
          'Query',
          fields: [
            field(
              'echo',
              graphQLString,
              inputs: [GraphQLFieldInput('i', input)],
              resolve: (_, _) => 'x',
            ),
          ],
        ),
      ),
    );
    Future<Object?> run(String a, String b) => graphQL.parseAndExecute(
      'query (\$c: Int) { echo(i: {f: $a, c: \$c}) echo(i: {f: $b, c: \$c}) }',
    );
    Matcher fails(String message) => throwsA(
      isA<GraphQLException>().having(
        (e) => e.errors.map((e) => e.message),
        'messages',
        contains(contains(message)),
      ),
    );

    for (var number in ['1e999', '-1e999']) {
      await expectLater(
        run(number, number),
        fails('Expected "f" to be finite.'),
      );
    }
    await expectLater(run('1e999', '-1e999'), fails('arguments differ'));
    await expectLater(run('1.5', '2.5'), fails('arguments differ'));
    expect(await run('1.5', '1.50'), {'echo': 'x'});
  });
}

class _Fragile extends GraphQLScalarType<String, String> {
  @override
  String get name => 'Fragile';

  @override
  String get description => 'Fails to convert.';

  @override
  String serialize(String value) => value;

  @override
  String deserialize(String serialized) => throw FormatException('Fragile');

  @override
  ValidationResult<String> validate(String key, input) =>
      ValidationResult.ok('$input');

  @override
  GraphQLType<String, String> coerceToInputObject() => this;
}

class _DateTime extends _Fragile {
  @override
  String get name => 'DateTime';

  @override
  String deserialize(String serialized) => 'mine $serialized';
}
