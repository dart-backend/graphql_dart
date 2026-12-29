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

  group('lazyFields that use input types', () {
    GraphQLInputObjectType inputOf(GraphQLObjectField field) =>
        field.inputs.single.type as GraphQLInputObjectType;
    var union = GraphQLUnionType('U', [
      objectType('V', fields: [field('v', graphQLInt)]),
    ]);

    test('of the type itself', () {
      late final GraphQLObjectType todo;
      todo = objectType(
        'Todo',
        lazyFields: () => [
          field('id', graphQLId),
          field(
            'like',
            listOf(todo),
            inputs: [GraphQLFieldInput('todo', todo.coerceToInputObject())],
          ),
          field(
            'where',
            listOf(todo),
            inputs: [GraphQLFieldInput('todo', todo.toInputObject('Where'))],
          ),
        ],
      );
      var [_, like, where] = todo.fields;
      expect(inputOf(like), same(todo.coerceToInputObject()));
      for (var input in [inputOf(like), inputOf(where)]) {
        expect(input.inputFields.map((f) => f.name), ['id', 'like', 'where']);
      }
      expect(inputOf(where).name, 'Where');
    });

    test('of a type that refers back to it', () {
      late final GraphQLObjectType a, b;
      a = objectType(
        'A',
        lazyFields: () => [
          field(
            'b',
            b,
            inputs: [GraphQLFieldInput('b', b.coerceToInputObject())],
          ),
        ],
      );
      b = objectType(
        'B',
        lazyFields: () => [
          field('n', graphQLInt),
          field(
            'a',
            a,
            inputs: [GraphQLFieldInput('a', a.coerceToInputObject())],
          ),
        ],
      );
      var bInput = inputOf(a.fields.single);
      expect(bInput.inputFields.map((f) => f.name), ['n', 'a']);
      expect(bInput.inputFields.last.type, same(inputOf(b.fields.last)));
      expect(inputOf(b.fields.last).inputFields.single.type, same(bInput));
    });

    test('leave out a type that cannot be an input', () {
      late final GraphQLObjectType a, b;
      a = objectType(
        'A',
        lazyFields: () => [
          field('u', union.nonNullable()),
          field(
            'b',
            b,
            inputs: [GraphQLFieldInput('b', b.coerceToInputObject())],
          ),
        ],
      );
      b = objectType(
        'B',
        lazyFields: () => [field('n', graphQLInt), field('a', a)],
      );
      expect(inputOf(a.fields.last).inputFields.map((f) => f.name), ['n']);
    });

    test('fail each time if it cannot be an input', () {
      late final GraphQLObjectType a;
      a = objectType(
        'A',
        lazyFields: () => [
          field(
            'u',
            union.nonNullable(),
            inputs: [GraphQLFieldInput('a', a.coerceToInputObject())],
          ),
        ],
      );
      expect(() => a.fields, throwsUnsupportedError);
      expect(() => a.fields, throwsUnsupportedError);
      expect(a.coerceToInputObject, throwsUnsupportedError);
    });

    test('cannot read the fields being created', () {
      late final GraphQLObjectType a;
      a = objectType('A', lazyFields: () => [...a.fields]);
      expect(() => a.fields, throwsStateError);
      expect(() => a.fields, throwsStateError);
    });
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
