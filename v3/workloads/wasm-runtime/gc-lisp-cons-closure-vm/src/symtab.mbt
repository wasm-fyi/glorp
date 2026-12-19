// Interned Symbol Table with pre-registered R5RS special form IDs for O(1) dispatch.

pub struct SymbolTable {
  to_id : @hashmap.HashMap[String, Int]
  to_name : Array[String]
  // Pre-interned special form & syntax keyword IDs
  sym_quote : Int
  sym_quasiquote : Int
  sym_unquote : Int
  sym_unquote_splicing : Int
  sym_if : Int
  sym_cond : Int
  sym_else : Int
  sym_and : Int
  sym_or : Int
  sym_lambda : Int
  sym_define : Int
  sym_set : Int
  sym_let : Int
  sym_let_star : Int
  sym_letrec : Int
  sym_begin : Int
  sym_do : Int
  sym_guard : Int
  sym_raise : Int
  sym_define_macro : Int
  sym_cons : Int
  sym_append : Int
  sym_list : Int
  sym_apply : Int
}

fn intern_raw(
  to_id : @hashmap.HashMap[String, Int],
  to_name : Array[String],
  name : String,
) -> Int {
  match to_id.get(name) {
    Some(id) => id
    None => {
      let id = to_name.length()
      to_id.set(name, id)
      to_name.push(name)
      id
    }
  }
}

pub fn SymbolTable::new() -> SymbolTable {
  let to_id : @hashmap.HashMap[String, Int] = @hashmap.HashMap([])
  let to_name : Array[String] = []
  let sym_quote = intern_raw(to_id, to_name, "quote")
  let sym_quasiquote = intern_raw(to_id, to_name, "quasiquote")
  let sym_unquote = intern_raw(to_id, to_name, "unquote")
  let sym_unquote_splicing = intern_raw(to_id, to_name, "unquote-splicing")
  let sym_if = intern_raw(to_id, to_name, "if")
  let sym_cond = intern_raw(to_id, to_name, "cond")
  let sym_else = intern_raw(to_id, to_name, "else")
  let sym_and = intern_raw(to_id, to_name, "and")
  let sym_or = intern_raw(to_id, to_name, "or")
  let sym_lambda = intern_raw(to_id, to_name, "lambda")
  let sym_define = intern_raw(to_id, to_name, "define")
  let sym_set = intern_raw(to_id, to_name, "set!")
  let sym_let = intern_raw(to_id, to_name, "let")
  let sym_let_star = intern_raw(to_id, to_name, "let*")
  let sym_letrec = intern_raw(to_id, to_name, "letrec")
  let sym_begin = intern_raw(to_id, to_name, "begin")
  let sym_do = intern_raw(to_id, to_name, "do")
  let sym_guard = intern_raw(to_id, to_name, "guard")
  let sym_raise = intern_raw(to_id, to_name, "raise")
  let sym_define_macro = intern_raw(to_id, to_name, "define-macro")
  let sym_cons = intern_raw(to_id, to_name, "cons")
  let sym_append = intern_raw(to_id, to_name, "append")
  let sym_list = intern_raw(to_id, to_name, "list")
  let sym_apply = intern_raw(to_id, to_name, "apply")
  {
    to_id,
    to_name,
    sym_quote,
    sym_quasiquote,
    sym_unquote,
    sym_unquote_splicing,
    sym_if,
    sym_cond,
    sym_else,
    sym_and,
    sym_or,
    sym_lambda,
    sym_define,
    sym_set,
    sym_let,
    sym_let_star,
    sym_letrec,
    sym_begin,
    sym_do,
    sym_guard,
    sym_raise,
    sym_define_macro,
    sym_cons,
    sym_append,
    sym_list,
    sym_apply,
  }
}

pub fn SymbolTable::intern(self : SymbolTable, name : String) -> Int {
  intern_raw(self.to_id, self.to_name, name)
}

pub fn SymbolTable::name_of(self : SymbolTable, id : Int) -> String {
  if id >= 0 && id < self.to_name.length() {
    self.to_name[id]
  } else {
    "#<sym>"
  }
}
