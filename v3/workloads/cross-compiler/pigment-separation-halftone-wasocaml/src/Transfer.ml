exception StopLoop
exception NextIteration

let v_current_error = Array.make 100 0
let v_next_error = Array.make 100 0

let rec p_mix argument_digest argument_value =
  let v_digest = ref argument_digest in
  let v_value = ref argument_value in
  (((!v_digest * 31) + !v_value) mod 16777213)

and benchmark () =
  let v_digest = ref (17) in
  let v_plate = ref (0) in
  (begin
    while (!v_plate < 16) do
      let v_pad = ref (0) in
      (begin
        while (!v_pad < 100) do
          v_current_error.(!v_pad) <- 0;
          v_pad := (!v_pad + 1);
          ();
          ()
        done
      end);
      let v_row = ref (0) in
      (begin
        while (!v_row < 86) do
          v_pad := 0;
          (begin
            while (!v_pad < 100) do
              v_next_error.(!v_pad) <- 0;
              v_pad := (!v_pad + 1);
              ();
              ()
            done
          end);
          let v_x = ref (0) in
          let v_direction = ref (1) in
          (if ((!v_row mod 2) = 1) then begin
            v_direction := (~-(1));
            ()
          end else begin
            ()
          end);
          let v_density = ref (0) in
          (begin
            while (!v_x < 96) do
              let v_col = ref ((!v_x + 2)) in
              (if (!v_direction < 0) then begin
                v_col := (97 - !v_x);
                ()
              end else begin
                ()
              end);
              let v_target = ref ((172 + (((((103 * !v_col) + (131 * !v_row)) + (97 * !v_plate)) + (!v_col * !v_row)) mod 682))) in
              let v_corrected = ref ((!v_target + (v_current_error.(!v_col) / 16))) in
              let v_dot_level = ref (0) in
              (if (!v_corrected > 500) then begin
                v_dot_level := 1000;
                v_density := ((!v_density + 1) + (!v_col mod 7));
                ()
              end else begin
                ()
              end);
              let v_error_value = ref ((!v_corrected - !v_dot_level)) in
              v_current_error.((!v_col + !v_direction)) <- (v_current_error.((!v_col + !v_direction)) + (7 * !v_error_value));
              v_next_error.((!v_col - !v_direction)) <- (v_next_error.((!v_col - !v_direction)) + (3 * !v_error_value));
              v_next_error.(!v_col) <- (v_next_error.(!v_col) + (5 * !v_error_value));
              v_next_error.((!v_col + !v_direction)) <- (v_next_error.((!v_col + !v_direction)) + !v_error_value);
              v_x := (!v_x + 1);
              ();
              ()
            done
          end);
          v_pad := 0;
          (begin
            while (!v_pad < 100) do
              v_current_error.(!v_pad) <- v_next_error.(!v_pad);
              v_pad := (!v_pad + 1);
              ();
              ()
            done
          end);
          v_digest := (p_mix (!v_digest) (!v_density));
          v_row := (!v_row + 1);
          ();
          ()
        done
      end);
      v_plate := (!v_plate + 1);
      ();
      ()
    done
  end);
  !v_digest

let () = Callback.register "benchmark" benchmark
