(* OCaml bytecode compiled directly by wasm_of_ocaml. *)
external install : (int -> int) -> unit = "glorp_install"
exception Result of int
let trans = Array.make 24576 0
let links = Array.make 3072 0
let lengths = Array.make 3072 0

let mix digest value =
  try
    raise (Result ((((digest * 31) + value) mod 16777213)));
    0
  with Result n -> n

let benchmark () =
  try
    let digest = ref (17) in
    let document = ref (0) in
    while (!document < 26) do
      let i = ref (0) in
      while (!i < 24576) do
        trans.(!i) <- 0;
        i := (!i + 1);
      done;
      links.(1) <- 0;
      lengths.(1) <- 0;
      let used = ref (2) in
      let last = ref (1) in
      let pos = ref (0) in
      while (!pos < 1440) do
        let symbol = ref (((((!pos * 31) + ((!pos / 13) * 19)) + (!document * (!pos mod 37))) mod 8)) in
        let fresh = ref (!used) in
        used := (!used + 1);
        lengths.(!fresh) <- (lengths.(!last) + 1);
        let cursor = ref (!last) in
        let updating = ref (1) in
        while ((!cursor > 0) && (!updating > 0)) do
          let edge = ref (((8 * !cursor) + !symbol)) in
          if (trans.(!edge) = 0) then begin
            trans.(!edge) <- !fresh;
            cursor := links.(!cursor);
          end else begin
            updating := 0;
          end;
        done;
        if (!cursor = 0) then begin
          links.(!fresh) <- 1;
        end else begin
          let target = ref (trans.(((8 * !cursor) + !symbol))) in
          if ((lengths.(!cursor) + 1) = lengths.(!target)) then begin
            links.(!fresh) <- !target;
          end else begin
            let copy = ref (!used) in
            used := (!used + 1);
            lengths.(!copy) <- (lengths.(!cursor) + 1);
            links.(!copy) <- links.(!target);
            i := 0;
            while (!i < 8) do
              trans.(((8 * !copy) + !i)) <- trans.(((8 * !target) + !i));
              i := (!i + 1);
            done;
            updating := 1;
            while ((!cursor > 0) && (!updating > 0)) do
              let edge = ref (((8 * !cursor) + !symbol)) in
              if (trans.(!edge) = !target) then begin
                trans.(!edge) <- !copy;
                cursor := links.(!cursor);
              end else begin
                updating := 0;
              end;
            done;
            links.(!target) <- !copy;
            links.(!fresh) <- !copy;
          end;
        end;
        last := !fresh;
        pos := (!pos + 1);
      done;
      let query_id = ref (0) in
      while (!query_id < 512) do
        let origin = ref ((((!query_id * 71) + (!document * 29)) mod 1384)) in
        let size = ref ((3 + (((!query_id * 31) + (!document * 21)) mod 53))) in
        let state = ref (1) in
        let matched = ref (0) in
        while ((!matched < !size) && (!state > 0)) do
          pos := (!origin + !matched);
          let symbol = ref (((((!pos * 31) + ((!pos / 13) * 19)) + (!document * (!pos mod 37))) mod 8)) in
          if (((!query_id mod 3) = 0) && (!matched = (!size / 2))) then begin
            symbol := ((!symbol + 3) mod 8);
          end;
          state := trans.(((8 * !state) + !symbol));
          if (!state > 0) then begin
            matched := (!matched + 1);
          end;
        done;
        digest := (mix (!digest) (!matched));
        query_id := (!query_id + 1);
      done;
      document := (!document + 1);
    done;
    raise (Result (!digest));
    0
  with Result n -> n

let () = install (fun _ -> benchmark ())
