import 'package:angel3_framework/angel3_framework.dart';
import 'package:graphql_schema2/graphql_schema2.dart';

Map<String, dynamic> _fetchRequestInfo(Map<String, dynamic> arguments) {
  return <String, dynamic>{
    '__requestctx': arguments.remove('__requestctx'),
    '__responsectx': arguments.remove('__responsectx'),
  };
}

/// The query of a service: the [arguments], or `null` if there are none.
Map<String, dynamic>? _getQuery(Map<String, dynamic> arguments) =>
    arguments.isEmpty ? null : Map.of(arguments);

/// A GraphQL resolver that `index`es an Angel service.
///
/// The arguments passed to the resolver will be forwarded to the service, and the
/// service will receive [Providers.graphQL].
GraphQLFieldResolver<List<Value>, Serialized>
resolveViaServiceIndex<Value, Serialized>(Service<dynamic, Value> service) {
  return (_, arguments) async {
    var requestInfo = _fetchRequestInfo(arguments);
    var params = {'query': _getQuery(arguments), 'provider': Providers.graphQL}
      ..addAll(requestInfo);

    return await service.index(params);
  };
}

/// A GraphQL resolver that calls `findOne` on an Angel service.
///
/// The arguments passed to the resolver will be forwarded to the service, and the
/// service will receive [Providers.graphQL].
GraphQLFieldResolver<Value, Serialized>
resolveViaServiceFindOne<Value, Serialized>(Service<dynamic, Value> service) {
  return (_, arguments) async {
    var requestInfo = _fetchRequestInfo(arguments);
    var params = {'query': _getQuery(arguments), 'provider': Providers.graphQL}
      ..addAll(requestInfo);
    return await service.findOne(params);
  };
}

/// A GraphQL resolver that `read`s a single value from an Angel service.
///
/// This resolver should be used on a field with at least the following inputs:
/// * `id`: a [graphQLId] or [graphQLString]
///
/// The arguments passed to the resolver will be forwarded to the service, and the
/// service will receive [Providers.graphQL].
GraphQLFieldResolver<Value, Serialized> resolveViaServiceRead<
  Value,
  Serialized
>(Service<dynamic, Value> service, {String idField = 'id'}) {
  return (_, arguments) async {
    var requestInfo = _fetchRequestInfo(arguments);
    var id = arguments.remove(idField);
    var params = {'query': _getQuery(arguments), 'provider': Providers.graphQL}
      ..addAll(requestInfo);
    return await service.read(id, params);
  };
}

/// A GraphQL resolver that `creates` a single value in an Angel service.
///
/// This resolver should be used on a field with at least the following input:
/// * `data`: a [GraphQLInputObjectType] corresponding to the format of `data` to be passed to `create`
///
/// The arguments passed to the resolver will be forwarded to the service, and the
/// service will receive [Providers.graphQL].
GraphQLFieldResolver<Value?, Serialized>
resolveViaServiceCreate<Value, Serialized>(Service<dynamic, Value?> service) {
  return (_, arguments) async {
    var requestInfo = _fetchRequestInfo(arguments);
    var data = arguments.remove('data') as Value?;
    var params = {'query': _getQuery(arguments), 'provider': Providers.graphQL}
      ..addAll(requestInfo);
    return await service.create(data, params);
  };
}

/// A GraphQL resolver that `modifies` a single value from an Angel service.
///
/// This resolver should be used on a field with at least the following inputs:
/// * `id`: a [graphQLId] or [graphQLString]
/// * `data`: a [GraphQLInputObjectType] corresponding to the format of `data` to be passed to `modify`
///
/// The arguments passed to the resolver will be forwarded to the service, and the
/// service will receive [Providers.graphQL].
GraphQLFieldResolver<Value?, Serialized> resolveViaServiceModify<
  Value,
  Serialized
>(Service<dynamic, Value?> service, {String idField = 'id'}) {
  return (_, arguments) async {
    var requestInfo = _fetchRequestInfo(arguments);
    var id = arguments.remove(idField);
    var data = arguments.remove('data') as Value?;
    var params = {'query': _getQuery(arguments), 'provider': Providers.graphQL}
      ..addAll(requestInfo);
    return await service.modify(id, data, params);
  };
}

/// A GraphQL resolver that `update`s a single value from an Angel service.
///
/// This resolver should be used on a field with at least the following inputs:
/// * `id`: a [graphQLId] or [graphQLString]
/// * `data`: a [GraphQLInputObjectType] corresponding to the format of `data` to be passed to `update`
///
/// The arguments passed to the resolver will be forwarded to the service, and the
/// service will receive [Providers.graphQL].
///
/// Keep in mind that `update` **overwrites** existing contents.
/// To avoid this, use [resolveViaServiceModify] instead.
GraphQLFieldResolver<Value?, Serialized> resolveViaServiceUpdate<
  Value,
  Serialized
>(Service<dynamic, Value?> service, {String idField = 'id'}) {
  return (_, arguments) async {
    var requestInfo = _fetchRequestInfo(arguments);
    var id = arguments.remove(idField);
    var data = arguments.remove('data') as Value?;
    var params = {'query': _getQuery(arguments), 'provider': Providers.graphQL}
      ..addAll(requestInfo);
    return await service.update(id, data, params);
  };
}

/// A GraphQL resolver that `remove`s a single value from an Angel service.
///
/// This resolver should be used on a field with at least the following inputs:
/// * `id`: a [graphQLId] or [graphQLString]
///
/// The arguments passed to the resolver will be forwarded to the service, and the
/// service will receive [Providers.graphQL].
GraphQLFieldResolver<Value, Serialized> resolveViaServiceRemove<
  Value,
  Serialized
>(Service<dynamic, Value> service, {String idField = 'id'}) {
  return (_, arguments) async {
    var requestInfo = _fetchRequestInfo(arguments);
    var id = arguments.remove(idField);
    var params = {'query': _getQuery(arguments), 'provider': Providers.graphQL}
      ..addAll(requestInfo);
    return await service.remove(id, params);
  };
}
