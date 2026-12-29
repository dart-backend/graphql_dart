import 'package:angel3_framework/angel3_framework.dart';
import 'package:angel3_graphql/angel3_graphql.dart';
import 'package:test/test.dart';

void main() {
  test('a custom idField is the id, and not part of the query', () async {
    Object? id, query;
    var service = AnonymousService<dynamic, String>(
      read: (i, [params]) {
        id = i;
        query = params?['query'];
        return 'found';
      },
    );
    var resolve = resolveViaServiceRead<String, String>(
      service,
      idField: 'todoId',
    );
    expect(await resolve(null, {'todoId': '1', 'lang': 'en'}), 'found');
    expect(id, '1');
    expect(query, {'lang': 'en'});
  });

  test('arguments that are not used otherwise are the query', () async {
    var queries = <Object?>[];
    var service = AnonymousService<dynamic, String>(
      index: ([params]) {
        queries.add(params?['query']);
        return ['found'];
      },
      create: (data, [params]) {
        queries.add(params?['query']);
        return data;
      },
    );
    var arguments = {'id': '1', 'data': 'x'};
    await resolveViaServiceIndex<String, String>(service)(null, {...arguments});
    await resolveViaServiceFindOne<String, String>(service)(null, {
      ...arguments,
    });
    expect(
      await resolveViaServiceCreate<String, String>(service)(null, {
        ...arguments,
      }),
      'x',
    );
    expect(queries, [
      arguments,
      arguments,
      {'id': '1'},
    ]);
  });
}
