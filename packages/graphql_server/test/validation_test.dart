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
