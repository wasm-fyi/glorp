(* OCaml bytecode compiled directly by wasm_of_ocaml. *)
external install : (int -> int) -> unit = "glorp_install"
exception Result of int
let instructions = Array.make 9 0
let stack_state = Array.make 9 0

let mix digest value =
  try
    raise (Result ((((digest * 31) + value) mod 16777213)));
    0
  with Result n -> n

let benchmark () =
  try
    let digest = ref (17) in
    let query_id = ref (0) in
    while (!query_id < 42) do
      instructions.(0) <- 0;
      instructions.(1) <- 1;
      instructions.(2) <- (4 + (!query_id mod 2));
      instructions.(3) <- 2;
      instructions.(4) <- 3;
      instructions.(5) <- (5 - (!query_id mod 2));
      instructions.(6) <- (4 + ((!query_id / 2) mod 2));
      instructions.(7) <- 6;
      instructions.(8) <- (6 + (!query_id mod 2));
      let row = ref (0) in
      let matches = ref (0) in
      let nulls = ref (0) in
      while (!row < 4096) do
        let index = ref (0) in
        let depth = ref (0) in
        while (!index < 9) do
          let opcode = ref (instructions.(!index)) in
          if (!opcode < 4) then begin
            let sample = ref (((((!row * (53 + (!opcode * 11))) + ((!row / 19) * 17)) + (!query_id * 23)) mod 251)) in
            let missing = ref ((((!row * (31 + (!opcode * 4))) + (!query_id * 13)) mod 37)) in
            let limit = ref ((61 + (((!query_id * 11) + (!opcode * 31)) mod 119))) in
            let value = ref (2) in
            if (!missing > 4) then begin
              value := 0;
              if (!sample > !limit) then begin
                value := 1;
              end;
            end;
            stack_state.(!depth) <- !value;
            depth := (!depth + 1);
          end else if (!opcode < 6) then begin
            let left = ref (stack_state.((!depth - 2))) in
            let right = ref (stack_state.((!depth - 1))) in
            let value = ref (2) in
            if (!opcode = 4) then begin
              if ((!left = 0) || (!right = 0)) then begin
                value := 0;
              end else if ((!left = 1) && (!right = 1)) then begin
                value := 1;
              end;
            end else begin
              if ((!left = 1) || (!right = 1)) then begin
                value := 1;
              end else if ((!left = 0) && (!right = 0)) then begin
                value := 0;
              end;
            end;
            depth := (!depth - 1);
            stack_state.((!depth - 1)) <- !value;
          end else if (!opcode = 6) then begin
            let value = ref (stack_state.((!depth - 1))) in
            if (!value < 2) then begin
              stack_state.((!depth - 1)) <- (1 - !value);
            end;
          end else begin
            let value = ref (stack_state.((!depth - 1))) in
            if (!value = 2) then begin
              stack_state.((!depth - 1)) <- 0;
            end;
          end;
          let observed = ref (stack_state.(0)) in
          if (!index = 8) then begin
            if (!observed = 1) then begin
              matches := (!matches + 1);
              digest := (mix (!digest) (!row));
            end else if (!observed = 2) then begin
              nulls := (!nulls + 1);
            end;
          end;
          index := (!index + 1);
        done;
        row := (!row + 1);
      done;
      digest := (mix (!digest) (!matches));
      digest := (mix (!digest) (!nulls));
      query_id := (!query_id + 1);
    done;
    raise (Result (!digest));
    0
  with Result n -> n

let () = install (fun _ -> benchmark ())
