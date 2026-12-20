exception StopLoop
exception NextIteration

let v_disparity = Array.make 1536 0
let v_depth = Array.make 1536 0

let rec benchmark () =
  let v_digest = ref (17) in
  (begin
    let v_capture = ref (0) in
    while (!v_capture < 49) do
      (begin
        let v_i = ref (0) in
        while (!v_i < 1536) do
          let v_x = ref ((!v_i mod 64)) in
          let v_y = ref ((!v_i / 64)) in
          let v_missing = ref ((((((!v_x * 13) + (!v_y * 17)) + (!v_capture * 5)) mod 19) < 2)) in
          v_disparity.(!v_i) <- (if !v_missing then 0 else (16 + ((((!v_x * 9) + (!v_y * 29)) + (!v_capture * 31)) mod 71)));
          ();
          v_i := (!v_i + 1);
          ();
          ()
        done
      end);
      (begin
        let v_y = ref (0) in
        while (!v_y < 24) do
          (begin
            let v_x = ref (0) in
            while (!v_x < 64) do
              let v_i = ref (((!v_y * 64) + !v_x)) in
              let v_distance = ref (v_disparity.(!v_i)) in
              (if (((!v_distance = 0) && (!v_x > 0)) && (!v_x < 63)) then begin
                let v_left = ref (v_disparity.((!v_i - 1))) in
                let v_right = ref (v_disparity.((!v_i + 1))) in
                (if ((((!v_left > 0) && (!v_right > 0)) && ((!v_left - !v_right) < 24)) && ((!v_right - !v_left) < 24)) then begin
                  v_distance := (((!v_left + !v_right) + 1) / 2);
                  ()
                end else begin
                  ()
                end);
                ()
              end else begin
                ()
              end);
              (if (!v_distance = 0) then begin
                v_depth.(!v_i) <- 0;
                ()
              end else begin
                v_depth.(!v_i) <- ((92160 + (!v_distance / 2)) / !v_distance);
                ()
              end);
              ();
              v_x := (!v_x + 1);
              ();
              ()
            done
          end);
          ();
          v_y := (!v_y + 1);
          ();
          ()
        done
      end);
      (begin
        let v_i = ref (0) in
        while (!v_i < 1536) do
          (if (v_depth.(!v_i) <> 0) then begin
            let v_lateral = ref (((((!v_i mod 64) - 32) * v_depth.(!v_i)) / 384)) in
            let v_dig = ref (((v_depth.(!v_i) + !v_lateral) + 1)) in
            v_digest := (((!v_digest * 31) + !v_dig) mod 16777213);
            ()
          end else begin
            ()
          end);
          ();
          v_i := (!v_i + 1);
          ();
          ()
        done
      end);
      ();
      v_capture := (!v_capture + 1);
      ();
      ()
    done
  end);
  !v_digest

let () = Callback.register "benchmark" benchmark
