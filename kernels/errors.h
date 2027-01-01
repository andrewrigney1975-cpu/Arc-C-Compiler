// Error codes and messages. '%' stands for the text of the offending token.
#define ERRORS(X) \
    X(E_UNEXPECTED, "unexpected '%'") \
    X(E_SEMI, "expected ';' before '%'") \
    X(E_RPAREN, "expected ')' before '%'") \
    X(E_RBRACKET, "expected ']' before '%'") \
    X(E_RBRACE, "expected '}' before '%'") \
    X(E_LPAREN, "expected '(' before '%'") \
    X(E_COLON, "expected ':' before '%'") \
    X(E_WHILE, "expected 'while' before '%'") \
    X(E_EXPR, "expected an expression before '%'") \
    X(E_TYPE, "expected a type before '%'") \
    X(E_NAME, "expected a name before '%'") \
    X(E_CONST, "invalid numeric constant '%'") \
    X(E_RANGE, "integer constant '%' is too large") \
    X(E_UNDECLARED, "'%' is not declared") \
    X(E_NOT_TYPE, "'%' is not a type") \
    X(E_REDEFINED, "redefinition of '%'") \
    X(E_UNDEFINED, "undefined symbol '%'") \
    X(E_LVALUE, "'%' needs something it can assign to") \
    X(E_OPERANDS, "invalid operands for '%'") \
    X(E_CONVERT, "cannot convert to the type needed before '%'") \
    X(E_NOT_FUNC, "called object is not a function at '%'") \
    X(E_FEW_ARGS, "too few arguments at '%'") \
    X(E_MANY_ARGS, "too many arguments at '%'") \
    X(E_BREAK, "'%' is not inside a loop or switch") \
    X(E_LABEL, "label '%' is not defined") \
    X(E_RETURN, "return value does not match the function type at '%'") \
    X(E_UNSUPPORTED, "'%' is not supported here yet") \
    X(E_SIZE, "invalid size before '%'") \
    X(E_NOT_CONST, "'%' starts a value that is not constant") \
    X(E_INIT, "invalid initialiser at '%'") \
    X(E_EXCESS, "too many values in the initialiser at '%'") \
    X(E_INCOMPLETE, "the type of '%' is incomplete") \
    X(E_MEMBER, "no member named '%'") \
    X(E_TOO_LONG, "this initialiser is too long for its shape at '%': give every element its own braces") \
    X(E_TOO_COMPLEX, "declaration is too complex at '%'") \
    X(E_NO_MAIN, "undefined symbol 'main'") \
    X(E_DIRECTIVE, "unknown directive '%'") \
    X(E_MACRO_NAME, "expected a macro name at '%'") \
    X(E_ELSE, "'%' comes after #else") \
    X(E_INCLUDE, "cannot find the file '%'") \
    X(E_INCLUDE_NAME, "expected a file name before '%'") \
    X(E_INCLUDE_DEPTH, "headers are nested too deeply at '%'") \
    X(E_ENDIF, "'%' has no matching #endif") \
    X(E_NO_IF, "'%' has no matching #if") \
    X(E_ERROR, "#error %") \
    X(E_CONDITION, "invalid condition at '%'") \
    X(E_ZERO, "division by zero at '%'") \
    X(E_MACRO, "invalid macro definition at '%'") \
    X(E_MACRO_END, "the arguments of macro '%' have no closing ')'") \
    X(E_MACRO_FEW, "too few arguments for macro '%'") \
    X(E_MACRO_MANY, "too many arguments for macro '%'") \
    X(E_PASTE, "'##' in macro '%' does not form a valid token") \
    X(E_MACRO_SIZE, "macro '%' expands to too much text") \
    X(E_PACK, "invalid #pragma pack at '%'") \
    X(E_PACK_DEPTH, "#pragma pack(push) is nested too deeply at '%'") \
    X(E_ASSERT, "static assertion failed") \
    X(E_ASSERT_TEXT, "static assertion failed: %") \
    X(E_GENERIC, "no association in _Generic matches the type of '%'") \
    X(E_GENERIC_TWICE, "two associations in _Generic match the type of '%'") \
    X(E_READ_ONLY, "'%' would change something that is const") \
    X(E_INEXACT, "the type of '%' cannot hold its value exactly") \
    X(E_BITINT, "a _BitInt has 1 to 64 bits, or at least 2 if it is signed; at '%'") \
    X(E_ALIGN, "invalid alignment for '%'") \
    X(E_PRAGMA, "#pragma pack inside '%' is not supported yet")
#define X(code, text) code,
enum { E_NONE, ERRORS(X) };
#undef X
