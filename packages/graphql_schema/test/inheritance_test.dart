import 'package:graphql_schema2/graphql_schema2.dart';
import 'package:test/test.dart';

/// Types that refer to themselves, and to each other.
final GraphQLObjectType _user = objectType(
  'User',
  lazyFields: () => [
    field('name', graphQLString),
    field('friends', listOf(_user.nonNullable())),
    field('posts', listOf(_post)),
  ],
);
final GraphQLObjectType _post = objectType(
  'Post',
  fields: [field('text', graphQLString)],
  lazyFields: () => [field('author', _user)],
);

void main() {
  group('interface', () {
    var a = objectType(
      'A',
      isInterface: true,
      fields: [field('text', graphQLString.nonNullable())],
    );

    var b = objectType(
      'B',
      isInterface: true,
      interfaces: [a],
      fields: [field('text', graphQLString.nonNullable())],
    );

    var c = objectType(
      'C',
      isInterface: true,
      interfaces: [b],
      fields: [field('text', graphQLString.nonNullable())],
    );

    test('child implements parent', () {
      expect(b.isImplementationOf(a), true);
      expect(c.isImplementationOf(b), true);
    });

    test('parent does not implement child', () {
      expect(a.isImplementationOf(b), false);
    });

    test('child interfaces contains parent', () {
      expect(b.interfaces, contains(a));
      expect(c.interfaces, contains(b));
    });

    test('parent possibleTypes contains child', () {
      expect(a.possibleTypes, contains(b));
      expect(b.possibleTypes, contains(c));
    });

    test('grandchild implements grandparent', () {
      expect(c.isImplementationOf(a), true);
    });

    test('grandparent does not implement grandchild', () {
      expect(a.isImplementationOf(c), false);
    });

    test('grandchild interfaces contains grandparent', () {
      expect(c.interfaces, contains(a));
    });

    test('grandparent possibleTypes contains grandchild', () {
      expect(a.possibleTypes, contains(c));
    });
  });

  test('an interface knows its indirect types, in any order', () {
    var dog = objectType('Dog', fields: [field('id', graphQLId)]);
    var animal = objectType(
      'Animal',
      isInterface: true,
      subs: [dog],
      fields: [field('id', graphQLId)],
    );
    var node = objectType(
      'Node',
      isInterface: true,
      subs: [animal],
      fields: [field('id', graphQLId)],
    );
    expect(node.possibleTypes.map((t) => t.name), ['Animal', 'Dog']);
    expect(dog.interfaces.map((t) => t.name), ['Animal', 'Node']);
    expect(animal.possibleTypes.map((t) => t.name), ['Dog']);
  });

  test('types with different polymorphicNames are not equal', () {
    GraphQLObjectType thing(String? name) =>
        GraphQLObjectType('Thing', null, polymorphicName: name)
          ..fields.add(field('id', graphQLId));
    expect(thing('A'), isNot(thing('B')));
    expect(thing('A'), isNot(thing(null)));
    expect(thing('A'), thing('A'));
    expect({thing('A'), thing('B'), thing('A')}, hasLength(2));
  });

  test('lazyFields can refer to the type itself', () {
    expect(_user.fields.map((f) => f.name), ['name', 'friends', 'posts']);
    expect(_post.fields.map((f) => f.name), ['text', 'author']);
    expect(_post.fields.last.type, same(_user));
    expect(
      _user.validate('u', {
        'name': 'a',
        'friends': [
          {'name': 'b'},
        ],
        'posts': [
          {
            'author': {'name': 'c'},
          },
        ],
      }).successful,
      isTrue,
    );
    expect(_user.coerceToInputObject().name, 'UserInput');
  });
}
