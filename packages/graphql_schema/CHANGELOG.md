# Change Log

## 9.0.0

### Breaking changes in 9.0.0

* **Breaking:** `GraphExceptionErrorLocation` counts lines and columns from 1 instead of 0.
* **Breaking:** `GraphQLException.toJson` returns a `Map<String, dynamic>`.
* **Breaking:** An `Int` has 32 bits, as input and as output. For larger values, use `graphQLFloat` or a type of your own, such as `GraphQLNumType<int>('Long')`.
* **Breaking:** A list can have `null` items unless their type is non-null, so resolvers get a `List<int?>` for `listOf(graphQLInt)`. Use `listOf(graphQLInt.nonNullable())` to reject them.

### New in 9.0.0

* Requires Dart 3.14 or later.
* The whole public API is documented.
* `isTypeOf` of object types tells the types of a union or interface apart when resolvers return model objects. Use `instanceOf<Dog>()` for it.
* `lazyFields` of object types, for types that refer to themselves or each other.
* `inDeclarationOrder` of enum types, for resolvers that return the index of an enum of strings.
* `GraphQLListType.holding` gives the type that reads a list with `null` items.
* `GraphQLException` has `data` and `hasData`, and `GraphQLExceptionError` has `path`, `originalError` and `stackTrace`.

### Fixes in 9.0.0

* **Input coercion:** An `ID` accepts an integer, also from resolvers, and a list accepts a single value.
* **Input objects:** An omitted field takes its `defaultValue`, also when it is non-null or within another default.
* **Enums:** Resolvers can return the name or index of a value.
* **Numbers:** A `Float` accepts whole numbers from resolvers. Infinity and NaN are errors.
* **Interfaces:** An interface knows the types that implement it through another interface.
* **Equality:** Types with different `polymorphicName`s are not equal.

## 8.0.0

### Breaking changes in 8.0.0

* **Breaking:** `validate` returns a failed `ValidationResult` for wrongly typed input, instead of throwing a `TypeError`.
* **Breaking:** Number types reject `null`, like the other scalars.
* **Breaking:** An enum's `validate` accepts only value names; use `convert` for Dart values.
* **Breaking:** `GraphQLType.convert` returns `null` for a value it cannot convert, instead of throwing.
* **Breaking:** `GraphQLUnionType.coerceToInputObject` throws an `UnsupportedError`.
* **Breaking:** `toInputObject` and `coerceToInputObject` leave out nullable fields that cannot be inputs, and throw an `UnsupportedError` for non-null ones, for an interface, and if no fields are left.
* **Breaking:** `coerceToInputObject` builds its `${name}Input` type once, so fields added later are not included. `toInputObject` with that name returns the same type, and throws an `ArgumentError` for another description.
* **Breaking:** A `GraphQLFieldResolver`'s first parameter is the parent value, typed `dynamic`. A resolver that declares another type for it, such as `(Todo todo, _)`, no longer compiles.
* **Breaking:** Type hash codes no longer include fields.

### New in 8.0.0

* `ValidationResult.ok` and `ValidationResult.failure`, for the `validate` of custom types.
* `field()` accepts arguments of any type.

### Fixes in 8.0.0

* **Validation:** `null` is accepted for nullable fields and for list items the Dart list type can hold, and reported once for non-null fields.
* **Validation:** Nested input objects have `String` keys.
* **Serialization:** `null` field values and list items are kept, or rejected with an `ArgumentError` where the type cannot hold them.
* **Numbers:** `Float` accepts `Int` input.
* **Enums:** A Dart `Enum` value named like one of the type's values is output as that name.
* **Lists and unions:** Enum and `Date` values are converted in lists, unions and interfaces, item by item.
* **Recursive types:** Types that refer to themselves, or each other, can be compared, hashed and converted to input types without a stack overflow.
* **Equality:** `defaultValue`s of arguments and interfaces of object types are compared.

## 7.0.0

* Require Dart >= 3.13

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

## 3.0.0

* Implemented directives
* Added polymorphic type names (basically type alias for polymorphism)
* Updated to SDK 2.15.x
  
## 2.1.1

* Fixed bug in enums

## 2.1.0

* Upgraded from `pendantic` to `lints` linter

## 2.0.0

* Migrated to support Dart SDK 2.12.x NNBD
* Rename `graphql_schema` to `graphql_schema2`

## 1.0.4

* Add `convert` method to types, to avoid some annoying generics bugs.

## 1.0.3

* `enumTypeFromStrings` now returns `GraphQLEnumType<String>`.

## 1.0.2

* Added `GraphQLClass()`.
* Added `typeName`.

## 1.0.1

* Dart 2 updates.
