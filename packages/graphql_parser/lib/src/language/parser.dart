library;

import 'ast/ast.dart';
import 'syntax_error.dart';
import 'token.dart';
import 'token_type.dart';

/// A recursive descent parser of the [tokens] of a GraphQL document.
///
/// Call [parseDocument], then check [errors]. Each `parse` method reads one
/// construct at the current position. It returns `null` if there is none, and
/// also if it is malformed, which adds to [errors].
class Parser {
  Token? _current;
  int _index = -1;

  /// The tokens to parse, as returned by `scan`.
  final List<Token> tokens;

  /// The syntax errors found so far; empty if parsing succeeded.
  final List<SyntaxError> errors = <SyntaxError>[];

  /// How deep selection sets, lists and input objects can be nested; more is a
  /// syntax error, as it could overflow the stack.
  final int maxDepth;

  int _depth = 0;

  /// The error of a document nested deeper than [maxDepth].
  SyntaxError? _tooDeep;

  /// Creates a parser of [tokens].
  Parser(this.tokens, {this.maxDepth = 500});

  /// Runs [parse], for what is nested within the token just consumed.
  T? _nested<T>(T? Function() parse) {
    if (_depth >= maxDepth) {
      errors.add(
        _tooDeep ??= SyntaxError(
          'The document is nested more than $maxDepth levels deep.',
          current?.span,
        ),
      );
      // Nothing after it is parsed.
      _index = tokens.length - 1;
      return null;
    }
    _depth++;
    try {
      return parse();
    } finally {
      _depth--;
    }
  }

  /// The last token consumed, or `null` if there is none.
  Token? get current => _current;

  /// Consumes the next token if it is of [type], and its text is not in
  /// [exclude].
  ///
  /// Returns whether it did.
  bool next(TokenType type, {Iterable<String> exclude = const []}) {
    var tok = peek();
    if (tok?.type == type && exclude.contains(tok?.span?.text) != true) {
      _current = tokens[++_index];
      return true;
    }

    return false;
  }

  /// Consumes the next token if it is the name [name]; returns whether it did.
  bool nextName(String name) {
    var tok = peek();
    if (tok?.type == TokenType.NAME && tok?.span?.text == name) {
      return next(TokenType.NAME);
    }

    return false;
  }

  /// The next token, without consuming it, or `null` at the end.
  Token? peek() {
    if (_index < tokens.length - 1) {
      return tokens[_index + 1];
    }

    return null;
  }

  /// Consumes and returns the next token if it is of [type].
  Token? maybe(TokenType type) => next(type) ? current : null;

  /// Does nothing, as the lexer skips commas.
  @Deprecated('Commas are skipped by the lexer, so this does nothing.')
  void eatCommas() {
    while (next(TokenType.COMMA)) {
      continue;
    }
  }

  /// Parses the whole document.
  ///
  /// The result may be incomplete if [errors] is not empty.
  DocumentContext parseDocument() {
    var defs = <DefinitionContext>[];
    var def = parseDefinition();

    while (def != null) {
      defs.add(def);
      def = parseDefinition();
    }

    // Those of the levels around it only follow from it.
    if (_tooDeep case var error?) {
      errors
        ..clear()
        ..add(error);
    }

    // Report leftover tokens, unless a failed definition already explains them.
    var leftover = peek();
    if (leftover != null && errors.isEmpty) {
      errors.add(SyntaxError('Unexpected "${leftover.text}".', leftover.span));
    }

    return DocumentContext()..definitions.addAll(defs);
  }

  /// Parses an operation or a fragment definition, or returns `null`.
  DefinitionContext? parseDefinition() =>
      parseOperationDefinition() ?? parseFragmentDefinition();

  /// Parses a query, mutation or subscription, or returns `null`.
  OperationDefinitionContext? parseOperationDefinition() {
    var selectionSet = parseSelectionSet();
    if (selectionSet != null) {
      return OperationDefinitionContext(null, null, null, selectionSet);
    } else {
      if (nextName('mutation') ||
          nextName('query') ||
          nextName('subscription')) {
        var TYPE = current;
        var NAME = next(TokenType.NAME) ? current : null;
        var variables = parseVariableDefinitions();
        var dirs = parseDirectives();
        var selectionSet = parseSelectionSet();
        if (selectionSet != null) {
          return OperationDefinitionContext(TYPE, NAME, variables, selectionSet)
            ..directives.addAll(dirs);
        } else {
          errors.add(
            SyntaxError(
              'Missing selection set in operation definition.',
              NAME?.span ?? TYPE?.span,
            ),
          );
          return null;
        }
      } else {
        return null;
      }
    }
  }

  /// Parses a `fragment Name on Type { }` definition, or returns `null`.
  FragmentDefinitionContext? parseFragmentDefinition() {
    if (nextName('fragment') && current != null) {
      var FRAGMENT = current!;
      // A fragment cannot be named "on".
      if (next(TokenType.NAME, exclude: ['on'])) {
        var NAME = current;
        if (nextName('on')) {
          var ON = current;
          var typeCondition = parseTypeCondition();
          if (typeCondition != null) {
            var dirs = parseDirectives();
            var selectionSet = parseSelectionSet();
            if (selectionSet != null) {
              return FragmentDefinitionContext(
                FRAGMENT,
                NAME,
                ON,
                typeCondition,
                selectionSet,
              )..directives.addAll(dirs);
            } else {
              errors.add(
                SyntaxError(
                  'Expected selection set in fragment definition.',
                  typeCondition.span,
                ),
              );
              return null;
            }
          } else {
            errors.add(
              SyntaxError(
                'Expected type condition after "on" in fragment definition.',
                ON?.span,
              ),
            );
            return null;
          }
        } else {
          errors.add(
            SyntaxError(
              'Expected "on" after name "${NAME?.text}" in fragment definition.',
              NAME?.span,
            ),
          );
          return null;
        }
      } else {
        errors.add(
          SyntaxError(
            'Expected name after "fragment" in fragment definition.',
            FRAGMENT.span,
          ),
        );
        return null;
      }
    } else {
      return null;
    }
  }

  /// Parses a fragment spread, such as `...Name`, or returns `null`.
  FragmentSpreadContext? parseFragmentSpread() {
    var previous = current;
    if (next(TokenType.ELLIPSIS) && current != null) {
      var ELLIPSIS = current!;
      if (next(TokenType.NAME, exclude: ['on'])) {
        var NAME = current!;
        return FragmentSpreadContext(ELLIPSIS, NAME)
          ..directives.addAll(parseDirectives());
      } else {
        // Not a spread; step back so an inline fragment can be parsed.
        _index--;
        _current = previous;
        return null;
      }
    } else {
      return null;
    }
  }

  /// Parses an inline fragment, such as `... on Type { }`, or returns `null`.
  InlineFragmentContext? parseInlineFragment() {
    if (next(TokenType.ELLIPSIS) && current != null) {
      var ELLIPSIS = current!;
      Token? ON;
      TypeConditionContext? typeCondition;

      // The type condition is optional.
      if (nextName('on')) {
        ON = current!;
        typeCondition = parseTypeCondition();
        if (typeCondition == null) {
          errors.add(
            SyntaxError(
              'Missing type condition after "on" in inline fragment.',
              ON.span,
            ),
          );
          return null;
        }
      }

      var directives = parseDirectives();
      var selectionSet = parseSelectionSet();
      if (selectionSet != null) {
        return InlineFragmentContext(ELLIPSIS, ON, typeCondition, selectionSet)
          ..directives.addAll(directives);
      } else {
        errors.add(
          SyntaxError(
            'Missing selection set in inline fragment.',
            directives.isNotEmpty
                ? directives.last.span
                : typeCondition?.span ?? ELLIPSIS.span,
          ),
        );
        return null;
      }
    } else {
      return null;
    }
  }

  /// Parses a selection set, in braces, or returns `null`.
  ///
  /// An empty one is an error, but is returned, so that it is not also reported
  /// as missing.
  SelectionSetContext? parseSelectionSet() =>
      next(TokenType.LBRACE) && current != null
      ? _nested(() => _parseSelectionSetIn(current!))
      : null;

  SelectionSetContext? _parseSelectionSetIn(Token LBRACE) {
    var selections = <SelectionContext>[];
    var errorsBefore = errors.length;
    var selection = parseSelection();

    while (selection != null) {
      selections.add(selection);
      selection = parseSelection();
    }

    if (next(TokenType.RBRACE)) {
      if (selections.isEmpty && errors.length == errorsBefore) {
        errors.add(
          SyntaxError('A selection set cannot be empty.', LBRACE.span),
        );
      }
      return SelectionSetContext(LBRACE, current)
        ..selections.addAll(selections);
    } else {
      errors.add(
        SyntaxError(
          'Missing "}" after selection set.',
          selections.isEmpty ? LBRACE.span : selections.last.span,
        ),
      );
      return null;
    }
  }

  /// Parses a field, fragment spread or inline fragment, or returns `null`.
  SelectionContext? parseSelection() {
    var field = parseField();
    if (field != null) return SelectionContext(field);
    var fragmentSpread = parseFragmentSpread();
    if (fragmentSpread != null) return SelectionContext(null, fragmentSpread);
    var inlineFragment = parseInlineFragment();
    if (inlineFragment != null) {
      return SelectionContext(null, null, inlineFragment);
    } else {
      return null;
    }
  }

  /// Parses a field, with its arguments and selections, or returns `null`.
  FieldContext? parseField() {
    var fieldName = parseFieldName();
    if (fieldName != null) {
      var args = parseArguments();
      var directives = parseDirectives();
      var selectionSet = parseSelectionSet();
      return FieldContext(fieldName, selectionSet)
        ..arguments.addAll(args ?? <ArgumentContext>[])
        ..directives.addAll(directives);
    } else {
      return null;
    }
  }

  /// Parses the name of a field, with its alias if any, or returns `null`.
  FieldNameContext? parseFieldName() {
    if (next(TokenType.NAME) && current != null) {
      var NAME1 = current!;
      if (next(TokenType.COLON)) {
        var COLON = current!;
        if (next(TokenType.NAME)) {
          return FieldNameContext(null, AliasContext(NAME1, COLON, current!));
        } else {
          errors.add(
            SyntaxError('Missing name after colon in alias.', COLON.span),
          );
          return null;
        }
      } else {
        return FieldNameContext(NAME1);
      }
    } else {
      return null;
    }
  }

  /// Parses the variable definitions of an operation, or returns `null`.
  VariableDefinitionsContext? parseVariableDefinitions() {
    if (next(TokenType.LPAREN) && current != null) {
      var LPAREN = current!;
      var defs = <VariableDefinitionContext>[];
      var errorsBefore = errors.length;
      var def = parseVariableDefinition();

      while (def != null) {
        defs.add(def);
        def = parseVariableDefinition();
      }

      if (next(TokenType.RPAREN)) {
        if (defs.isEmpty && errors.length == errorsBefore) {
          errors.add(
            SyntaxError('Variable definitions cannot be empty.', LPAREN.span),
          );
        }
        return VariableDefinitionsContext(LPAREN, current)
          ..variableDefinitions.addAll(defs);
      } else {
        errors.add(
          SyntaxError('Missing ")" after variable definitions.', LPAREN.span),
        );
        return null;
      }
    } else {
      return null;
    }
  }

  /// Parses one definition, such as `$id: ID!`, or returns `null`.
  VariableDefinitionContext? parseVariableDefinition() {
    var variable = parseVariable();
    if (variable != null) {
      if (next(TokenType.COLON) && current != null) {
        var COLON = current!;
        var type = parseType();
        if (type != null) {
          var defaultValue = parseDefaultValue();
          return VariableDefinitionContext(variable, COLON, type, defaultValue)
            ..directives.addAll(parseDirectives());
        } else {
          errors.add(
            SyntaxError('Missing type in variable definition.', COLON.span),
          );
          return null;
        }
      } else {
        errors.add(
          SyntaxError('Missing ":" in variable definition.', variable.span),
        );
        return null;
      }
    } else {
      return null;
    }
  }

  /// Parses a type reference, such as `[Int!]!`, or returns `null`.
  TypeContext? parseType() {
    var name = parseTypeName();
    if (name != null) {
      return TypeContext(name, null, maybe(TokenType.EXCLAMATION));
    } else {
      var listType = parseListType();
      if (listType != null) {
        return TypeContext(null, listType, maybe(TokenType.EXCLAMATION));
      } else {
        return null;
      }
    }
  }

  /// Parses a list type, such as `[Int]`, or returns `null`.
  ListTypeContext? parseListType() =>
      next(TokenType.LBRACKET) && current != null
      ? _nested(() => _parseListTypeIn(current!))
      : null;

  ListTypeContext? _parseListTypeIn(Token LBRACKET) {
    var type = parseType();
    if (type != null) {
      if (next(TokenType.RBRACKET)) {
        return ListTypeContext(LBRACKET, type, current!);
      } else {
        errors.add(SyntaxError('Missing "]" in list type.', type.span));
        return null;
      }
    } else {
      errors.add(SyntaxError('Missing type after "[".', LBRACKET.span));
      return null;
    }
  }

  /// Parses any directives; returns an empty list if there are none.
  List<DirectiveContext> parseDirectives() {
    var out = <DirectiveContext>[];
    var d = parseDirective();
    while (d != null) {
      out.add(d);
      d = parseDirective();
    }

    return out;
  }

  /// Parses one directive, such as `@skip(if: true)`, or returns `null`.
  DirectiveContext? parseDirective() {
    if (next(TokenType.ARROBA) && current != null) {
      var ARROBA = current!;
      if (next(TokenType.NAME)) {
        var NAME = current!;

        if (next(TokenType.COLON)) {
          var COLON = current!;
          var val = parseInputValue();
          if (val != null) {
            return DirectiveContext(ARROBA, NAME, COLON, null, null, null, val);
          } else {
            errors.add(
              SyntaxError(
                'Missing value or variable in directive after colon.',
                COLON.span,
              ),
            );
            return null;
          }
        } else if (next(TokenType.LPAREN)) {
          var LPAREN = current!;
          var args = <ArgumentContext>[];
          var arg = parseArgument();

          while (arg != null) {
            args.add(arg);
            arg = parseArgument();
          }

          if (args.isNotEmpty) {
            if (next(TokenType.RPAREN)) {
              return DirectiveContext(
                ARROBA,
                NAME,
                null,
                LPAREN,
                current,
                args.first,
                null,
              )..arguments.addAll(args);
            } else {
              errors.add(SyntaxError('Missing \')\'', args.last.value.span));
              return null;
            }
          } else {
            errors.add(
              SyntaxError('Missing argument in directive.', LPAREN.span),
            );
            return null;
          }
        } else {
          return DirectiveContext(ARROBA, NAME, null, null, null, null, null);
        }
      } else {
        errors.add(SyntaxError('Missing name for directive.', ARROBA.span));
        return null;
      }
    } else {
      return null;
    }
  }

  /// Parses the arguments in parentheses.
  ///
  /// Returns an empty list if there are none, and `null` if they are malformed.
  List<ArgumentContext>? parseArguments() {
    if (next(TokenType.LPAREN) && current != null) {
      var LPAREN = current!;
      var out = <ArgumentContext>[];
      var errorsBefore = errors.length;
      var arg = parseArgument();

      while (arg != null) {
        out.add(arg);
        arg = parseArgument();
      }

      if (next(TokenType.RPAREN)) {
        if (out.isEmpty && errors.length == errorsBefore) {
          errors.add(
            SyntaxError('An argument list cannot be empty.', LPAREN.span),
          );
          return null;
        }
        return out;
      } else {
        errors.add(SyntaxError('Missing ")" in argument list.', LPAREN.span));
        return null;
      }
    } else {
      return [];
    }
  }

  /// Parses one argument, such as `id: 1`, or returns `null`.
  ArgumentContext? parseArgument() {
    if (next(TokenType.NAME) && current != null) {
      var NAME = current!;
      if (next(TokenType.COLON)) {
        var COLON = current!;
        var val = parseInputValue();
        if (val != null) {
          return ArgumentContext(NAME, COLON, val);
        } else {
          errors.add(
            SyntaxError('Missing value or variable in argument.', COLON.span),
          );
          return null;
        }
      } else {
        errors.add(
          SyntaxError('Missing colon after name in argument.', NAME.span),
        );
        return null;
      }
    } else {
      return null;
    }
  }

  /// Parses a variable reference, such as `$id`, or returns `null`.
  VariableContext? parseVariable() {
    if (next(TokenType.DOLLAR) && current != null) {
      var DOLLAR = current!;
      if (next(TokenType.NAME)) {
        return VariableContext(DOLLAR, current!);
      } else {
        errors.add(
          SyntaxError(
            'Missing name for variable; found a lone "\$" instead.',
            DOLLAR.span,
          ),
        );
        return null;
      }
    } else {
      return null;
    }
  }

  /// Parses a default value, such as `= 1`, or returns `null`.
  DefaultValueContext? parseDefaultValue() {
    if (next(TokenType.EQUALS) && current != null) {
      var EQUALS = current!;
      var value = parseInputValue();
      if (value != null && _hasVariable(value)) {
        errors.add(
          SyntaxError('A default value cannot use a variable.', value.span),
        );
        return null;
      } else if (value != null) {
        return DefaultValueContext(EQUALS, value);
      } else {
        errors.add(SyntaxError('Missing value after "=" sign.', EQUALS.span));
        return null;
      }
    } else {
      return null;
    }
  }

  static bool _hasVariable(InputValueContext value) => switch (value) {
    VariableContext() => true,
    ListValueContext(:var values) => values.any(_hasVariable),
    ObjectValueContext(:var fields) => fields.any((f) => _hasVariable(f.value)),
    _ => false,
  };

  /// Parses the type name after `on`, or returns `null`.
  TypeConditionContext? parseTypeCondition() {
    var name = parseTypeName();
    if (name != null) {
      return TypeConditionContext(name);
    } else {
      return null;
    }
  }

  /// Parses the name of a type, or returns `null`.
  TypeNameContext? parseTypeName() {
    if (next(TokenType.NAME)) {
      return TypeNameContext(current);
    } else {
      return null;
    }
  }

  /// Parses a variable or a literal of any kind, or returns `null`.
  InputValueContext? parseInputValue() {
    return (parseVariable() ??
            parseNumberValue() ??
            parseStringValue() ??
            parseBooleanValue() ??
            parseNullValue() ??
            parseEnumValue() ??
            parseListValue() ??
            parseObjectValue())
        as InputValueContext?;
  }

  /// Parses a string or block string, or returns `null`.
  StringValueContext? parseStringValue() =>
      next(TokenType.STRING) && current != null
      ? StringValueContext(current!)
      : (next(TokenType.BLOCK_STRING) && current != null
            ? StringValueContext(current!, isBlockString: true)
            : null);

  /// Parses a number, or returns `null`.
  NumberValueContext? parseNumberValue() =>
      next(TokenType.NUMBER) && current != null
      ? NumberValueContext(current!)
      : null;

  /// Parses `true` or `false`, or returns `null`.
  BooleanValueContext? parseBooleanValue() =>
      (nextName('true') || nextName('false') && current != null)
      ? BooleanValueContext(current!)
      : null;

  /// Parses an enum value, which is any name, or returns `null`.
  EnumValueContext? parseEnumValue() => next(TokenType.NAME) && current != null
      ? EnumValueContext(current!)
      : null;

  /// Parses a `null` literal, or returns `null`.
  NullValueContext? parseNullValue() =>
      nextName('null') && current != null ? NullValueContext(current!) : null;

  /// Parses a list, such as `[1, 2]`, or returns `null`.
  ListValueContext? parseListValue() =>
      next(TokenType.LBRACKET) && current != null
      ? _nested(() => _parseListValueIn(current!))
      : null;

  ListValueContext? _parseListValueIn(Token LBRACKET) {
    var lastSpan = LBRACKET.span;
    var values = <InputValueContext>[];
    var value = parseInputValue();

    while (value != null) {
      lastSpan = value.span;
      values.add(value);
      value = parseInputValue();
    }

    if (next(TokenType.RBRACKET) && current != null) {
      return ListValueContext(LBRACKET, current!)..values.addAll(values);
    } else {
      errors.add(SyntaxError('Unterminated list literal.', lastSpan));
      return null;
    }
  }

  /// Parses an input object, such as `{x: 1}`, or returns `null`.
  ObjectValueContext? parseObjectValue() =>
      next(TokenType.LBRACE) && current != null
      ? _nested(() => _parseObjectValueIn(current!))
      : null;

  ObjectValueContext? _parseObjectValueIn(Token LBRACE) {
    var lastSpan = LBRACE.span;
    var fields = <ObjectFieldContext>[];
    var field = parseObjectField();

    while (field != null) {
      fields.add(field);
      lastSpan = field.span;
      field = parseObjectField();
    }

    if (next(TokenType.RBRACE) && current != null) {
      return ObjectValueContext(LBRACE, fields, current!);
    } else {
      errors.add(SyntaxError('Unterminated object literal.', lastSpan));
      return null;
    }
  }

  /// Parses one field of an input object, such as `x: 1`, or returns `null`.
  ObjectFieldContext? parseObjectField() {
    if (next(TokenType.NAME) && current != null) {
      var NAME = current!;

      if (next(TokenType.COLON)) {
        var COLON = current!;
        var value = parseInputValue();

        if (value != null) {
          return ObjectFieldContext(NAME, COLON, value);
        } else {
          errors.add(SyntaxError('Missing value after ":".', COLON.span));
          return null;
        }
      } else {
        errors.add(
          SyntaxError(
            'Missing ":" after name "${NAME.span!.text}".',
            NAME.span,
          ),
        );
        return null;
      }
    } else {
      return null;
    }
  }
}
