import 'package:graphql_schema2/graphql_schema2.dart';
import 'package:graphql_server2/graphql_server2.dart';
import 'package:test/test.dart';

void main() {
  var graphql = GraphQL(
    graphQLSchema(
      queryType: objectType(
        'Query',
        fields: [
          field('a', graphQLString, resolve: (_, _) => 'a'),
          field('b', graphQLString, resolve: (_, _) => 'b'),
        ],
      ),
    ),
  );

  test('inline fragment without a type condition', () async {
    expect(await graphql.parseAndExecute('{ a ... { b } }'), {
      'a': 'a',
      'b': 'b',
    });
  });

  test('@include and @skip on inline fragments', () async {
    expect(
      await graphql.parseAndExecute(
        r'query($on: Boolean) { a ... @include(if: $on) { b } }',
        variableValues: {'on': false},
      ),
      {'a': 'a'},
    );
    expect(await graphql.parseAndExecute('{ a ... @skip(if: false) { b } }'), {
      'a': 'a',
      'b': 'b',
    });
  });

  test('@jsonpath fills a variable from an earlier field', () async {
    var user = objectType('User', fields: [field('id', graphQLString)]);
    var graphQL = GraphQL(
      graphQLSchema(
        queryType: objectType(
          'Query',
          fields: [
            field('me', user, resolve: (_, _) => {'id': 'u1'}),
            field(
              'greet',
              graphQLString,
              inputs: [GraphQLFieldInput('id', graphQLString)],
              resolve: (_, args) => 'hi ${args['id']}',
            ),
          ],
        ),
      ),
    );
    expect(
      await graphQL.parseAndExecute(
        r'query($id: String @jsonpath(path: "$.me.id")) '
        r'{ me { id } greet(id: $id) }',
      ),
      {
        'me': {'id': 'u1'},
        'greet': 'hi u1',
      },
    );
  });

  group('@jsonpath', () {
    var event = objectType(
      'Event',
      fields: [
        field('id', graphQLString, resolve: (e, _) => e as String),
        field(
          'echo',
          graphQLString,
          inputs: [GraphQLFieldInput('s', graphQLString)],
          resolve: (_, args) => '${args['s']}',
        ),
      ],
    );
    var graphQL = GraphQL(
      graphQLSchema(
        queryType: objectType(
          'Query',
          fields: [
            field<dynamic, dynamic>('none', event, resolve: (_, _) => null),
            field<dynamic, dynamic>(
              'list',
              listOf<dynamic, dynamic>(event),
              resolve: (_, _) => ['a'],
            ),
            field(
              'echo',
              graphQLString,
              inputs: [GraphQLFieldInput('s', graphQLString)],
              resolve: (_, args) => '${args['s']}',
            ),
          ],
        ),
        subscriptionType: objectType(
          'Subscription',
          fields: [
            field<dynamic, dynamic>(
              'event',
              event,
              resolve: (_, _) => Stream.fromIterable([
                {'event': 'a'},
                {'event': 'b'},
              ]),
            ),
          ],
        ),
      ),
    );

    test('is read anew for each event of a subscription', () async {
      var stream = await graphQL.parseAndExecute(
        r'subscription($id: String @jsonpath(path: "$.event.id")) '
        r'{ event { id echo(s: $id) } }',
      ) as Stream;
      expect(await stream.toList(), [
        for (var id in ['a', 'b'])
          {
            'data': {
              'event': {'id': id, 'echo': id},
            },
          },
      ]);
    });

    test('gives the default if its path ends early', () async {
      for (var name in ['none', 'list']) {
        var result = await graphQL.parseAndExecute(
          'query(\$s: String = "default" @jsonpath(path: "\$.$name.id")) '
          '{ $name { id } echo(s: \$s) }',
        );
        expect(result['echo'], 'default', reason: name);
      }
      var result = await graphQL.parseAndExecute(
        r'query($s: String @jsonpath(path: "$.none.id")) '
        r'{ none { id } echo(s: $s) }',
      );
      expect(result['echo'], 'null');
    });

    test('is an error if it was not read before', () async {
      await expectLater(
        graphQL.parseAndExecute(
          r'query($s: String @jsonpath(path: "$.none.id")) { echo(s: $s) }',
        ),
        throwsA(
          isA<GraphQLException>().having(
            (e) => e.errors.single.message,
            'message',
            startsWith(r'Variable "$s" has no value yet'),
          ),
        ),
      );
    });
  });
}
