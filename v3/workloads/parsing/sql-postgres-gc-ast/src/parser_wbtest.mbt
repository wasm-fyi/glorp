test "all_valid_scripts_parse_cleanly" {
  let names = ["cte_window", "lateral_jsonb", "ddl_suite", "dml_returning", "error_recovery"]
  let mut i = 0
  while i < pg_corpus.length() {
    let (outcomes, _) = parse_script(pg_corpus[i])
    let mut j = 0
    while j < outcomes.length() {
      match outcomes[j] {
        Recovered(l, c, k, msg) =>
          if i < 4 {
            fail("script \{names[i]} failed at \{l}:\{c} kind=\{k} msg=\{msg}")
          }
        Parsed(_) => ()
      }
      j = j + 1
    }
    i = i + 1
  }
}
