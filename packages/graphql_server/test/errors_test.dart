import 'package:graphql_schema2/graphql_schema2.dart';
import 'package:graphql_server2/graphql_server2.dart';
import 'package:test/test.dart';

/// The query of `getIntrospectionQuery()` of graphql-js, with its options on.
const _introspectionQuery = '''
query IntrospectionQuery {
  __schema {
    description
    queryType { name kind }
    mutationType { name kind }
    subscriptionType { name kind }
    types { ...FullType }
    directives {
      name description isRepeatable locations
      args(includeDeprecated: true) { ...InputValue }
    }
  }
}
fragment FullType on __Type {
  kind name description specifiedByURL isOneOf
  fields(includeDeprecated: true) {
    name description
    args(includeDeprecated: true) { ...InputValue }
    type { ...TypeRef }
    isDeprecated deprecationReason
  }
  inputFields(includeDeprecated: true) { ...InputValue }
  interfaces { ...TypeRef }
  enumValues(includeDeprecated: true) {
    name description isDeprecated deprecationReason
  }
  possibleTypes { ...TypeRef }
}
fragment InputValue on __InputValue {
  name description type { ...TypeRef } defaultValue
  isDeprecated deprecationReason
}
fragment TypeRef on __Type {
  kind name ofType { kind name ofType { kind name ofType { kind name } } }
}
''';

void main() {
  var calls = <String>[];
  setUp(calls.clear);

  Never boom() => throw StateError('boom');

  var user = objectType(
    'User',
    fields: [
      field('name', graphQLString),
      field('role', graphQLString.nonNullable()),
    ],
  );
  var cat = objectType('Cat', fields: [field('meow', graphQLString)]);
  var named = objectType(
    'Named',
    isInterface: true,
    fields: [field('name', graphQLString)],
  );
  objectType(
    'Dog',
    interfaces: [named],
    fields: [field('name', graphQLString), field('bark', graphQLString)],
  );

  var graphQL = GraphQL(
    graphQLSchema(
      queryType: objectType(
        'Query',
        fields: [
          field(
            'ok',
            graphQLString,
            resolve: (_, _) {
              calls.add('ok');
              return 'ok';
            },
          ),
          field('fails', graphQLString, resolve: (_, _) => boom()),
          field(
            'required',
            graphQLString.nonNullable(),
            resolve: (_, _) => boom(),
          ),
          field(
            'custom',
            graphQLString,
            resolve: (_, _) => throw GraphQLException.fromMessage('Custom'),
          ),
          field(
            'users',
            listOf<dynamic, dynamic>(user),
            resolve: (_, _) => [
              {'name': 'a', 'role': 'x'},
              {'name': 'b', 'role': null},
            ],
          ),
          field(
            'strict',
            listOf<dynamic, dynamic>(user.nonNullable()),
            resolve: (_, _) => [
              {'name': 'a', 'role': 'x'},
              {'name': 'b', 'role': null},
            ],
          ),
          field('pet', GraphQLUnionType('Pet', [cat])),
          field('named', named),
        ],
      ),
      mutationType: objectType(
        'Mutation',
        fields: [
          for (var name in ['one', 'two'])
            field(
              name,
              graphQLString,
              inputs: [GraphQLFieldInput('fail', graphQLBoolean)],
              resolve: (_, args) {
                calls.add(name);
                return args['fail'] == true ? boom() : name;
              },
            ),
        ],
      ),
      subscriptionType: objectType(
        'Subscription',
        fields: [
          field(
            'user',
            user,
            resolve: (_, _) => Stream.fromIterable([
              {
                'user': {'name': 'a', 'role': null},
              },
              {
                'user': {'name': 'b', 'role': 'x'},
              },
            ]),
          ),
        ],
      ),
    ),
  );

  Future<GraphQLException> failure(String text) async {
    try {
      var result = await graphQL.parseAndExecute(text);
      fail('Succeeded with $result');
    } on GraphQLException catch (e) {
      return e;
    }
  }

  group('a request is rejected, without running, for', () {
    for (var (text, message, line, column) in [
      ('{ ok nope }', 'Cannot query field "nope" on type "Query".', 1, 6),
      ('{\n  x: nope\n}', 'Cannot query field "nope" on type "Query".', 2, 3),
      (
        '{ ok users { nmae } }',
        'Cannot query field "nmae" on type "User".',
        1,
        14,
      ),
      (
        '{ ok ...F } fragment F on Query { nope }',
        'Cannot query field "nope" on type "Query".',
        1,
        35,
      ),
      (
        '{ ok pet { ... on Cat { bark } } }',
        'Cannot query field "bark" on type "Cat".',
        1,
        25,
      ),
      (
        '{ ok pet { meow } }',
        'Cannot query field "meow" on type "Pet".',
        1,
        12,
      ),
      (
        '{ ok named { bark } }',
        'Cannot query field "bark" on type "Named".',
        1,
        14,
      ),
      ('{ ok ...Nope }', 'Unknown fragment "Nope".', 1, 6),
      ('{ ok ... on Nope { a } }', 'Unknown type "Nope".', 1, 13),
      (
        '{ ok { a } }',
        'Field "ok" cannot have a selection, since type "String" has no '
            'fields.',
        1,
        3,
      ),
    ]) {
      test(text.replaceAll('\n', ' '), () async {
        var e = await failure(text);
        var json = e.toJson();
        expect(json.keys, ['errors']);
        expect(json['errors'], [
          {
            'message': message,
            'locations': [
              {'line': line, 'column': column},
            ],
          },
        ]);
        expect(calls, isEmpty);
      });
    }

    test('several fields at once', () async {
      expect((await failure('{ a b }')).errors, hasLength(2));
    });
  });

  test('fields of interfaces, unions and __typename are known', () async {
    expect(
      await graphQL.parseAndExecute(
        '{ __typename pet { __typename ... on Cat { meow } } '
        'named { name ... on Dog { bark } } }',
      ),
      {'__typename': 'Query', 'pet': null, 'named': null},
    );
  });

  test('the introspection query of graphql-js runs', () async {
    var result = await graphQL.parseAndExecute(_introspectionQuery);
    expect(
      (result['__schema']['types'] as List).map((t) => t['name']),
      containsAll(['User', 'Dog', '__Type']),
    );
  });

  test('a syntax error is located from 1', () async {
    GraphQLException? error;
    try {
      await graphQL.parseAndExecute('{ user { } }');
    } on GraphQLException catch (e) {
      error = e;
    }
    expect(error!.errors.single.locations.single.toJson(), {
      'line': 1,
      'column': 8,
    });
  });

  group('a field that fails', () {
    test('is null, with the other fields', () async {
      var e = await failure('{ ok f: fails after: ok }');
      expect(e.toJson(), {
        'errors': [
          {
            'message': 'Bad state: boom',
            'locations': [
              {'line': 1, 'column': 6},
            ],
            'path': ['f'],
          },
        ],
        'data': {'ok': 'ok', 'f': null, 'after': 'ok'},
      });
      expect(e.errors.single.originalError, isA<StateError>());
      expect(e.errors.single.stackTrace, isNotNull);
    });

    test('keeps the message of a GraphQLException', () async {
      var e = await failure('{ custom }');
      expect(e.errors.single.message, 'Custom');
      expect(e.errors.single.path, ['custom']);
      expect(e.errors.single.originalError, isNull);
    });

    test('makes its parent null if it is non-null', () async {
      var e = await failure('{ ok users { name role } }');
      expect(e.data, {
        'ok': 'ok',
        'users': [
          {'name': 'a', 'role': 'x'},
          null,
        ],
      });
      expect(e.errors.single.path, ['users', 1, 'role']);
    });

    test('makes a list of non-null items null', () async {
      var e = await failure('{ ok strict { role } }');
      expect(e.data, {'ok': 'ok', 'strict': null});
      expect(e.errors.single.path, ['strict', 1, 'role']);
    });

    test('makes the data null if all are non-null', () async {
      var e = await failure('{ ok required }');
      expect(e.toJson(), containsPair('data', null));
      expect(e.errors.single.path, ['required']);
    });

    test('does not stop the mutations after it', () async {
      var e = await failure('mutation { one(fail: true) two }');
      expect(e.data, {'one': null, 'two': 'two'});
      expect(calls, ['one', 'two']);
    });

    test('gives the event of a subscription both', () async {
      var stream = await graphQL.parseAndExecute(
        'subscription { user { name role } }',
      ) as Stream;
      expect(await stream.toList(), [
        {
          'data': {'user': null},
          'errors': [
            containsPair('path', ['user', 'role']),
          ],
        },
        {
          'data': {
            'user': {'name': 'b', 'role': 'x'},
          },
        },
      ]);
    });
  });
}
