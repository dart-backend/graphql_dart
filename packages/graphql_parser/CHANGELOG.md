# Change Log

## 9.0.0

### Breaking changes in 9.0.0

* **Breaking:** An empty selection set `{ }`, argument list `()` or list of variable definitions `()` is a syntax error, as in the specification.
* **Breaking:** So is a document with selection sets, lists or input objects nested more than 500 levels deep, which could overflow the stack. Set the new `maxDepth` of `Parser` for another limit.

### New in 9.0.0

* Requires Dart 3.14 or later.
* The whole public API is documented.

### Fixes in 9.0.0

* **Nesting:** Large lists, input objects and selection sets that are nested deep are read in the time of flat ones, where they could take seconds.
* **Strings:** Strings of millions of characters are read, where they overflowed the stack.

## 8.0.0

### Breaking changes in 8.0.0

* **Breaking:** `InlineFragmentContext.typeCondition` and `onToken` are nullable.
* **Breaking:** `InlineFragmentContext` and `FragmentSpreadContext` use the `Directives` mixin, as fields do.
* **Breaking:** Tokens left over after the last definition are a syntax error.
* **Breaking:** Integers with leading zeros (`007`), and numbers followed directly by a digit, `.` or letter, are rejected.
* **Breaking:** Block strings follow the spec: backslashes are kept, and common indentation and outer blank lines removed.
* **Breaking:** A number with a fraction or exponent, or too large for an `int`, is a `double`.
* **Breaking:** A `"..."` string cannot hold a line break or a control character other than a tab.
* **Breaking:** A fragment cannot be named `on`.
* **Breaking:** A variable's default value cannot use a variable.
* **Breaking:** `BooleanValueContext.localValueCache` is removed.

### New in 8.0.0

* `DirectiveContext.arguments` lists all of a directive's arguments; `argument` is the first.
* `Parser.eatCommas` is deprecated, as the lexer skips commas.

### Fixes in 8.0.0

* **Directives:** A directive can have several arguments.
* **Fragments:** An inline fragment can have no type condition.
* **Numbers:** Exponents with an uppercase `E` or a sign are parsed, and large ones no longer overflow.
* **Strings:** A block string can contain `"`, and only spaces and tabs count as its indentation.
* **Selections:** The span of an empty merged selection set is `null`, instead of throwing.
* **Errors:** Unclosed and invalid strings, and operations without a selection set, have accurate messages.
* **Parser:** `parseFragmentSpread` restores `current` when it backtracks.

## 7.0.0

* Require Dart >= 3.13

## 6.5.0

* Require Dart >= 3.9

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
* Updated to SDK 2.15.x

## 2.1.0

* Upgraded from `pendantic` to `lints` linter

## 2.0.2

* Fixed NNBD issues

## 2.0.1

* Updated array_value.dart
* Updated string_value.dart

## 2.0.0

* Migrated to support Dart SDK 2.12.x NNBD
* Rename `graphql_parser` to `graphql_parser2`

## 1.2.0

* Combine `ValueContext` and `VariableContext` into a single `InputValueContext` supertype.
  * Add `T computeValue(Map<String, dynamic> variables);`
  * Resolve [##23](https://github.com/angel-dart/graphql/issues/23).
* Deprecate old `ValueOrVariable` class, and parser/AST methods related to it.

## 1.1.4

* Fix broken int variable parsing - <https://github.com/angel-dart/graphql/pull/32>

## 1.1.3

* Add `Parser.nextName`, and remove all formerly-reserved words from the lexer.
Resolves [##19](https://github.com/angel-dart/graphql/issues/19).

## 1.1.2

* Parse the `subscription` keyword.

## 1.1.1

* Pubspec updates for Dart 2.

## 1.1.0

* Removed `GraphQLVisitor`.
* Enable parsing operations without an explicit
name.
* Parse `null`.
* Completely ignore commas.
* Ignore Unicode BOM, as per the spec.
* Parse object values.
* Parse enum values.
