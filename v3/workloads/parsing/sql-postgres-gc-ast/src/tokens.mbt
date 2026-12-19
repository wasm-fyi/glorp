pub struct Span {
  line : Int
  col : Int
  offset : Int
  len : Int
}

pub enum TokenKind {
  // Clauses & Query Keywords
  Select
  Distinct
  On
  From
  Where
  As
  With
  Recursive
  Materialized
  Not
  And
  Or
  In
  Is
  Null
  True
  False
  Case
  When
  Then
  Else
  End
  Cast
  Extract
  Coalesce
  Join
  Inner
  Left
  Right
  Full
  Outer
  Cross
  Lateral
  Using
  Ordinality
  Group
  By
  Having
  Window
  Over
  Partition
  Order
  Asc
  Desc
  Nulls
  First
  Last
  Rows
  Range
  Groups
  Between
  Unbounded
  Preceding
  Following
  Current
  Row
  Exclude
  Ties
  No
  Others
  Filter
  Limit
  Offset
  Fetch
  Next
  Only
  For
  Update
  Share
  Skip
  Locked
  Union
  Intersect
  Except
  All
  // DML
  Insert
  Into
  Values
  Conflict
  Do
  Nothing
  Set
  Returning
  Delete
  // DDL
  Create
  Table
  If
  Exists
  Temp
  Index
  Unique
  Concurrently
  Include
  Alter
  Add
  Drop
  Column
  Constraint
  Primary
  Key
  References
  Check
  Default
  Generated
  Always
  Stored
  Rename
  To
  Like
  Ilike
  Similar
  ArrayKw
  // Literals & Identifiers
  Ident(String)
  QuotedIdent(String)
  IntLit(Int64)
  FloatLit(String)
  StrLit(String)
  Param(Int)
  // PostgreSQL & JSONB Operators
  Arrow          // ->
  ArrowText      // ->>
  HashArrow      // #>
  HashArrowText  // #>>
  JsonContains   // @>
  JsonContained  // <@
  JsonExists     // ?
  JsonExistsAny  // ?|
  JsonExistsAll  // ?&
  Concat         // ||
  TypeCast       // ::
  RegexMatch     // ~
  RegexIMatch    // ~*
  RegexNotMatch  // !~
  Eq             // =
  Neq            // != or <>
  Lt             // <
  Lte            // <=
  Gt             // >
  Gte            // >=
  Plus           // +
  Minus          // -
  Star           // *
  Slash          // /
  Percent        // %
  Caret          // ^
  // Punctuation
  LParen
  RParen
  LBracket
  RBracket
  Comma
  Dot
  Semicolon
  Colon
  Eof
}

pub struct Token {
  kind : TokenKind
  span : Span
}

pub suberror SqlParseError {
  LexError(Int, Int, String)
  UnexpectedToken(Int, Int, String)
  ExpectedExpr(Int, Int)
  InvalidWindowFrame(Int, Int)
  InvalidClause(Int, Int, String)
}

fn ascii_upper(s : String) -> String {
  let buf = StringBuilder(capacity=s.length())
  let n = s.length()
  let mut i = 0
  while i < n {
    let c = s.unsafe_get(i).to_int()
    if c >= 97 && c <= 122 {
      buf.write_char((c - 32).unsafe_to_char())
    } else {
      buf.write_char(c.unsafe_to_char())
    }
    i = i + 1
  }
  buf.to_string()
}

pub fn keyword_or_ident(raw : String) -> TokenKind {
  match ascii_upper(raw) {
    "SELECT" => Select
    "DISTINCT" => Distinct
    "ON" => On
    "FROM" => From
    "WHERE" => Where
    "AS" => As
    "WITH" => With
    "RECURSIVE" => Recursive
    "MATERIALIZED" => Materialized
    "NOT" => Not
    "AND" => And
    "OR" => Or
    "IN" => In
    "IS" => Is
    "NULL" => Null
    "TRUE" => True
    "FALSE" => False
    "CASE" => Case
    "WHEN" => When
    "THEN" => Then
    "ELSE" => Else
    "END" => End
    "CAST" => Cast
    "EXTRACT" => Extract
    "COALESCE" => Coalesce
    "JOIN" => Join
    "INNER" => Inner
    "LEFT" => Left
    "RIGHT" => Right
    "FULL" => Full
    "OUTER" => Outer
    "CROSS" => Cross
    "LATERAL" => Lateral
    "USING" => Using
    "ORDINALITY" => Ordinality
    "GROUP" => Group
    "BY" => By
    "HAVING" => Having
    "WINDOW" => Window
    "OVER" => Over
    "PARTITION" => Partition
    "ORDER" => Order
    "ASC" => Asc
    "DESC" => Desc
    "NULLS" => Nulls
    "FIRST" => First
    "LAST" => Last
    "ROWS" => Rows
    "RANGE" => Range
    "GROUPS" => Groups
    "BETWEEN" => Between
    "UNBOUNDED" => Unbounded
    "PRECEDING" => Preceding
    "FOLLOWING" => Following
    "CURRENT" => Current
    "ROW" => Row
    "EXCLUDE" => Exclude
    "TIES" => Ties
    "NO" => No
    "OTHERS" => Others
    "FILTER" => Filter
    "LIMIT" => Limit
    "OFFSET" => Offset
    "FETCH" => Fetch
    "NEXT" => Next
    "ONLY" => Only
    "FOR" => For
    "UPDATE" => Update
    "SHARE" => Share
    "SKIP" => Skip
    "LOCKED" => Locked
    "UNION" => Union
    "INTERSECT" => Intersect
    "EXCEPT" => Except
    "ALL" => All
    "INSERT" => Insert
    "INTO" => Into
    "VALUES" => Values
    "CONFLICT" => Conflict
    "DO" => Do
    "NOTHING" => Nothing
    "SET" => Set
    "RETURNING" => Returning
    "DELETE" => Delete
    "CREATE" => Create
    "TABLE" => Table
    "IF" => If
    "EXISTS" => Exists
    "TEMP" | "TEMPORARY" => Temp
    "INDEX" => Index
    "UNIQUE" => Unique
    "CONCURRENTLY" => Concurrently
    "INCLUDE" => Include
    "ALTER" => Alter
    "ADD" => Add
    "DROP" => Drop
    "COLUMN" => Column
    "CONSTRAINT" => Constraint
    "PRIMARY" => Primary
    "KEY" => Key
    "REFERENCES" => References
    "CHECK" => Check
    "DEFAULT" => Default
    "GENERATED" => Generated
    "ALWAYS" => Always
    "STORED" => Stored
    "RENAME" => Rename
    "TO" => To
    "LIKE" => Like
    "ILIKE" => Ilike
    "SIMILAR" => Similar
    "ARRAY" => ArrayKw
    _ => Ident(raw)
  }
}
