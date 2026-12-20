(* OCaml bytecode compiled directly by wasm_of_ocaml. *)
external install : (int -> int) -> unit = "glorp_install"
exception Result of int
let left_map = Array.make 3072 0
let right_map = Array.make 3072 0
let product_map = Array.make 2304 0

let mix digest value =
  try
    raise (Result ((((digest * 31) + value) mod 16777213)));
    0
  with Result n -> n

let benchmark () =
  try
    let digest = ref (17) in
    let run_id = ref (0) in
    while (!run_id < 18) do
      let pos = ref (0) in
      while (!pos < 3072) do
        let row = ref ((!pos / 64)) in
        let col = ref ((!pos mod 64)) in
        left_map.(!pos) <- ((((((47 * !row) + (71 * !col)) + (((!row / 7) * (!col / 11)) * 31)) + (!run_id * 19)) mod 117) - 57);
        right_map.(!pos) <- ((((((71 * !row) + (31 * !col)) + (((!row / 9) * (!col / 7)) * 19)) + (!run_id * 31)) mod 117) - 57);
        pos := (!pos + 1);
      done;
      pos := 0;
      while (!pos < 2304) do
        product_map.(!pos) <- 0;
        pos := (!pos + 1);
      done;
      let block_row = ref (0) in
      while (!block_row < 48) do
        let block_col = ref (0) in
        while (!block_col < 48) do
          let block_inner = ref (0) in
          while (!block_inner < 64) do
            let row = ref (!block_row) in
            while (!row < (!block_row + 8)) do
              let col = ref (!block_col) in
              while (!col < (!block_col + 8)) do
                let value = ref (product_map.(((!row * 48) + !col))) in
                let inner = ref (!block_inner) in
                while (!inner < (!block_inner + 8)) do
                  value := (!value + (left_map.(((!row * 64) + !inner)) * right_map.(((!col * 64) + !inner))));
                  inner := (!inner + 1);
                done;
                product_map.(((!row * 48) + !col)) <- !value;
                col := (!col + 1);
              done;
              row := (!row + 1);
            done;
            block_inner := (!block_inner + 8);
          done;
          block_col := (!block_col + 8);
        done;
        block_row := (!block_row + 8);
      done;
      let row = ref (0) in
      while (!row < 48) do
        let col = ref (0) in
        let largest = ref (0) in
        let accumulated = ref (0) in
        while (!col < 48) do
          let value = ref (product_map.(((!row * 48) + !col))) in
          accumulated := (!accumulated + !value);
          if (!value < 0) then begin
            value := (0 - !value);
          end;
          if (!value > !largest) then begin
            largest := !value;
          end;
          col := (!col + 1);
        done;
        digest := (mix (!digest) (!largest));
        digest := (mix (!digest) ((!accumulated + 11000000)));
        row := (!row + 1);
      done;
      run_id := (!run_id + 1);
    done;
    raise (Result (!digest));
    0
  with Result n -> n

let () = install (fun _ -> benchmark ())
