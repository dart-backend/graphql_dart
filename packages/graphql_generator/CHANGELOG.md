# Change Log

## 9.0.0

### Breaking changes in 9.0.0

* **Breaking:** Requires `build` 5.0.0 and `graphql_schema2` 9.0.0.

### New in 9.0.0

* Requires Dart 3.14 or later.
* Generated types have an `isTypeOf`, so model objects work in unions and interfaces. Run the generator again to get it.

### Fixes in 9.0.0

* **Enums:** The doc comments, `@Deprecated` and `@GraphQLDocumentation` of enum values are generated, where they were ignored.
* **Enums:** Resolvers can return the index of an enum value, as `toJson` of a model holds. Run the generator again to get this.
* **Types:** Models can refer to themselves, or to each other, where using their types overflowed the stack. Run the generator again to get this.
* **Types:** A field or interface whose class has no `@graphQLClass`, but a superclass that has, gets the type of that superclass, where the code did not compile.
* **Types:** Types and `type` callbacks of an import with a prefix keep the prefix.
* **Types:** `@GraphQLDocumentation(type: ...)` sets the type of a field, where it was ignored.
* **Interfaces:** A type implements the interfaces of its superclasses, as in `class Dog extends Animal`, where it only had those after `implements`.
* **Descriptions:** Backslashes in a doc comment or deprecation message are kept, where they were lost or did not compile, and blank lines no longer show as `///`.

## 8.0.0

### Breaking changes in 8.0.0

* **Breaking:** Requires `angel3_model` and `angel3_serialize_generator` 10.0.0, and `graphql_schema2` 8.0.0.
* **Breaking:** The `id` field of a `Model` is a `graphQLId` instead of a `graphQLString`.
* **Breaking:** Inherited computed getters, such as `Model.idAsInt`, are not generated.
* **Breaking:** `@GraphQLDocumentation` and `@Deprecated` apply to fields as well as getters.
* **Breaking:** Fields have resolvers that read them from model objects, so resolvers can return models as well as `Map`s. The server's `defaultFieldResolver` is not used, and another parent value is an error.
* **Breaking:** Static and private fields, and fields the serializer excludes, such as a password hash, are not generated.

### New in 8.0.0

* The generator no longer uses `dart:mirrors`.

### Fixes in 8.0.0

* **Types:** References to `@serializable` models use the generated class's name, such as `todoGraphQLType` for `TodoEntity`.
* **Types:** Nullable fields of generated class and enum types compile.
* **Deprecation:** The `@Deprecated` message is the deprecation reason.
* **Names:** A `$` in names, doc comments and deprecation messages is escaped.

## 7.0.0

* Require Dart >= 3.13
* Updated `analyzer` to `14.0.0`
* Updated `angel3_model` to `9.0.0`
* Updated `angel3_serialize_generator` to `9.0.0`
* Updated `graphql_schema2` to `7.0.0`

## 6.5.0

* Require Dart >= 3.9
* Updated `analyzer` to 8.4.x
* Updated `build` to 4.0.x
* Updated `source_gen` to 4.0.x

## 6.4.1

* Fix analyzer warnings

## 6.4.0

* Require Dart >= 3.8
* Updated `lints` to 6.0.0
* Updated dependencies to the latest release
* Updated `analyzer` to 7.7.x

## 6.3.1

* Fixed `angel3_serialize_generator` import issue

## 6.3.0

* Require Dart >= 3.6
* Updated `lints` to 5.0.0
* Upgraded to `analyzer` 7.0.0

## 6.2.1

* Upgraded to `analyzer` 6.5.x

## 6.2.0

* Require Dart >= 3.3
* Updated `lints` to 4.0.0

## 6.1.0

* Upgraded to `analyzer` 6.3.x
* Updated `lints` to 3.0.0
* Fixed linter warnings
* Updated repository link

## 6.0.0

* Require dart >= 3.0.x

## 5.1.0

* Require dart >= 2.18.x
* Upgraded to `analyzer` 5.x.x
* Replaced deprecated `element2` with `element`

## 5.0.0

* Require dart >= 2.17.x

## 4.1.0

* Updated to `analyzer` 4.x.x

## 4.0.0

* Require dart >= 2.16.x
* Updated `angel3_model` to 6.x.x
* Updated `angel3_serialize_generator` to 6.x.x

## 3.0.0

* Updated to min SDK 2.15.x

## 2.2.0

* Upgraded from `pendantic` to `lints` linter

## 2.1.1

* Updated `build.xml` to use the correct packages

## 2.1.0

* Updated `build.xml` to use `angel3` packages
* Upgraded to support major `analyzer` 2.0.0 release

## 2.0.0

* Migrated to support Dart SDK 2.12.x NNBD
* Rename `graphql_generator` to `graphql_generator2`

## 1.0.0+1

* Replace `snakeCase` with `camelCase`.

## 1.0.0

* Apply `package:pedantic`.

## 1.0.0-rc.1

* Add `CHANGELOG.md`, `example/main.dart`.
* Add documentation to `README.md`.
