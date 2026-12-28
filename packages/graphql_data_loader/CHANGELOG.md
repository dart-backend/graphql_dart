# Change Log

## 9.0.0

### New in 9.0.0

* Requires Dart 3.14 or later.

## 8.0.0

### Breaking changes in 8.0.0

* **Breaking:** `load` throws a `StateError` after `close`, which fails pending loads and clears the cache.
* **Breaking:** If `loadMany` throws, or returns the wrong number of values, every load of the batch fails, instead of never completing.
* **Breaking:** Loading a key that is being loaded returns the same `Future`.

### Fixes in 8.0.0

* **Batching:** A `load` made while a batch is running is sent in the next batch, instead of possibly never completing.
* **Errors:** A failed lookup is not cached, so it can be retried.
* **Cache:** `prime` does nothing when `cache` is `false` or the loader is closed.
* **Performance:** Results are matched to their keys directly.

## 7.0.0

* Require Dart >= 3.13
* Updated `graphql_schema2` to `7.0.0`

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

* Require dart >=  3.0.x

## 5.0.0

* Require dart >=  2.17.x

## 4.0.0

* Require dart >= 2.16.x

## 3.0.0

* Updated to SDK 2.15.x

## 2.1.0

* Upgraded from `pendantic` to `lints` linter

## 2.0.0

* Migrated to support Dart SDK 2.12.x NNBD
* Rename `data_loader` to `graphql_data_loader2`

## 1.0.0

* Initial version.
