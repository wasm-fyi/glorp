(* OCaml bytecode compiled directly by wasm_of_ocaml. *)
external install : (int -> int) -> unit = "glorp_install"
exception Result of int
let branch_zero = Array.make 8192 0
let branch_one = Array.make 8192 0
let gateway = Array.make 8192 0

let mix digest value =
  try
    raise (Result ((((digest * 31) + value) mod 16777213)));
    0
  with Result n -> n

let benchmark () =
  try
    let digest = ref (17) in
    let zone = ref (0) in
    while (!zone < 32) do
      let index = ref (0) in
      while (!index < 8192) do
        branch_zero.(!index) <- 0;
        branch_one.(!index) <- 0;
        gateway.(!index) <- 0;
        index := (!index + 1);
      done;
      let next_node = ref (2) in
      let entry_id = ref (0) in
      while (!entry_id < 432) do
        let address = ref (((((!entry_id * 9337) + ((!entry_id / 17) * 9871)) + (!zone * 9677)) mod 65536)) in
        let length = ref ((3 + ((((!entry_id * 37) + ((!entry_id / 23) * 19)) + (!zone * 13)) mod 14))) in
        let cursor = ref (1) in
        let power = ref (32768) in
        let depth = ref (0) in
        while (!depth < !length) do
          let bit = ref (((!address / !power) mod 2)) in
          let child = ref (branch_zero.(!cursor)) in
          if (!bit = 1) then begin
            child := branch_one.(!cursor);
          end;
          if (!child = 0) then begin
            child := !next_node;
            next_node := (!next_node + 1);
            if (!bit = 0) then begin
              branch_zero.(!cursor) <- !child;
            end else begin
              branch_one.(!cursor) <- !child;
            end;
          end;
          cursor := !child;
          power := (!power / 2);
          depth := (!depth + 1);
        done;
        gateway.(!cursor) <- (1 + (((!entry_id * 113) + (!zone * 71)) mod 251));
        entry_id := (!entry_id + 1);
      done;
      let query_id = ref (0) in
      while (!query_id < 3072) do
        let address = ref (((((!query_id * 9311) + ((!query_id / 19) * 673)) + (!zone * 397)) mod 65536)) in
        let depth = ref (0) in
        let cursor = ref (1) in
        let power = ref (32768) in
        let selected = ref (0) in
        let longest = ref (0) in
        while ((!cursor > 0) && (!depth < 16)) do
          let bit = ref (((!address / !power) mod 2)) in
          if (!bit = 0) then begin
            cursor := branch_zero.(!cursor);
          end else begin
            cursor := branch_one.(!cursor);
          end;
          depth := (!depth + 1);
          if (!cursor > 0) then begin
            if (gateway.(!cursor) > 0) then begin
              selected := gateway.(!cursor);
              longest := !depth;
            end;
          end;
          power := (!power / 2);
        done;
        digest := (mix (!digest) (((!selected * 32) + !longest)));
        query_id := (!query_id + 1);
      done;
      zone := (!zone + 1);
    done;
    raise (Result (!digest));
    0
  with Result n -> n

let () = install (fun _ -> benchmark ())
