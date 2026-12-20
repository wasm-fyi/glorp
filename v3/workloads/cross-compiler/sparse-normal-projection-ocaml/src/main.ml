(* OCaml bytecode compiled directly by wasm_of_ocaml. *)
external install : (int -> int) -> unit = "glorp_install"
exception Result of int
let column_index = Array.make 5120 0
let matrix_entry = Array.make 5120 0
let row_starts = Array.make 641 0
let projection = Array.make 640 0
let estimate = Array.make 512 0
let gradient = Array.make 512 0

let mix digest value =
  try
    raise (Result ((((digest * 31) + value) mod 16777213)));
    0
  with Result n -> n

let benchmark () =
  try
    let digest = ref (17) in
    let frame = ref (0) in
    while (!frame < 18) do
      let row = ref (0) in
      let used = ref (0) in
      while (!row < 640) do
        row_starts.(!row) <- !used;
        let count = ref ((2 + (((!row * 19) + (!frame * 11)) mod 7))) in
        let entry = ref (0) in
        while (!entry < !count) do
          column_index.(!used) <- ((((!row * 17) + ((!entry * !entry) * 23)) + (!frame * 7)) mod 512);
          matrix_entry.(!used) <- (1 + ((((!row * 13) + (!entry * 29)) + !frame) mod 11));
          used := (!used + 1);
          entry := (!entry + 1);
        done;
        projection.(!row) <- 0;
        row := (!row + 1);
      done;
      row_starts.(640) <- !used;
      let column = ref (0) in
      while (!column < 512) do
        estimate.(!column) <- (((!column * 97) + (!frame * 19)) mod 251);
        gradient.(!column) <- 0;
        column := (!column + 1);
      done;
      let iteration = ref (0) in
      while (!iteration < 24) do
        row := 0;
        while (!row < 640) do
          let entry = ref (row_starts.(!row)) in
          let end_row = ref (row_starts.((!row + 1))) in
          let s = ref (0) in
          while (!entry < !end_row) do
            column := column_index.(!entry);
            s := (!s + (matrix_entry.(!entry) * estimate.(!column)));
            entry := (!entry + 1);
          done;
          projection.(!row) <- (!s * (1 + (!row mod 5)));
          row := (!row + 1);
        done;
        row := 0;
        while (!row < 640) do
          let entry = ref (row_starts.(!row)) in
          let end_row = ref (row_starts.((!row + 1))) in
          while (!entry < !end_row) do
            column := column_index.(!entry);
            gradient.(!column) <- (gradient.(!column) + (matrix_entry.(!entry) * projection.(!row)));
            entry := (!entry + 1);
          done;
          row := (!row + 1);
        done;
        column := 0;
        while (!column < 512) do
          let corrected = ref ((gradient.(!column) + (97 * estimate.(!column)))) in
          estimate.(!column) <- (((!corrected / 37) + (!column * 17)) mod 251);
          gradient.(!column) <- 0;
          column := (!column + 1);
        done;
        iteration := (!iteration + 1);
      done;
      column := 0;
      while (!column < 512) do
        digest := (mix (!digest) (estimate.(!column)));
        column := (!column + 1);
      done;
      row := 0;
      while (!row < 640) do
        digest := (mix (!digest) (projection.(!row)));
        row := (!row + 1);
      done;
      frame := (!frame + 1);
    done;
    raise (Result (!digest));
    0
  with Result n -> n

let () = install (fun _ -> benchmark ())
