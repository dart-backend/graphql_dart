# Graphql Server 2

![Pub Version (including pre-releases)](https://img.shields.io/pub/v/graphql_server2?include_prereleases)
[![Null Safety](https://img.shields.io/badge/null-safety-brightgreen)](https://dart.dev/null-safety)
[![Gitter](https://img.shields.io/gitter/room/nwjs/nw.js.svg)](https://gitter.im/angel_dart/discussion)
[![License](https://img.shields.io/github/license/dart-backend/graphql_dart)](https://github.com/dart-backend/graphql_dart/blob/master/packages/graphql_server/LICENSE)

Executes GraphQL queries, mutations and subscriptions against a schema of [`package:graphql_schema2`](https://pub.dev/packages/graphql_schema2), with introspection. It does not depend on any framework, and does not use `dart:mirrors`, so it can be used in any Dart project, including AOT-compiled executables. [Angel3](https://pub.dev/packages/angel3_framework) users might prefer [`package:angel3_graphql`](https://pub.dev/packages/angel3_graphql), the fastest way to build a GraphQL backend in Dart.

## Installation

```yaml
dependencies:
  graphql_schema2: ^9.0.0
  graphql_server2: ^9.1.0
```

## Usage

The `GraphQL` class executes requests against a schema. `parseAndExecute` takes the text of a request and its variables, and returns the data of a query or mutation, or a `Stream` for a subscription. Errors are thrown as a `GraphQLException`, which is JSON-serializable:

```dart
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
          inputs: [GraphQLFieldInput('name', graphQLString.nonNullable())],
          resolve: (_, args) => 'Hello, ${args['name']}!',
        ),
      ],
    ),
  );
  var graphQL = GraphQL(schema);

  try {
    var data = await graphQL.parseAndExecute(
      r'query Greet($name: String!) { greet(name: $name) }',
      variableValues: {'name': 'Dart'},
    );
    print({'data': data}); // {data: {greet: Hello, Dart!}}
  } on GraphQLException catch (e) {
    print(e.toJson()); // {errors: [...]}
  }
}
```

If only some fields fail, the others are still resolved. The exception then has their `data`, where a field that failed is `null` (or its parent, if it is non-null), and `toJson()` gives the whole response, `{errors: [...], data: {...}}`. Each error has the `path` of its field, and an `originalError` and `stackTrace` for your logs if a resolver threw anything but a `GraphQLException`. An invalid request, such as one with an unknown field or argument, is rejected before it runs.

Clients get the message of a `GraphQLException` that a resolver throws. Anything else may hold SQL, file paths or other secrets, so its message is "Internal server error". Log the original:

```dart
} on GraphQLException catch (e) {
  for (var error in e.errors) {
    if (error.originalError != null) {
      log.severe('A resolver failed', error.originalError, error.stackTrace);
    }
  }
  print(e.toJson());
}
```

For the events of a subscription, which are JSON, `GraphQL.errorsOf(event)` gives these errors. During development, `GraphQL(schema, showInternalErrors: true)` gives clients the original messages.

See the [API reference](https://pub.dev/documentation/graphql_server2/latest/graphql_server2/GraphQL/parseAndExecute.html) for more.

HTTP handling, like `graphQLHttp` in `graphql-js`, is not included, as it depends on the framework you use. The `graphQLHttp` of `package:angel3_graphql` is an example: [`graphql_http.dart`](https://github.com/dart-backend/graphql_dart/tree/master/packages/angel_graphql/lib/src/graphql_http.dart)

## Limits

A short request can select millions of fields, through fragments that use each other. So these are rejected before they run:

* a request that selects more than 50,000 fields; set `maxFields` of `GraphQL` for another limit;
* a request nested more than 500 levels deep, with its fragments, or with a variable that is;
* an introspection request that selects more than 500 fields, or nests a list, such as `fields`, within another.

The fields of a list count once, however long the list is, so limit the length of lists in your resolvers.

## Resolving fields

A field's `resolve` callback gets its parent value and its arguments. If the parent is a `Map` with the field's name as a key, the field is that value, and the callback is not called. A field without a callback is `null` if the `Map` does not have it. For other parents, such as model objects:

* give the fields resolvers, or generate types whose fields have them with [`package:graphql_generator2`](https://pub.dev/packages/graphql_generator2); or
* pass a `defaultFieldResolver` to `GraphQL`, which resolves the fields that have no resolver.

A field that can be resolved neither way is an error that names the field, rather than `null`.

For a union or interface, return a model object whose type has an `isTypeOf`, or a `Map` with the fields of only one of the types. A `Map` can also name its type: `{'__typename': 'Dog', 'name': 'Rex'}`.

Values are converted to their GraphQL type when they are output: a `DateTime`, or an ISO 8601 string such as those a `MapService` stores, for a `Date`; a Dart enum value for an enum; an integer for an `ID`. Arguments and variables are validated against their types, and an `Int` is accepted where a `Float` is expected, an integer for an `ID`, and a single value for a list.

## Subscriptions

A subscription's resolver returns a `Stream`. How events are sent to clients is not part of the GraphQL specification, so it is up to you.

In a schema like this:

```graphql
type Subscription {
  onTodo: TodoAdded!
}

type TodoAdded {
  id: ID!
  text: String!
  isComplete: Boolean
}
```

the resolver of `onTodo` returns a stream of `Map`s, each *with an `onTodo` key*:

```dart
field(
  'onTodo',
  todoAddedType,
  resolve: (_, _) => someStreamOfTodos().map((todo) => {'onTodo': todo}),
);
```

`package:graphql_server2` implements both WebSocket protocols for GraphQL. They are built on `package:stream_channel`, so they can run over any two-way transport: WebSockets, TCP sockets, isolates or others.

* **`graphql-transport-ws`** (`package:graphql_server2/graphql_transport_ws.dart`), the protocol of the [`graphql-ws`](https://github.com/enisdenjo/graphql-ws) library, which current clients use, such as Apollo Client 3, urql and GraphiQL 2. Its WebSocket subprotocol is `graphql-transport-ws`.
* **`subscriptions-transport-ws`** (`package:graphql_server2/subscriptions_transport_ws.dart`), Apollo's older protocol, for older clients. Its WebSocket subprotocol is `graphql-ws`. **NOTE: Apollo's specification of it is out of date with what its client expects. See <https://github.com/apollographql/subscriptions-transport-ws/issues/551>.**

For `graphql-transport-ws`, extend `TransportWSServer`, give it the connection's text messages and a way to close it with a close code, and run each operation in `onSubscribe`:

```dart
class MyServer extends TransportWSServer {
  final GraphQL graphQL;

  MyServer(super.channel, this.graphQL, {required super.close});

  @override
  Future<Object?> onSubscribe(
    String id,
    String query, {
    Map<String, dynamic>? variables,
    String? operationName,
    Map<String, dynamic>? extensions,
  }) => graphQL.parseAndExecute(
    query,
    variableValues: variables ?? const {},
    operationName: operationName,
  );
}

// With a `WebSocketChannel` of `package:web_socket_channel`:
// MyServer(textChannel(webSocket), graphQL, close: webSocket.sink.close);
```

Use `textChannel` rather than `webSocket.cast<String>()`, which would keep the server from closing the connection.

The server acknowledges connections (override `onConnect` to authenticate them), answers pings, stops an operation when the client completes it or the connection ends, and closes the connection with the protocol's close codes when it is broken, such as an operation before the connection is acknowledged.

For the older protocol, extend the `Server` class in the same way, and give it a `connectionInitWaitTimeout` to close connections that send nothing. This is how `graphQLWS` in `package:angel3_graphql` serves one WebSocket with it:

```dart
var channel = IOWebSocketChannel(socket);
var client = stw.RemoteClient(textChannel(channel));
var server = _GraphQLWSServer(client, graphQL, req, res, keepAliveInterval);
await server.done;
```

See its source: [`graphql_ws.dart`](https://github.com/dart-backend/graphql_dart/tree/master/packages/angel_graphql/lib/src/graphql_ws.dart)

## Introspection

Clients can query the schema itself through introspection, which the `GraphQL` class handles; pass `introspect: false` to turn it off. To reflect a schema yourself, call `reflectSchema` of `package:graphql_server2/introspection.dart`: [API reference](https://pub.dev/documentation/graphql_server2/latest/introspection/reflectSchema.html)

## Upgrading

**To 9.1.0:** requests are validated before they run, a field that fails leaves the `data` of the others, and clients no longer get the message of what a resolver throws, unless it is a `GraphQLException`. If you use `graphql_generator2`, run it again, as resolvers it generated before fail for some `Map`s.

**From 8.x:** `package:graphql_server2/mirrors.dart`, with `convertDartType` and `mirrorsFieldResolver`, is removed. Generate types with `package:graphql_generator2`, or define them with the helpers of `package:graphql_schema2`.

See the [change log](https://pub.dev/packages/graphql_server2/changelog) for all the changes.
