# Change Log

## 9.1.0

### Breaking changes in 9.1.0

Requests are validated before they run:

* **Breaking:** Unknown fields, fragments, types, variables, directives and arguments are errors. So are missing, repeated or invalid arguments, and object fields without a selection.
* **Breaking:** Different fields, or one field with different arguments, cannot share a response key. Give them aliases.
* **Breaking:** Requests are limited to 50,000 fields and 500 levels of nesting, and introspection requests further. Set the new `maxFields` of `GraphQL` for another number of fields.

Errors and results:

* **Breaking:** A field that fails is `null`, or its nearest nullable parent is, and the other fields are still resolved. `parseAndExecute` still throws a `GraphQLException`, which now has their `data`.
* **Breaking:** What a resolver throws is reported as "Internal server error", and kept as the `originalError`. Throw a `GraphQLException` for messages to clients, or set the new `showInternalErrors` of `GraphQL` during development.
* **Breaking:** The locations of errors count from 1 instead of 0.

Values and resolvers:

* **Breaking:** A variable given as `null` is `null`. Omit it to get the default.
* **Breaking:** With `graphql_schema2` 9.0.0, an `Int` has 32 bits, and a list argument can have `null` items unless their type is non-null.
* **Breaking:** The resolver of a field is called if its parent is a `Map` without that key. **Run `graphql_generator2` 9.0.0 again**, as resolvers it generated before fail for a `Map`.
* **Breaking:** `__typename` is an error for a `Map` that fits several types of an interface. Give the `Map` a `__typename`.
* **Breaking:** `visitedFragments` of `GraphQL.collectFields` is a `Set`, for subclasses that override it.

### New in 9.1.0

* Requires Dart 3.14 or later, and `graphql_parser2` and `graphql_schema2` 9.0.0.
* The whole public API is documented.
* Errors have the `path` of the field that failed.
* Introspection has the newer fields that tools ask for, such as `specifiedByURL` and `isRepeatable`, and lists the directives.
* `GraphQL.errorsOf` gives the errors of a subscription's event with their `originalError`, for logging.
* `textChannel` gives the text messages of a WebSocket to a `TransportWSServer` or `RemoteClient`. Use it instead of `webSocket.cast<String>()`.

### Fixes in 9.1.0

* **Security:** A variable of an object type is rejected. It could run mutations from a query.
* **Security:** Small requests can no longer block the server or overflow its stack, with fragments that multiply or spread themselves, or nested introspection.
* **Security:** A request can no longer read `globalVariables`, such as `$__requestctx`, as variables.
* **Security:** Errors no longer quote a resolver's value that does not fit its type.
* **Security:** Invalid or late WebSocket messages, and lists with several invalid items, no longer cause uncaught errors, which could end the server.
* **Security:** With the older WebSocket protocol, a connection is closed if `onConnect` rejects it, or if it sends no `connection_init` within the new `connectionInitWaitTimeout`.
* **WebSockets:** A result that cannot be written as JSON is an error of its operation.
* **WebSockets:** With the older protocol, a `start` sent while `onConnect` runs is no longer dropped, and a field can be named `data`.
* **Subscriptions:** Resolvers of subscriptions get the `globalVariables`, and cancelling waits for the resolvers of the current event.
* **Execution:** A field selected more than once is resolved once.
* **Variables:** Variables must fit the type of their argument, including limits such as those of `graphQLPositiveInt`. Default values are checked too.
* **Variables:** Enum, `Date` and custom `DateTime` variables work, also within input objects and lists, and lists have the Dart type of their argument.
* **Arguments:** An `ID` accepts an integer, a list a single value, and a nullable argument a literal `null`. A number too large for a `Float` is an error.
* **Input objects:** A field given as an omitted variable takes its default.
* **Fragments:** A fragment applies only to its own type, and can be on a `polymorphicName` or an interface of the query type.
* **Unions and interfaces:** Resolvers can return model objects, told apart by `isTypeOf`, or a `Map` that names its type as `__typename`.
* **Unions and interfaces:** A `Map` can hold model objects, and lack a non-null field that has a resolver.
* **`@jsonpath`:** Variables are read anew for each event, take their default if the path finds no value, and can go through non-null fields.
* **`@jsonpath`:** `@skip` and `@include` are errors if their variable has no value.
* **Introspection:** Each type is listed once, including those only directives use, and default values are GraphQL literals.
* **Introspection:** `__type` is `null` for an unknown name.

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
