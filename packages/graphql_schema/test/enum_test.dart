import 'package:graphql_schema2/graphql_schema2.dart';
import 'package:test/test.dart';

enum _Color { red, green }

void main() {
  test('converts the index of a Dart enum value to its name', () {
    // In another order than the Dart enum's.
    var type = enumType<_Color>('Color', {
      'GREEN': _Color.green,
      'RED': _Color.red,
    });
    expect(type.convert(0), 'RED');
    expect(type.convert(1), 'GREEN');
    expect(type.convert(2), isNull);
  });

  test('converts the index of a string value in declaration order', () {
    var type = enumTypeFromStrings('Color', [
      'red',
      'green',
    ], inDeclarationOrder: true);
    expect(type.convert(1), 'green');
    expect(type.convert(2), isNull);
    expect(type.convert(-1), isNull);
  });

  test('strings in an unknown order have no index', () {
    var type = enumTypeFromStrings('Color', ['GREEN', 'RED']);
    expect(type.convert(0), isNull);
    expect(type.convert('RED'), 'RED');
  });

  test('an int value of an enum is not taken as an index', () {
    var type = enumType<int>('Level', {'LOW': 1, 'HIGH': 0});
    expect(type.convert(1), 'LOW');
    expect(type.convert(2), isNull);
  });

  test('an index is not valid input', () {
    var type = enumTypeFromStrings('Color', ['red', 'green']);
    expect(type.validate('color', 0).successful, isFalse);
  });

  test('an omitted input field takes its default, but null does not', () {
    var type = inputObjectType(
      'In',
      inputFields: [
        inputField('n', graphQLInt.nonNullable(), defaultValue: 5),
        inputField('c', enumTypeFromStrings('C', ['a']), defaultValue: 'a'),
      ],
    );
    expect(type.validate('in', {}).value, {'n': 5, 'c': 'a'});
    expect(type.validate('in', {'n': null}).successful, isFalse);
    expect(type.validate('in', {'n': 1, 'c': null}).value, {'n': 1, 'c': null});
  });
}
