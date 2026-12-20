exception StopLoop
exception NextIteration

let v_aOffset = Array.make 45 0
let v_aColumn = Array.make 2508 0
let v_aValue = Array.make 2508 0
let v_bOffset = Array.make 58 0
let v_bColumn = Array.make 2793 0
let v_bValue = Array.make 2793 0
let v_accum = Array.make 49 0
let v_stamp = Array.make 49 0

let rec benchmark () =
  let v_digest = ref (17) in
  (begin
    let v_epoch = ref (0) in
    while (!v_epoch < 71) do
      let v_filled = ref (0) in
      (begin
        let v_row = ref (0) in
        while (!v_row < 44) do
          v_aOffset.(!v_row) <- !v_filled;
          (begin
            let v_col = ref (0) in
            while (!v_col < 57) do
              let v_gate = ref ((((((37 * !v_row) + (19 * !v_col)) + (11 * !v_epoch)) + (!v_row * !v_col)) mod 53)) in
              (if (!v_gate < 13) then begin
                v_aColumn.(!v_filled) <- !v_col;
                v_aValue.(!v_filled) <- (((((31 * !v_row) + (61 * !v_col)) + (17 * !v_epoch)) mod 25) - 12);
                v_filled := (!v_filled + 1);
                ()
              end else begin
                ()
              end);
              ();
              v_col := (!v_col + 1);
              ();
              ()
            done
          end);
          ();
          v_row := (!v_row + 1);
          ();
          ()
        done
      end);
      v_aOffset.(44) <- !v_filled;
      v_filled := 0;
      (begin
        let v_row = ref (0) in
        while (!v_row < 57) do
          v_bOffset.(!v_row) <- !v_filled;
          (begin
            let v_col = ref (0) in
            while (!v_col < 49) do
              let v_gate = ref ((((((61 * !v_row) + (11 * !v_col)) + (17 * !v_epoch)) + (!v_row * !v_col)) mod 67)) in
              (if (!v_gate < 15) then begin
                v_bColumn.(!v_filled) <- !v_col;
                v_bValue.(!v_filled) <- (((((13 * !v_row) + (29 * !v_col)) + (37 * !v_epoch)) mod 31) - 15);
                v_filled := (!v_filled + 1);
                ()
              end else begin
                ()
              end);
              ();
              v_col := (!v_col + 1);
              ();
              ()
            done
          end);
          ();
          v_row := (!v_row + 1);
          ();
          ()
        done
      end);
      v_bOffset.(57) <- !v_filled;
      (begin
        let v_col = ref (0) in
        while (!v_col < 49) do
          v_stamp.(!v_col) <- (~-(1));
          ();
          v_col := (!v_col + 1);
          ();
          ()
        done
      end);
      (begin
        let v_row = ref (0) in
        while (!v_row < 44) do
          (begin
            let v_p = ref (v_aOffset.(!v_row)) in
            while (!v_p < v_aOffset.((!v_row + 1))) do
              let v_inner = ref (v_aColumn.(!v_p)) in
              (begin
                let v_q = ref (v_bOffset.(!v_inner)) in
                while (!v_q < v_bOffset.((!v_inner + 1))) do
                  let v_column = ref (v_bColumn.(!v_q)) in
                  (if (v_stamp.(!v_column) <> !v_row) then begin
                    v_stamp.(!v_column) <- !v_row;
                    v_accum.(!v_column) <- 0;
                    ()
                  end else begin
                    ()
                  end);
                  v_accum.(!v_column) <- (v_accum.(!v_column) + (v_aValue.(!v_p) * v_bValue.(!v_q)));
                  ();
                  v_q := (!v_q + 1);
                  ();
                  ()
                done
              end);
              ();
              v_p := (!v_p + 1);
              ();
              ()
            done
          end);
          let v_count = ref (0) in
          (begin
            let v_col = ref (0) in
            while (!v_col < 49) do
              (if ((v_stamp.(!v_col) = !v_row) && (v_accum.(!v_col) <> 0)) then begin
                v_count := (!v_count + 1);
                v_digest := (((((31 * !v_digest) + 60001) + v_accum.(!v_col)) + (31 * !v_col)) mod 16777213);
                ()
              end else begin
                ()
              end);
              ();
              v_col := (!v_col + 1);
              ();
              ()
            done
          end);
          v_digest := ((((31 * !v_digest) + !v_count) + (7 * !v_row)) mod 16777213);
          ();
          v_row := (!v_row + 1);
          ();
          ()
        done
      end);
      ();
      v_epoch := (!v_epoch + 1);
      ();
      ()
    done
  end);
  !v_digest

let () = Callback.register "benchmark" benchmark
