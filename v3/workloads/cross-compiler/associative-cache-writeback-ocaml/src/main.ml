(* OCaml bytecode compiled directly by wasm_of_ocaml. *)
external install : (int -> int) -> unit = "glorp_install"
exception Result of int
let tags = Array.make 256 0
let dirty = Array.make 256 0
let ages = Array.make 64 0

let mix digest value =
  try
    raise (Result ((((digest * 31) + value) mod 16777213)));
    0
  with Result n -> n

let benchmark () =
  try
    let digest = ref (17) in
    let trace_id = ref (0) in
    while (!trace_id < 32) do
      let line = ref (0) in
      while (!line < 256) do
        tags.(!line) <- (-(1));
        dirty.(!line) <- 0;
        line := (!line + 1);
      done;
      let set_id = ref (0) in
      while (!set_id < 64) do
        ages.(!set_id) <- 0;
        set_id := (!set_id + 1);
      done;
      let misses = ref (0) in
      let flushes = ref (0) in
      let request = ref (0) in
      while (!request < 12288) do
        let row = ref ((!request / 192)) in
        let col = ref ((!request mod 192)) in
        let address = ref ((((((!row mod 12) * 193) + ((!col / 24) * 31)) + (!trace_id * 17)) * 64)) in
        if ((!col mod 7) < 3) then begin
          address := (((((!row * 97) + (!col * 83)) + (!trace_id * 61)) mod 4096) * 64);
        end;
        let block = ref ((!address / 64)) in
        set_id := (!block mod 64);
        let tag = ref ((!block / 64)) in
        let based = ref ((4 * !set_id)) in
        let selected = ref (4) in
        let way = ref (0) in
        while (!way < 4) do
          if (tags.((!based + !way)) = !tag) then begin
            selected := !way;
          end;
          way := (!way + 1);
        done;
        let state = ref (ages.(!set_id)) in
        let root_bit = ref ((!state mod 2)) in
        let left_bit = ref (((!state / 2) mod 2)) in
        let right_bit = ref ((!state / 4)) in
        if (!selected = 4) then begin
          misses := (!misses + 1);
          selected := !left_bit;
          if (!root_bit = 1) then begin
            selected := (2 + !right_bit);
          end;
          way := 4;
          while (!way > 0) do
            way := (!way - 1);
            if (tags.((!based + !way)) < 0) then begin
              selected := !way;
            end;
          done;
          line := (!based + !selected);
          flushes := (!flushes + dirty.(!line));
          tags.(!line) <- !tag;
          dirty.(!line) <- 0;
        end;
        line := (!based + !selected);
        if ((((!row + (3 * !col)) + !trace_id) mod 13) < 4) then begin
          dirty.(!line) <- 1;
        end;
        if (!selected < 2) then begin
          root_bit := 1;
          left_bit := (1 - !selected);
        end else begin
          root_bit := 0;
          right_bit := (3 - !selected);
        end;
        ages.(!set_id) <- ((!root_bit + (2 * !left_bit)) + (4 * !right_bit));
        if ((!request mod 199) = 0) then begin
          digest := (mix (!digest) (!misses));
          digest := (mix (!digest) (!flushes));
        end;
        request := (!request + 1);
      done;
      digest := (mix (!digest) (!misses));
      digest := (mix (!digest) (!flushes));
      trace_id := (!trace_id + 1);
    done;
    raise (Result (!digest));
    0
  with Result n -> n

let () = install (fun _ -> benchmark ())
