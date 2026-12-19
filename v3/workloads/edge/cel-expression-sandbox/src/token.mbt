// CEL Token definitions and source span metadata

priv enum TokenKind {
  TokInt(Int64)
  TokUint(UInt64)
  TokDouble(Double)
  TokString(String)
  TokBytes(Array[Byte])
  TokBool(Bool)
  TokNull
  TokIdent(String)
  // Operators
  TokOr       // ||
  TokAnd      // &&
  TokEq       // ==
  TokNe       // !=
  TokLt       // <
  TokLe       // <=
  TokGt       // >
  TokGe       // >=
  TokIn       // in
  TokPlus     // +
  TokMinus    // -
  TokStar     // *
  TokSlash    // /
  TokPercent  // %
  TokBang     // !
  TokQuestion // ?
  TokColon    // :
  TokDot      // .
  TokComma    // ,
  // Delimiters
  TokLParen   // (
  TokRParen   // )
  TokLBracket // [
  TokRBracket // ]
  TokLBrace   // {
  TokRBrace   // }
  TokEof
}

priv struct Token {
  kind : TokenKind
  pos : Int
}
