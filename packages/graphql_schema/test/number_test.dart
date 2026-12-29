import 'package:graphql_schema2/graphql_schema2.dart';
import 'package:test/test.dart';

void main() {
  test('a Float converts whole numbers, and an Int stays one', () {
    expect(graphQLFloat.convert(10), isA<double>());
    expect(graphQLFloat.convert(2.5), 2.5);
    expect(graphQLInt.convert(10), isA<int>());
  });

  test('infinity and NaN are errors', () {
    for (var value in [double.infinity, double.negativeInfinity, double.nan]) {
      expect(graphQLFloat.validate('f', value).successful, isFalse);
      expect(
        () => graphQLFloat.serialize(value),
        throwsA(isA<GraphQLException>()),
      );
    }
  });

  test('the default of an input object has those of its fields', () {
    var inner = GraphQLInputObjectType(
      'Inner',
      inputFields: [
        inputField('a', graphQLInt),
        inputField('b', graphQLInt, defaultValue: 2),
      ],
    );
    var outer = GraphQLInputObjectType(
      'Outer',
      inputFields: [
        inputField('inner', inner, defaultValue: {'a': 1}),
      ],
    );
    expect(outer.validate('outer', {}).value, {
      'inner': {'a': 1, 'b': 2},
    });
  });

  test('an Int has 32 bits', () {
    for (var type in [graphQLInt, graphQLNonNegativeInt]) {
      expect(type.validate('n', 2147483647).successful, isTrue);
      expect(type.serialize(2147483647), 2147483647);
      expect(type.validate('n', 2147483648).successful, isFalse);
      expect(
        () => type.serialize(2147483648),
        throwsA(isA<GraphQLException>()),
      );
    }
    expect(graphQLInt.validate('n', -2147483648).successful, isTrue);
    expect(graphQLInt.validate('n', -2147483649).successful, isFalse);

    var long = GraphQLNumType<int>('Long');
    expect(long.validate('n', 99999999999).successful, isTrue);
    expect(long.serialize(99999999999), 99999999999);
    expect(graphQLFloat.validate('n', 99999999999).successful, isTrue);
  });
}
