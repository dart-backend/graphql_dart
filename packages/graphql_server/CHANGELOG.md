# Change Log

## 9.1.0

### Breaking changes in 9.1.0

* **Breaking:** A request that selects an unknown field, or uses an unknown fragment, type or variable, is rejected before it runs, where the field was left out.
* **Breaking:** So is one with an unknown or misplaced directive, an unknown, repeated, missing or invalid argument, or an object field without a selection, as in `{ user }`.
* **Breaking:** A variable given as `null` is `null`, where it took the default of the variable or argument. Omit it to get the default.
* **Breaking:** Different fields, or one field with different arguments, cannot share a response key, as in `{ create(n: 1) create(n: 2) }`. Give them aliases.
* **Breaking:** A field that fails is `null`, or its nearest nullable parent is, and the other fields are still resolved, also the later ones of a mutation. `parseAndExecute` still throws a `GraphQLException`, which now has their `data`.
* **Breaking:** What a resolver throws is the `originalError` of a `GraphQLException`'s error, instead of being thrown as it is.
* **Breaking:** Its message is "Internal server error", as the original may hold secrets such as SQL or file paths. Throw a `GraphQLException` for messages to clients, or set the new `showInternalErrors` of `GraphQL` during development.
* **Breaking:** An `Int` of more than 32 bits is an error, with `graphql_schema2` 9.0.0.
* **Breaking:** A request that selects more than 50,000 fields, counting those of a fragment each time it is used, is rejected. Set the new `maxFields` of `GraphQL` for another limit.
* **Breaking:** So is an introspection request that nests a list such as `fields` or `interfaces` within another, or selects more than 500 fields. Those of tools such as GraphiQL do not.
* **Breaking:** So is one nested more than 500 levels deep, with its fragments, and a variable whose value is.
* **Breaking:** A list argument can have `null` items unless their type is non-null, where only variables could have them. Its resolver then gets a `List<int?>` for `listOf(graphQLInt)`.
* **Breaking:** The resolver of a field is called if its parent is a `Map` without that key, where the field was `null`. **Run `graphql_generator2` 9.0.0 again**, as resolvers it generated before fail for a `Map`.
* **Breaking:** `__typename` is an error for a `Map` that fits several types of an interface, where it was the name of the interface. Give the `Map` a `__typename`.
* **Breaking:** `visitedFragments` of `GraphQL.collectFields` is a `Set`, for subclasses that override it.
* **Breaking:** The locations of errors count from 1, instead of 0.

### New in 9.1.0

* Requires Dart 3.14 or later, and `graphql_parser2` and `graphql_schema2` 9.0.0.
* The whole public API is documented.
* Errors have the `path` of the field that failed.
* Introspection has the newer fields that tools ask for, such as `specifiedByURL` and `isRepeatable`, and lists `@skip`, `@include` and `@jsonpath`.
* `GraphQL.errorsOf` gives the errors of a subscription's event with their `originalError`, for logging.
* `textChannel` gives the text messages of a WebSocket to a `TransportWSServer` or `RemoteClient`. Use it instead of `webSocket.cast<String>()`, which kept the server from closing the connection.

### Fixes in 9.1.0

* **Security:** A variable of an object type, as in `query ($m: Mutation = {wipe: true})`, is rejected, where it ran the resolvers of that type, even of mutations in a query.
* **Security:** A request of 1 KB, whose fragments or introspection fields multiply, can no longer block the server for minutes, with the limits above.
* **Security:** `textChannel` drops a message sent as the server closes the WebSocket, where it threw an uncaught error, which a client could use to end the server.
* **Security:** With the older WebSocket protocol, a connection that `onConnect` rejects is closed. The new `connectionInitWaitTimeout` of its `Server` closes one that sends no `connection_init`.
* **Security:** A request with thousands of fragments no longer blocks the server for seconds.
* **Security:** Errors no longer quote a value that a resolver returned and does not fit its type.
* **Security:** A request can no longer read `globalVariables` as variables, such as `$__requestctx`. Resolvers still find them among their arguments.
* **Subscriptions:** Cancelling a subscription's stream completes once the resolvers of its current event have finished.
* **Subscriptions:** The resolver of a subscription finds `globalVariables`, such as `__requestctx`, among its arguments, as other resolvers do.
* **Variables:** A variable of another type than its argument is rejected, such as an `Int` for a `String`, or an `Int` for a `Float`. `ID` and `String` stay interchangeable.
* **Variables:** Limits such as those of `graphQLPositiveInt` also apply to variables.
* **Variables:** Default values and values read by `@jsonpath` are validated and converted, as given ones are.
* **Execution:** A field selected more than once, as in `{ me { id } me { name } }`, is resolved once, where its resolver ran once per selection, repeating mutations.
* **Lists:** Several invalid items in a list are one failed request, where the errors after the first were uncaught, and could end the server.
* **Security:** An invalid `graphql-transport-ws` message with a long type or id closes its connection, where it threw an uncaught error and left it open.
* **Security:** A fragment that spreads itself, directly or through others, is rejected, where it could overflow the stack or never end.
* **WebSockets:** A result that cannot be written as JSON is an error of its operation, where it was uncaught and the client got no answer.
* **WebSockets:** With the older protocol, a `start` sent while `onConnect` still runs is served after it, instead of dropped.
* **WebSockets:** With the older protocol, messages after `connection_terminate` no longer throw, and a field named `data` keeps its name.
* **Fragments:** A fragment can be on an interface of the query type, and on a `polymorphicName` wherever its type is, also that of the query type.
* **Fragments:** `... on Dog` no longer applies to another type that has all of Dog's fields.
* **Unions and interfaces:** Resolvers can return model objects, told apart by the new `isTypeOf` of `graphql_schema2` 9.0.0.
* **Variables:** Enum and `Date` variables work within an input object or list, as in `{color: $c}`.
* **Input objects:** A field given as a variable that was omitted, as in `{n: $n}`, takes its default. Defaults that are input objects have the defaults of their own fields.
* **Arguments:** An `ID` accepts an integer, and a list a single value, with `graphql_schema2` 9.0.0.
* **Arguments:** A number too large for a `Float`, such as `1e999`, is an error of the request also in a repeated field, where it was an internal error.
* **Arguments:** A literal `null` is accepted for a nullable argument.
* **Variables:** A `null` item is rejected for a variable of a type such as `[Int!]`.
* **`@jsonpath`:** A variable is read anew for each event of a subscription, where it kept the value of the first.
* **`@jsonpath`:** A variable takes its default if its path ends at a `null` or a list.
* **`@jsonpath`:** A variable whose path ends at a `null` no longer takes the value of another field.
* **`@jsonpath`:** `@skip` and `@include` are errors if their variable has no value, where they were ignored.
* **`@jsonpath`:** A path can go through a non-null object field.
* **Unions and interfaces:** A `Map` can lack a non-null field that has a resolver, and its lists can have `null` items, as for an object type.
* **Unions and interfaces:** A `Map` can hold model objects, and other `Map`s with a `__typename`.
* **Unions and interfaces:** A `Map` that fits several types of a union can name its type as `__typename`. Without it, the error says so.
* **Variables:** A list given as a variable has the Dart type of its argument, such as `List<String>`, as a literal has.
* **Unions and interfaces:** A `Map` returned for an interface is never taken for an interface that extends it.
* **Variables:** A scalar of the schema named `DateTime` is used for variables too, instead of the built-in `Date`.
* **Directives:** Types that only the arguments of directives use are known, as variables and in introspection.
* **Introspection:** Each type is listed once, also with types such as `graphQLPositiveInt`, and the possible types of an interface are only object types.
* **Introspection:** Default values are GraphQL literals, such as `"text"` with its quotes, which clients can parse.
* **Introspection:** `__type` is `null` for an unknown name, instead of an error.

## 9.0.0

### Breaking changes in 9.0.0

* **Breaking:** `package:graphql_server2/mirrors.dart` is removed, with `convertDartType`, `mirrorsFieldResolver` and the other `dart:mirrors` helpers. Use `graphql_generator2` or the `graphql_schema2` helpers.
* **Breaking:** A field without a resolver, on a parent that is not a `Map`, is an error instead of `null`. Pass a `defaultFieldResolver` to resolve such fields.
* **Breaking:** No longer depends on `angel3_serialize`, `meta` or `tuple`.

To replace `mirrorsFieldResolver`, read the fields from `toJson()`, for example:

```dart
var graphQL = GraphQL(
  schema,
  defaultFieldResolver: <T>(T obj, String? name, Map<String, dynamic> _) =>
      (obj as dynamic).toJson()[name] as T,
);
```

### New in 9.0.0

* `package:graphql_server2/graphql_transport_ws.dart` serves the `graphql-transport-ws` protocol of current clients, such as Apollo Client 3 and urql. Extend `TransportWSServer`.

### Fixes in 9.0.0

* **Operations:** A document of several operations, run without an operation name, has an accurate error message.
* **Types:** A custom scalar can be the type of a variable, and is listed by introspection.
* **Subscriptions:** Cancelling a subscription stops its source at once, and a failed event's `errors` are a flat list.
* **subscriptions_transport_ws:** `RemoteClient` works over text channels such as WebSockets, and leaves out invalid messages.
* **subscriptions_transport_ws:** `stop`, `connection_terminate` and the end of the connection cancel operations, and `done` completes.
* **subscriptions_transport_ws:** Invalid `start` messages and failed operations are reported to the client, instead of throwing.
* **Scalars:** A value already in its serialized form, such as an ISO 8601 string for a `Date`, is accepted.
* **Arguments:** An `Int` given for a `Float`, also in lists and input objects, is converted instead of throwing.

## 8.0.0

### Breaking changes in 8.0.0

* **Breaking:** Requires `graphql_parser2` and `graphql_schema2` 8.0.0.
* **Breaking:** Wrongly typed variables are reported as GraphQL errors.
* **Breaking:** An argument given as a variable takes the variable's value, without being validated again.
* **Breaking:** An omitted or `null` variable for an argument with a default value takes that default.

### Fixes in 8.0.0

* **Unions:** Fields of a union type can be completed, instead of throwing a `TypeError`.
* **Variables:** Enum variables are accepted, and `null` for a non-null argument is an error naming the argument.
* **Directives:** `@skip` and `@include` apply to fragments, and find `if` among several arguments.
* **Fragments:** An inline fragment without a type condition applies to any type.

## 7.0.0

* Require Dart >= 3.13
* Updated `angel3_serialize` to `9.0.0`
* Updated `graphql_schema2` to `7.0.0`
* Updated `graphql_parser2` to `7.0.0`

## 6.5.0

* Require Dart >= 3.9

## 6.4.1

* Fix analyzer warnings

## 6.4.0

* Require Dart >= 3.8
* Updated `lints` to 6.0.0
* Updated dependencies to the latest release

## 6.3.0

* Require Dart >= 3.6
* Updated `lints` to 5.0.0

## 6.2.0

* Require Dart >= 3.3
* Updated `lints` to 4.0.0

## 6.1.0

* Updated `lints` to 3.0.0
* Fixed linter warnings
* Updated repository link

## 6.0.0

* Require dart >= 3.0.x

## 5.0.0

* Require dart >= 2.17.x

## 4.0.0

* Require dart >= 2.16.x
* Updated `angel3_serialise` to 6.x.x

## 3.0.0

* Fixed enum conversion
* Implemented directives
* Implemented jsonpath directive, example:

  ```graphql
  // you add the directive at the variable definition:
  mutation myQuery($createdId: Int! @jsonpath(path: "$.C0.create.id")) {
    // this mutation will create some object and return the new id
    C0: SomeNamespace {
        create(name: "Some object") {
          id
        }
    }
    // this mutation uses the generated $createdId from the json path directive
    C1: OtherNamespace {
        update(id: 123, relationshipId: $createdId) {
          id
        }
    }
  }
  // you can optionally declare the variable
  {
    createdId: 0 // if the jsonpath directive can't resolve a value, 
    // it will use this (0) instead
  }
  ```

* Added polymorphic names: you can add an alias to a type to use with `on` fragments. This is nice when you have a `__typename` that must be unique like `MyNestedType123` but you would like to use a better name when on fragments: `...on MyType`  
* Updated to SDK 2.15.x

## 2.1.1

* Fixed bug in enums

## 2.1.0

* Upgraded from `pendantic` to `lints` linter

## 2.0.1

* Fixed NNBD issues

## 2.0.0

* Migrated to support Dart SDK 2.12.x NNBD
* Rename `graphql_server` to `graphql_server2`

## 1.1.0

* Updates for `package:graphql_parser@1.2.0`.
* Now that variables are `InputValueContext` descendants, handle them the
same way as other values in `coerceArgumentValues`. TLDR - Removed
now-obsolete, variable-specific logic in `coerceArgumentValues`.
* Pass `argumentName`, not `fieldName`, to type validations.

## 1.0.3

* Make field resolution asynchronous.
* Make introspection cycle-safe.
* Thanks @deep-guarav and @micimize!

## 1.0.2

* <https://github.com/angel-dart/graphql/pull/32>

## 1.0.1

* Fix a bug where `globalVariables` were not being properly passed
to field resolvers.

## 1.0.0

* Finish testing.
* Add `package:pedantic` fixes.

## 1.0.0-rc.0

* Get the Apollo support working with the latest version of `subscriptions-transport-ws`.

## 1.0.0-beta.4

For some reason, Pub was not including `subscriptions_transport_ws.dart`.

## 1.0.0-beta.3

* Introspection on subscription types (if any).

## 1.0.0-beta.2

* Fix bug where field aliases would not be resolved.

## 1.0.0-beta.1

* Add (currently untested) subscription support.

## 1.0.0-beta

* First release.
