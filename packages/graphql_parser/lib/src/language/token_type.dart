/// The kinds of `Token`.
enum TokenType {
  /// `@`
  ARROBA,

  /// `:`
  COLON,

  /// `,`; never returned by `scan`, which skips commas.
  COMMA,

  /// `$`
  DOLLAR,

  /// `...`
  ELLIPSIS,

  /// `=`
  EQUALS,

  /// `!`
  EXCLAMATION,

  /// `{`
  LBRACE,

  /// `}`
  RBRACE,

  /// `[`
  LBRACKET,

  /// `]`
  RBRACKET,

  /// `(`
  LPAREN,

  /// `)`
  RPAREN,

  // Note: these are *not* reserved names.
  // FRAGMENT,
  // MUTATION,
  // SUBSCRIPTION,
  // ON,
  // QUERY,
  // NULL
  // BOOLEAN,
  /// An integer or a float.
  NUMBER,

  /// A string in `"`.
  STRING,

  /// A block string in `"""`.
  BLOCK_STRING,

  /// A name; keywords, such as `query` and `true`, are names too.
  NAME,
}
