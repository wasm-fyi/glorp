(* OCaml bytecode compiled directly by wasm_of_ocaml. *)
external install : (int -> int) -> unit = "glorp_install"
exception Result of int
let cost_matrix = Array.make 4225 0
let row_potential = Array.make 65 0
let col_potential = Array.make 65 0
let assignment = Array.make 65 0
let predecessor = Array.make 65 0
let best_slack = Array.make 65 0
let visited = Array.make 65 0

let mix digest value =
  try
    raise (Result ((((digest * 31) + value) mod 16777213)));
    0
  with Result n -> n

let benchmark () =
  try
    let digest = ref (17) in
    let shift_id = ref (0) in
    while (!shift_id < 22) do
      let row = ref (0) in
      while (!row <= 64) do
        assignment.(!row) <- 0;
        row_potential.(!row) <- 0;
        col_potential.(!row) <- 0;
        let col = ref (1) in
        while (!col <= 64) do
          let distance = ref ((!row - !col)) in
          let congestion = ref (((((!row * 19) + (!col * 31)) + (!shift_id * 13)) mod 103)) in
          cost_matrix.(((!row * 65) + !col)) <- (((!distance * !distance) + !congestion) + (((!row * !col) + !shift_id) mod 127));
          col := (!col + 1);
        done;
        row := (!row + 1);
      done;
      row := 1;
      while (!row <= 64) do
        assignment.(0) <- !row;
        let cursor = ref (0) in
        let col = ref (0) in
        while (!col <= 64) do
          visited.(!col) <- 0;
          best_slack.(!col) <- 1000000;
          col := (!col + 1);
        done;
        let searching = ref (1) in
        while (!searching > 0) do
          visited.(!cursor) <- 1;
          let candidate_row = ref (assignment.(!cursor)) in
          let increment = ref (1000000) in
          let next_cursor = ref (0) in
          col := 1;
          while (!col <= 64) do
            if (visited.(!col) = 0) then begin
              let reduced = ref (((cost_matrix.(((!candidate_row * 65) + !col)) - row_potential.(!candidate_row)) - col_potential.(!col))) in
              if (!reduced < best_slack.(!col)) then begin
                best_slack.(!col) <- !reduced;
                predecessor.(!col) <- !cursor;
              end;
              if (best_slack.(!col) < !increment) then begin
                increment := best_slack.(!col);
                next_cursor := !col;
              end;
            end;
            col := (!col + 1);
          done;
          col := 0;
          while (!col <= 64) do
            if (visited.(!col) > 0) then begin
              let assigned_row = ref (assignment.(!col)) in
              row_potential.(!assigned_row) <- (row_potential.(!assigned_row) + !increment);
              col_potential.(!col) <- (col_potential.(!col) - !increment);
            end else begin
              best_slack.(!col) <- (best_slack.(!col) - !increment);
            end;
            col := (!col + 1);
          done;
          cursor := !next_cursor;
          if (assignment.(!cursor) = 0) then begin
            searching := 0;
          end;
        done;
        while (!cursor > 0) do
          let previous_col = ref (predecessor.(!cursor)) in
          assignment.(!cursor) <- assignment.(!previous_col);
          cursor := !previous_col;
        done;
        row := (!row + 1);
      done;
      let col = ref (1) in
      let total = ref (0) in
      while (!col <= 64) do
        row := assignment.(!col);
        total := (!total + cost_matrix.(((!row * 65) + !col)));
        col := (!col + 1);
      done;
      digest := (mix (!digest) (!total));
      shift_id := (!shift_id + 1);
    done;
    raise (Result (!digest));
    0
  with Result n -> n

let () = install (fun _ -> benchmark ())
