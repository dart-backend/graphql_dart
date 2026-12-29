# Change log

## 10.1.0

### Breaking changes in 10.1.0

* **Breaking:** Responses follow `graphql_server2` 9.1.0: invalid requests, such as those with unknown fields or arguments, are errors, a field that fails leaves the `data` of the others, and locations count from 1. See its change log.
* **Breaking:** Clients get "Internal server error" for what a resolver throws, unless it is a `GraphQLException` or `AngelHttpException`. The original is logged, now also by `graphQLWS`. Set `showInternalErrors` of `GraphQL` during development to give it to clients.
* **Breaking:** `graphQLHttp` answers a malformed request, such as one without a `query` or of another content type, with status 400, where it was 200. A GraphQL error still has status 200.

### New in 10.1.0

* Requires Dart 3.14 or later, and `graphql_parser2` and `graphql_schema2` 9.0.0.
* `graphQLHttp` has `requirePreflight`, to turn off the check of `multipart/form-data` requests below.
* `graphQLWS` has `allowedOrigins`, for web clients on another origin.

### Fixes in 10.1.0

* **Security:** `graphQLWS` answers a browser's connection from another origin with status 403, as any site could connect with its visitor's cookies. **List the origins of your web clients** in `allowedOrigins`, if they are not on the endpoint's host.
* **Security:** A `multipart/form-data` request, such as a file upload, must have a `GraphQL-Require-Preflight` or `Apollo-Require-Preflight` header, as other sites can make a browser send one without. **Upload clients must add it**; see the README.
* **Security:** `graphQLHttp` no longer runs mutations of GET requests, which other sites can make a browser send. It answers with status 405; send mutations by POST.
* **Security:** Requires `graphql_server2` 9.1.0, where a request can no longer read the server's `$__requestctx` and `$__responsectx` as variables.
* **Security:** `graphQLHttp` answers a subscription with status 400 if it has no `onSubscription`. It ran the resolver before, and never cancelled its stream.
* **Security:** With the older WebSocket protocol, `graphQLWS` closes a connection that `onConnect` rejects, or that sends no `connection_init` within `connectionInitWaitTimeout`.
* **Security:** An `application/graphql` body larger than Angel's `maxBodySize` is answered with status 413, where it was read whole. One that is not UTF-8 gets status 400.
* **WebSockets:** `graphQLWS` runs the `shutdownHooks` of the request once its WebSocket is closed and its operations have finished, where they never ran and what they release leaked.
* **Services:** With a custom `idField`, the id is no longer also part of the service's query.
* **Services:** `resolveViaServiceIndex` and `resolveViaServiceFindOne` pass on the arguments `id` and `data` in the query, where they were ignored.
* **Requests:** An `operationName` that is `null` or empty, as some clients send, is accepted.
* **WebSockets:** The message of an `AngelHttpException` is given to clients, as `graphQLHttp` does.
* **WebSockets:** `connection_terminate`, of the older protocol, closes the WebSocket.
* **Security:** Requires `graphql_server2` 9.1.0, where a query, even by GET, can no longer run a mutation through the type of a variable.

## 10.0.0

### Breaking changes in 10.0.0

* **Breaking:** Requires the Angel3 packages 10.0.0, `graphql_parser2` and `graphql_schema2` 8.0.0, and `graphql_server2` 9.0.0. See their change logs.
* **Breaking:** `convertDartType` is gone, with `graphql_server2`'s mirrors library. Generate types with `graphql_generator2`.

### New in 10.0.0

* `graphQLWS` also serves the `graphql-transport-ws` protocol of current clients, chosen by the client's subprotocol.
* `graphQLWS` has `onConnect`, to accept or reject connections, and `connectionInitWaitTimeout`.
* `graphiQL` serves GraphiQL 4, pinned and integrity-checked, and its `subscriptionsEndpoint` can be a path.

### Fixes in 10.0.0

* **Uploads:** `graphQLUpload` works as a variable's type without `customTypes`, and rejects other values with an error ([#26](https://github.com/dart-backend/graphql_dart/issues/26)).
* **HTTP:** `operationName` is read, as well as `operation_name` ([#17](https://github.com/dart-backend/graphql_dart/issues/17)).
* **HTTP:** GET requests and `application/graphql` bodies work, instead of failing with a `TypeError`.
* **HTTP:** `multipart/form-data` requests follow the GraphQL multipart specification, also for files in lists and nested objects.
* **WebSockets:** `graphQLWS` connections work, instead of failing with a `TypeError`, and subscriptions stop when the client stops them or disconnects.

## 9.0.0

* Require Dart >= 3.13
* Updated `angel3_file_service` to `9.0.0`
* Updated `angel3_framework` to `9.0.0`
* Updated `angel3_container` to `9.0.0`
* Updated `angel3_websocket` to `9.0.0`
* Updated `angel3_validate` to `9.0.0`
* Updated `graphql_parser2` to `7.0.0`
* Updated `graphql_schema2` to `7.0.0`
* Updated `graphql_server2` to `7.0.0`

## 8.5.0

* Require Dart >= 3.9

## 8.4.0

* Require Dart >= 3.8
* Updated `lints` to 6.0.0
* Updated dependencies to the latest release

## 8.3.0

* Require Dart >= 3.6
* Updated `lints` to 5.0.0

## 8.2.0

* Require Dart >= 3.3
* Updated `lints` to 4.0.0

## 8.1.0

* Updated `lints` to 3.0.0
* Fixed linter warnings
* Updated repository link

## 8.0.1

* Fixed reflector error in the examples

## 8.0.0

* Require dart >= 3.0.x
* Updated `angel3_framework` to 8.x.x

## 7.0.0

* Require dart >= 2.17.x
* Updated `angel3_framework` to 7.x.x

## 6.0.1

* Fixed null warning for logger

## 6.0.0

* Require dart >= 2.16.x
* Updated `angel3_framework` to 6.x.x

## 5.0.0

* Skipped release

## 4.0.0

* Skipped release

## 3.0.0

* Skipped release

## 2.1.0

* Upgraded from `pendantic` to `lints` linter

## 2.0.2

* Fixed NNBD issues

## 2.0.1

* Updated README

## 2.0.0

* Migrated to support Dart SDK 2.12.x NNBD
* Rename `angel_graphql` to `angel3_graphql`

## 1.1.0

* Support the GraphQL multipart spec: <https://github.com/jaydenseric/graphql-multipart-request-spec>

## 1.0.0

* Apply `package:pedantic`.

## 1.0.0-rc.0

* Finish `graphQLWS`.

## 1.0.0-beta.1

* Add `graphQLWS` handler, and support subscriptions.

## 1.0.0-beta

* Angel RC updates.

## 1.0.0-alpha

* First official release.
