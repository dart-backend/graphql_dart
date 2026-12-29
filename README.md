# GraphQL for Dart

[![Logo](./img/angel3_logo.png)](https://github.com/dart-backend/graphql_dart)

![Pub Version (including pre-releases)](https://img.shields.io/pub/v/angel3_graphql?include_prereleases)
[![Null Safety](https://img.shields.io/badge/null-safety-brightgreen)](https://dart.dev/null-safety)
[![Gitter](https://img.shields.io/gitter/room/nwjs/nw.js.svg)](https://gitter.im/angel_dart/discussion)
[![License](https://img.shields.io/github/license/dart-backend/graphql_dart)](https://github.com/dart-backend/graphql_dart/blob/master/LICENSE)
[![melos](https://img.shields.io/badge/maintained%20with-melos-f700ff.svg?style=flat-square)](https://github.com/invertase/melos)

An implementation of the [GraphQL specification](https://spec.graphql.org/June2018/) in Dart: a parser, a type system, an execution engine with subscriptions over WebSockets, a code generator, a DataLoader, and an integration with the [Angel3](https://github.com/dart-backend/angel) framework. It does not use `dart:mirrors`, so servers can be compiled ahead of time with `dart compile exe`.

The goal of this project is to provide an alternative to REST APIs for server-side development in Dart, with GraphQL and virtually any database.

## Packages

This monorepo holds several packages, each with its own documentation and examples:

| Package | Version | Description |
|---|---|---|
| [`graphql_parser2`](packages/graphql_parser) | 9.0.0 | A recursive descent parser of the GraphQL language. |
| [`graphql_schema2`](packages/graphql_schema) | 9.0.0 | GraphQL's type system: scalars, objects, interfaces, unions, enums, input objects, and custom scalars. |
| [`graphql_server2`](packages/graphql_server) | 9.1.0 | Executes queries, mutations and subscriptions, with introspection. Serves subscriptions over WebSockets with both the `graphql-transport-ws` protocol of current clients and Apollo's older `subscriptions-transport-ws`. Depends on no framework. |
| [`graphql_generator2`](packages/graphql_generator) | 9.0.0 | Generates `graphql_schema2` types, with resolvers, from Dart classes and `angel3_serialize` models. |
| [`graphql_data_loader2`](packages/graphql_data_loader) | 9.0.0 | Batches and caches lookups: a Dart port of [`graphql/dataloader`](https://github.com/graphql/dataloader). |
| [`angel3_graphql`](packages/angel_graphql) | 10.1.0 | Serves GraphQL with Angel3 over HTTP (including file uploads) and WebSockets, with GraphiQL, and resolvers backed by Angel services. |

## Quick start

With Angel3, mount `graphQLHttp` for queries and mutations, `graphQLWS` for subscriptions, and `graphiQL` to explore the API:

```dart
import 'package:angel3_framework/angel3_framework.dart';
import 'package:angel3_framework/http.dart';
import 'package:angel3_graphql/angel3_graphql.dart';
import 'package:graphql_schema2/graphql_schema2.dart';
import 'package:graphql_server2/graphql_server2.dart';

void main() async {
  var schema = graphQLSchema(
    queryType: objectType(
      'Query',
      fields: [
        field(
          'greet',
          graphQLString,
          inputs: [GraphQLFieldInput('name', graphQLString)],
          resolve: (_, args) => 'Hello, ${args['name'] ?? 'world'}!',
        ),
      ],
    ),
  );
  var graphQL = GraphQL(schema);

  var app = Angel();
  app.all('/graphql', graphQLHttp(graphQL));
  app.get('/subscriptions', graphQLWS(graphQL));
  app.get('/graphiql', graphiQL(subscriptionsEndpoint: '/subscriptions'));

  var server = await AngelHttp(app).startServer('127.0.0.1', 3000);
  print('GraphiQL at http://${server.address.address}:${server.port}/graphiql');
}
```

Without Angel3, `graphql_server2`'s `GraphQL.parseAndExecute` runs a request in any Dart program; see its [README](packages/graphql_server/README.md). To generate types from your models rather than define them by hand, see [`graphql_generator2`](packages/graphql_generator/README.md).

## Upgrading

The latest versions, listed [above](#packages), have breaking changes. Upgrade the packages together, then:

1. **Run `graphql_generator2` again.** Types it generated before fail for some `Map`s, and do not have the new `isTypeOf`.
2. **Check your clients' requests.** They are validated before they run, so an unknown field or argument, for example, is an error, where it was ignored. Mutations cannot be sent by GET.
3. **Check how clients read errors.** A field that fails leaves the `data` of the others, a malformed HTTP request has status 400, and clients get "Internal server error" for what a resolver throws, unless it is a `GraphQLException` or `AngelHttpException`.
4. **Check large integers and lists.** An `Int` has 32 bits, and a list can have `null` items unless their type is non-null.
5. **With `angel3_graphql`,** add a `GraphQL-Require-Preflight` header to file uploads, and list the origins of web clients on another host in the `allowedOrigins` of `graphQLWS`.

If you upgrade from `graphql_server2` 8.x or `angel3_graphql` 9.x, also replace `convertDartType` and the other `dart:mirrors` helpers, which are removed, with `graphql_generator2`.

Each package's change log lists its changes, the breaking ones first.

## Development

1. Fork the `graphql_dart` repository, clone your fork, and create a branch:

   ```bash
   git clone https://github.com/<your_account>/graphql_dart.git
   cd graphql_dart
   git checkout -b feature/<your_branch_name>
   ```

2. Install [Dart](https://dart.dev/get-dart) 3.14 or later.

3. Get the dependencies at the root: the repository is a [pub workspace](https://dart.dev/tools/pub/workspaces), so this resolves every package together.

   ```bash
   dart pub get
   ```

   [Melos](https://pub.dev/packages/melos) runs a command in every package, for example `melos exec -- "dart test"`; install it with `dart pub global activate melos`.

4. Make your changes. After changing `graphql_generator2`, regenerate its example with `dart run build_runner build --delete-conflicting-outputs` in `packages/graphql_generator`.

5. In each package you changed, check formatting, analyze, and run the tests:

   ```bash
   dart format --output=none --set-exit-if-changed .
   dart analyze
   dart test
   ```

   CI runs these for every package.

Pull requests target the `master` branch.

## Donation & Support

If you like this project and are interested in supporting its development, you can make a donation via [PayPal](https://paypal.me/dukefirehawk?country.x=MY&locale.x=en_US).
