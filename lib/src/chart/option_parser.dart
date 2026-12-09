/// Parses an option string into a `Map` that `EChartsChart` can consume directly.
///
/// Supports the **static subset of JS object literals** common in front-end code (parse only, never executes JS):
///
/// ```text
/// {"xAxis": {"type": "category"}, "series": []}
/// var option = {...};
/// let option = {...};
/// const option = {...};
/// option = {...};
/// myChart.setOption({...});
/// ```
///
/// Grammar scope:
///
/// - Strings: double / single quotes; supports `\\'`, `\\"`, `\\\\`, `\\n`, `\\t`, `\\r`,
///   `\\b`, `\\f`, `\\uXXXX` (as well as `\\u{...}`, `\\xNN`). Backtick template literals
///   without `${}` interpolation are parsed as plain strings; those with interpolation raise an error.
/// - Keys: double / single quoted strings, unquoted identifiers (ASCII letters, `$`, `_`,
///   digits), or numbers.
/// - Values: strings, numbers (integers, decimals, negatives, exponents, hex), `true` / `false` /
///   `null`, `undefined` (mapped to `null`), objects, arrays.
/// - Comments: `// ...` and `/* ... */`.
/// - Trailing commas are allowed at the end of objects / arrays.
///
/// Not supported (throws [FormatException]): functions and arrow functions, `new`
/// expressions such as `new Date(...)`, arbitrary JS expressions (e.g. `1 + 2`,
/// `.map(...)`), identifier references (e.g. `someVar`), template literal
/// interpolation `${...}`, and top-level arrays / scalars. Error messages
/// uniformly start with
/// "Only static object literals are supported; functions / JS expressions are not supported, please convert them to static values first".
///
/// Parsing uses a lexer + recursive descent; `{}` and commas inside strings
/// and comments do not disturb object boundaries.
abstract final class EChartsOptionParser {
  /// Parses the option object in [source].
  ///
  /// Nested objects in the returned [Map] are also `Map<String, dynamic>`,
  /// and nested arrays are `List<dynamic>`.
  ///
  /// Throws [FormatException] when the input is not an object literal, is
  /// syntactically invalid, or contains functions / JS expressions.
  static Map<String, dynamic> parse(String source) {
    final List<_Token> tokens = _Lexer(source).tokenize();
    return _LiteralParser(source, tokens).parseDocument();
  }

  /// The tolerant variant of [parse]: returns `null` on failure instead of throwing.
  static Map<String, dynamic>? tryParse(String source) {
    try {
      return parse(source);
    } on FormatException {
      return null;
    }
  }

  static const String _messagePrefix = 'Only static object literals are supported; functions / JS expressions are not supported, please convert them to static values first.';
}

enum _TokenType {
  leftBrace,
  rightBrace,
  leftBracket,
  rightBracket,
  leftParen,
  rightParen,
  colon,
  comma,
  semicolon,
  equals,
  arrow,
  dot,
  plus,
  minus,
  string,
  number,
  identifier,
  endOfFile,
}

final class _Token {
  const _Token(this.type, this.offset, {this.lexeme = '', this.value});

  final _TokenType type;
  final int offset;
  final String lexeme;
  final Object? value;

  @override
  String toString() => lexeme.isEmpty ? type.name : lexeme;
}

final class _Lexer {
  _Lexer(this.source);

  final String source;
  final List<_Token> _tokens = <_Token>[];
  int index = 0;

  List<_Token> tokenize() {
    while (true) {
      _skipTrivia();
      if (index >= source.length) {
        _tokens.add(_Token(_TokenType.endOfFile, source.length));
        return _tokens;
      }
      final int start = index;
      final int code = source.codeUnitAt(index);
      switch (code) {
        case 0x7B: // {
          _punct(_TokenType.leftBrace, start);
          break;
        case 0x7D: // }
          _punct(_TokenType.rightBrace, start);
          break;
        case 0x5B: // [
          _punct(_TokenType.leftBracket, start);
          break;
        case 0x5D: // ]
          _punct(_TokenType.rightBracket, start);
          break;
        case 0x28: // (
          _punct(_TokenType.leftParen, start);
          break;
        case 0x29: // )
          _punct(_TokenType.rightParen, start);
          break;
        case 0x3A: // :
          _punct(_TokenType.colon, start);
          break;
        case 0x2C: // ,
          _punct(_TokenType.comma, start);
          break;
        case 0x3B: // ;
          _punct(_TokenType.semicolon, start);
          break;
        case 0x2B: // +
          _punct(_TokenType.plus, start);
          break;
        case 0x2D: // -
          _punct(_TokenType.minus, start);
          break;
        case 0x2E: // .
          if (_isDigitAt(index + 1)) {
            _readNumber();
          } else {
            _punct(_TokenType.dot, start);
          }
          break;
        case 0x3D: // =
          if (index + 1 < source.length &&
              source.codeUnitAt(index + 1) == 0x3E) {
            index += 2;
            _tokens.add(_Token(_TokenType.arrow, start, lexeme: '=>'));
          } else {
            _punct(_TokenType.equals, start);
          }
          break;
        case 0x22: // "
        case 0x27: // '
          _readString(code);
          break;
        case 0x60: // `
          _readTemplate(start);
          break;
        case 0x2F: // /
          _error('Regular expressions and the division operator are not supported; use `//` or `/* */` for comments.', start);
        default:
          if (_isDigitCode(code)) {
            _readNumber();
          } else if (_isIdentifierStartCode(code)) {
            _readIdentifier();
          } else {
            _error(
              'Unrecognized character `${String.fromCharCode(code)}`.',
              start,
            );
          }
      }
    }
  }

  void _punct(_TokenType type, int start) {
    index++;
    _tokens.add(_Token(
      type,
      start,
      lexeme: source.substring(start, index),
    ));
  }

  void _skipTrivia() {
    while (index < source.length) {
      final int code = source.codeUnitAt(index);
      if (_isWhitespaceCode(code)) {
        index++;
        continue;
      }
      if (code == 0x2F && index + 1 < source.length) {
        final int next = source.codeUnitAt(index + 1);
        if (next == 0x2F) {
          index += 2;
          while (index < source.length) {
            final int inner = source.codeUnitAt(index);
            if (inner == 0x0A || inner == 0x0D) break;
            index++;
          }
          continue;
        }
        if (next == 0x2A) {
          final int end = source.indexOf('*/', index + 2);
          if (end < 0) {
            _error('Block comment is not closed (missing `*/`).', index);
          }
          index = end + 2;
          continue;
        }
      }
      break;
    }
  }

  void _readString(int quote) {
    final int start = index;
    index++;
    final StringBuffer buffer = StringBuffer();
    while (index < source.length) {
      final int code = source.codeUnitAt(index);
      if (code == quote) {
        index++;
        _tokens.add(_Token(
          _TokenType.string,
          start,
          lexeme: source.substring(start, index),
          value: buffer.toString(),
        ));
        return;
      }
      if (code == 0x5C) {
        index++;
        _readEscape(buffer);
        continue;
      }
      if (code == 0x0A || code == 0x0D) {
        _error('String is not closed (missing closing quote).', start);
      }
      buffer.writeCharCode(code);
      index++;
    }
    _error('String is not closed (missing closing quote).', start);
  }

  void _readTemplate(int start) {
    index++;
    final StringBuffer buffer = StringBuffer();
    while (index < source.length) {
      final int code = source.codeUnitAt(index);
      if (code == 0x60) {
        index++;
        _tokens.add(_Token(
          _TokenType.string,
          start,
          lexeme: source.substring(start, index),
          value: buffer.toString(),
        ));
        return;
      }
      if (code == 0x5C) {
        index++;
        _readEscape(buffer);
        continue;
      }
      if (code == 0x24 &&
          index + 1 < source.length &&
          source.codeUnitAt(index + 1) == 0x7B) {
        _error(
          r'Template literals containing `${...}` interpolation are not supported; please use a static string instead.',
          start,
        );
      }
      buffer.writeCharCode(code);
      index++;
    }
    _error('Template literal is not closed (missing closing backtick).', start);
  }

  void _readEscape(StringBuffer buffer) {
    if (index >= source.length) {
      _error('Incomplete string escape.', index);
    }
    final int code = source.codeUnitAt(index);
    index++;
    switch (code) {
      case 0x6E: // n
        buffer.write('\n');
        return;
      case 0x74: // t
        buffer.write('\t');
        return;
      case 0x72: // r
        buffer.write('\r');
        return;
      case 0x62: // b
        buffer.write('\b');
        return;
      case 0x66: // f
        buffer.write('\f');
        return;
      case 0x76: // v
        buffer.write('\v');
        return;
      case 0x30: // 0
        buffer.write('\u0000');
        return;
      case 0x0A: // line continuation
        return;
      case 0x0D: // line continuation
        if (index < source.length && source.codeUnitAt(index) == 0x0A) {
          index++;
        }
        return;
      case 0x78: // x
        _readHexEscape(buffer, digits: 2, label: r'\x');
        return;
      case 0x75: // u
        _readUnicodeEscape(buffer);
        return;
      default:
        // JS semantics: an unknown escape keeps the escaped character itself.
        buffer.writeCharCode(code);
        return;
    }
  }

  void _readUnicodeEscape(StringBuffer buffer) {
    if (index < source.length && source.codeUnitAt(index) == 0x7B) {
      final int close = source.indexOf('}', index + 1);
      if (close < 0) {
        _error(r'Unicode escape is missing `}`.', index);
      }
      final String hex = source.substring(index + 1, close);
      final int? value = hex.isEmpty ? null : int.tryParse(hex, radix: 16);
      if (value == null || value > 0x10FFFF) {
        _error(r'Invalid Unicode escape.', index);
      }
      buffer.write(String.fromCharCode(value));
      index = close + 1;
      return;
    }
    _readHexEscape(buffer, digits: 4, label: 'Unicode');
  }

  void _readHexEscape(
    StringBuffer buffer, {
    required int digits,
    required String label,
  }) {
    if (index + digits > source.length) {
      _error('$label escape requires $digits hex digits.', index);
    }
    final String hex = source.substring(index, index + digits);
    final int? value = int.tryParse(hex, radix: 16);
    if (value == null) {
      _error('$label escape requires $digits hex digits.', index);
    }
    buffer.writeCharCode(value);
    index += digits;
  }

  void _readIdentifier() {
    final int start = index;
    index++;
    while (index < source.length &&
        _isIdentifierPartCode(source.codeUnitAt(index))) {
      index++;
    }
    _tokens.add(_Token(
      _TokenType.identifier,
      start,
      lexeme: source.substring(start, index),
    ));
  }

  void _readNumber() {
    final int start = index;
    var isDouble = false;
    if (source.codeUnitAt(index) == 0x2E) {
      isDouble = true;
      index++;
      _consumeDigits();
      _readExponentIfPresent();
    } else if (source.codeUnitAt(index) == 0x30 &&
        index + 1 < source.length &&
        (source.codeUnitAt(index + 1) == 0x78 ||
            source.codeUnitAt(index + 1) == 0x58)) {
      index += 2;
      final int digitsStart = index;
      while (
          index < source.length && _isHexDigitCode(source.codeUnitAt(index))) {
        index++;
      }
      if (index == digitsStart) {
        _error('Hex number is missing its digits.', start);
      }
      final int hexValue;
      try {
        hexValue = int.parse(
          source.substring(digitsStart, index),
          radix: 16,
        );
      } on FormatException {
        _error('Hex number is out of the supported range.', start);
      }
      _tokens.add(_Token(
        _TokenType.number,
        start,
        lexeme: source.substring(start, index),
        value: hexValue,
      ));
      return;
    } else {
      _consumeDigits();
      if (index < source.length && source.codeUnitAt(index) == 0x2E) {
        isDouble = true;
        index++;
        _consumeDigits();
      }
      if (_readExponentIfPresent()) {
        isDouble = true;
      }
    }

    final String raw = source.substring(start, index);
    final num value;
    try {
      value = isDouble ? double.parse(_normalizeDouble(raw)) : int.parse(raw);
    } on FormatException {
      _error('Number literal cannot be parsed.', start);
    }
    _tokens.add(_Token(
      _TokenType.number,
      start,
      lexeme: raw,
      value: value,
    ));
  }

  bool _readExponentIfPresent() {
    if (index >= source.length) return false;
    final int code = source.codeUnitAt(index);
    if (code != 0x65 && code != 0x45) return false;
    index++;
    if (index < source.length) {
      final int sign = source.codeUnitAt(index);
      if (sign == 0x2B || sign == 0x2D) index++;
    }
    final int digitsStart = index;
    _consumeDigits();
    if (index == digitsStart) {
      _error('Exponent is missing its digits.', digitsStart);
    }
    return true;
  }

  void _consumeDigits() {
    while (index < source.length && _isDigitCode(source.codeUnitAt(index))) {
      index++;
    }
  }

  bool _isDigitAt(int at) =>
      at < source.length && _isDigitCode(source.codeUnitAt(at));

  Never _error(String detail, [int? offset]) {
    throw FormatException(
      '${EChartsOptionParser._messagePrefix}$detail',
      source,
      offset ?? index,
    );
  }
}

final class _LiteralParser {
  _LiteralParser(this.source, this.tokens);

  final String source;
  final List<_Token> tokens;
  int index = 0;

  _Token get _current => _tokenAt(index);

  _Token _tokenAt(int at) =>
      at >= 0 && at < tokens.length ? tokens[at] : tokens.last;

  Map<String, dynamic> parseDocument() {
    if (_current.type == _TokenType.endOfFile) {
      _fail('Input is empty.');
    }

    if (_current.type == _TokenType.leftBrace) {
      final Map<String, dynamic> option = _parseObject();
      _expectTail();
      return option;
    }

    final int? assignmentStart = _assignmentValueStart();
    if (assignmentStart != null) {
      index = assignmentStart;
      if (_current.type != _TokenType.leftBrace) {
        _fail(
          'The right-hand side of the assignment must be an object literal; functions, arrow functions, new expressions, '
          'identifier references and other JS expressions must be converted to static values first.',
        );
      }
      final Map<String, dynamic> option = _parseObject();
      _expectTail();
      return option;
    }

    final int? setOptionStart = _setOptionArgumentStart();
    if (setOptionStart != null) {
      index = setOptionStart;
      if (_current.type != _TokenType.leftBrace) {
        _fail('The argument of setOption(...) must be an object literal; functions and JS expressions are not supported.');
      }
      final Map<String, dynamic> option = _parseObject();
      _expectTail(requiresCloseParen: true);
      return option;
    }

    _fail(_topLevelDetail());
  }

  /// Matches `[var|let|const] variable[.path] =` and returns the token index after `=`.
  int? _assignmentValueStart() {
    var at = 0;
    if (_isIdentifierAt(at, 'var') ||
        _isIdentifierAt(at, 'let') ||
        _isIdentifierAt(at, 'const')) {
      at++;
    }
    if (!_isIdentifierAt(at)) return null;
    at++;
    while (_tokenAt(at).type == _TokenType.dot) {
      if (!_isIdentifierAt(at + 1)) return null;
      at += 2;
    }
    if (_tokenAt(at).type != _TokenType.equals) return null;
    return at + 1;
  }

  /// Matches `[receiver.]setOption(` and returns the token index after `(`.
  int? _setOptionArgumentStart() {
    if (!_isIdentifierAt(0)) return null;
    var at = 0;
    while (true) {
      if (!_isIdentifierAt(at)) return null;
      if (_tokenAt(at).lexeme == 'setOption' &&
          _tokenAt(at + 1).type == _TokenType.leftParen) {
        return at + 2;
      }
      if (_tokenAt(at + 1).type != _TokenType.dot) return null;
      at += 2;
    }
  }

  bool _isIdentifierAt(int at, [String? text]) {
    final _Token token = _tokenAt(at);
    return token.type == _TokenType.identifier &&
        (text == null || token.lexeme == text);
  }

  void _expectTail({bool requiresCloseParen = false}) {
    if (requiresCloseParen) {
      if (_current.type != _TokenType.rightParen) {
        _fail('The setOption(...) call is not closed properly: missing `)` or extra arguments.');
      }
      index++;
    }
    if (_current.type == _TokenType.semicolon) {
      index++;
    }
    if (_current.type != _TokenType.endOfFile) {
      _fail('Extra content after the object: `${_snippet(_current.offset)}`.');
    }
  }

  String _topLevelDetail() {
    final _Token token = _current;
    switch (token.type) {
      case _TokenType.leftBracket:
        return 'The top level must be an object literal, not an array.';
      case _TokenType.string:
      case _TokenType.number:
        return 'The top level must be an object literal, not a scalar such as a string or number.';
      case _TokenType.identifier:
        if (token.lexeme == 'var' ||
            token.lexeme == 'let' ||
            token.lexeme == 'const') {
          return '`${token.lexeme}` must be followed by an object assignment of the form "variable = { ... }".';
        }
        if (token.lexeme == 'true' ||
            token.lexeme == 'false' ||
            token.lexeme == 'null' ||
            token.lexeme == 'undefined') {
          return 'The top level must be an object literal, not a scalar.';
        }
        if (token.lexeme == 'function') {
          return 'Function literals are not supported.';
        }
        return 'No object literal found; identifier reference `${token.lexeme}` is not supported.';
      default:
        return 'No object literal found; only objects, variable assignments, or a setOption(...) wrapper are accepted.';
    }
  }

  Map<String, dynamic> _parseObject() {
    if (_current.type != _TokenType.leftBrace) {
      _fail('An object must start with `{`.');
    }
    index++;
    final Map<String, dynamic> result = <String, dynamic>{};
    if (_current.type == _TokenType.rightBrace) {
      index++;
      return result;
    }
    while (true) {
      final String key = _parseKey();
      if (_current.type != _TokenType.colon) {
        _fail('Missing `:` after object key `$key`.');
      }
      index++;
      result[key] = _parseValue();
      if (_current.type == _TokenType.comma) {
        index++;
        if (_current.type == _TokenType.rightBrace) {
          index++;
          return result;
        }
        if (_current.type == _TokenType.endOfFile) {
          _fail('Object is not closed (missing `}`).');
        }
        continue;
      }
      if (_current.type == _TokenType.rightBrace) {
        index++;
        return result;
      }
      _fail('Missing `,` between object members, or the object is not closed.');
    }
  }

  String _parseKey() {
    final _Token token = _current;
    if (token.type == _TokenType.string) {
      index++;
      return token.value! as String;
    }
    if (token.type == _TokenType.identifier) {
      index++;
      return token.lexeme;
    }
    if (token.type == _TokenType.number) {
      index++;
      return _numberAsKey(token.value! as num);
    }
    _fail(
      'An object key must be a string, identifier, or number, but got `${_tokenLabel(token)}`.',
      token.offset,
    );
  }

  List<dynamic> _parseArray() {
    if (_current.type != _TokenType.leftBracket) {
      _fail('An array must start with `[`.');
    }
    index++;
    final List<dynamic> result = <dynamic>[];
    if (_current.type == _TokenType.rightBracket) {
      index++;
      return result;
    }
    while (true) {
      result.add(_parseValue());
      if (_current.type == _TokenType.comma) {
        index++;
        if (_current.type == _TokenType.rightBracket) {
          index++;
          return result;
        }
        if (_current.type == _TokenType.endOfFile) {
          _fail('Array is not closed (missing `]`).');
        }
        continue;
      }
      if (_current.type == _TokenType.rightBracket) {
        index++;
        return result;
      }
      _fail('Missing `,` between array elements, or the array is not closed.');
    }
  }

  Object? _parseValue() {
    final _Token token = _current;
    switch (token.type) {
      case _TokenType.string:
        index++;
        return token.value;
      case _TokenType.number:
        index++;
        return token.value;
      case _TokenType.leftBrace:
        return _parseObject();
      case _TokenType.leftBracket:
        return _parseArray();
      case _TokenType.minus:
        index++;
        final _Token number = _current;
        if (number.type != _TokenType.number) {
          _fail('A minus sign must be followed by a number literal.', number.offset);
        }
        index++;
        final num value = number.value! as num;
        return value is int ? -value : -(value as double);
      case _TokenType.identifier:
        return _parseIdentifierValue(token);
      case _TokenType.arrow:
        _fail('Arrow functions (=>) are not supported.', token.offset);
      case _TokenType.leftParen:
        _fail('Parenthesized expressions, function calls, and arrow functions are not supported.', token.offset);
      case _TokenType.plus:
        _fail('Unary `+` and JS expressions (e.g. `1 + 2`) are not supported.', token.offset);
      case _TokenType.equals:
        _fail('Assignments and JS expressions are not supported.', token.offset);
      default:
        _fail('Unsupported value `${_tokenLabel(token)}`.', token.offset);
    }
  }

  Object? _parseIdentifierValue(_Token token) {
    index++;
    switch (token.lexeme) {
      case 'true':
        return true;
      case 'false':
        return false;
      case 'null':
        return null;
      case 'undefined':
        return null;
      case 'function':
        _fail('Function literals are not supported.', token.offset);
      case 'new':
        _fail('new expressions (e.g. new Date(...)) are not supported.', token.offset);
      default:
        _fail(
          'Identifier reference `${token.lexeme}` is not supported; please use a static literal instead.',
          token.offset,
        );
    }
  }

  String _numberAsKey(num value) {
    if (value is double &&
        value.isFinite &&
        value == value.truncateToDouble()) {
      return value.toInt().toString();
    }
    return value.toString();
  }

  String _tokenLabel(_Token token) {
    if (token.type == _TokenType.endOfFile) {
      return 'end of file';
    }
    if (token.type == _TokenType.string) {
      return 'string ${token.lexeme}';
    }
    return token.lexeme;
  }

  String _snippet(int offset) {
    final String rest =
        source.substring(offset).replaceAll(RegExp(r'\s+'), ' ').trim();
    if (rest.length <= 40) return rest;
    return '${rest.substring(0, 40)}…';
  }

  Never _fail(String detail, [int? offset]) {
    throw FormatException(
      '${EChartsOptionParser._messagePrefix}$detail',
      source,
      offset ?? _current.offset,
    );
  }
}

bool _isDigitCode(int code) => code >= 0x30 && code <= 0x39;

bool _isHexDigitCode(int code) =>
    _isDigitCode(code) ||
    (code >= 0x41 && code <= 0x46) ||
    (code >= 0x61 && code <= 0x66);

bool _isIdentifierStartCode(int code) =>
    (code >= 0x41 && code <= 0x5A) ||
    (code >= 0x61 && code <= 0x7A) ||
    code == 0x5F ||
    code == 0x24;

bool _isIdentifierPartCode(int code) =>
    _isIdentifierStartCode(code) || _isDigitCode(code);

bool _isWhitespaceCode(int code) =>
    code == 0x20 ||
    code == 0x09 ||
    code == 0x0A ||
    code == 0x0D ||
    code == 0x0B ||
    code == 0x0C ||
    code == 0xFEFF;

String _normalizeDouble(String raw) {
  var text = raw;
  if (text.startsWith('.')) {
    text = '0$text';
  }
  final int dot = text.indexOf('.');
  if (dot >= 0 &&
      (dot + 1 == text.length || !_isDigitCode(text.codeUnitAt(dot + 1)))) {
    text = '${text.substring(0, dot + 1)}0${text.substring(dot + 1)}';
  }
  return text;
}
