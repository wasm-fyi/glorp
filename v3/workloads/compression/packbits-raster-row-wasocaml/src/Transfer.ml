exception StopLoop
exception NextIteration

let v_scan = Array.make 510 0
let v_packed = Array.make 1024 0

let rec p_run_at argument_start =
  let v_start = ref argument_start in
  let v_length = ref (1) in
  (begin
    while (((!v_length < 128) && ((!v_start + !v_length) < 510)) && (v_scan.(!v_start) = v_scan.((!v_start + !v_length)))) do
      v_length := (!v_length + 1);
      ();
      ()
    done
  end);
  !v_length

and benchmark () =
  let exception AppReturn of int in
  try
    let v_digest = ref (17) in
    (begin
      let v_row = ref (0) in
      while (!v_row < 131) do
        (begin
          let v_pixel = ref (0) in
          while (!v_pixel < 510) do
            let v_band = ref ((((!v_pixel / 37) + (!v_row * 3)) mod 7)) in
            v_scan.(!v_pixel) <- (if (!v_band < 4) then (((!v_band * 39) + (!v_row / 9)) mod 256) else ((((!v_pixel * 13) + (!v_row * 29)) + (!v_pixel / 3)) mod 256));
            ();
            v_pixel := (!v_pixel + 1);
            ();
            ()
          done
        end);
        let v_source = ref (0) in
        let v_encoded = ref (0) in
        (begin
          while (!v_source < 510) do
            let v_repeated = ref ((p_run_at (!v_source))) in
            (if (!v_repeated >= 3) then begin
              v_packed.(!v_encoded) <- (257 - !v_repeated);
              v_packed.((!v_encoded + 1)) <- v_scan.(!v_source);
              v_encoded := (!v_encoded + 2);
              v_source := (!v_source + !v_repeated);
              ()
            end else begin
              let v_literals = ref (0) in
              (begin
                while (((!v_literals < 128) && ((!v_source + !v_literals) < 510)) && ((p_run_at ((!v_source + !v_literals))) < 3)) do
                  v_literals := (!v_literals + 1);
                  ();
                  ()
                done
              end);
              v_packed.(!v_encoded) <- (!v_literals - 1);
              v_encoded := (!v_encoded + 1);
              (begin
                let v_i = ref (0) in
                while (!v_i < !v_literals) do
                  v_packed.((!v_encoded + !v_i)) <- v_scan.((!v_source + !v_i));
                  ();
                  v_i := (!v_i + 1);
                  ();
                  ()
                done
              end);
              v_encoded := (!v_encoded + !v_literals);
              v_source := (!v_source + !v_literals);
              ()
            end);
            ();
            ()
          done
        end);
        let v_consumed = ref (0) in
        let v_decoded = ref (0) in
        (begin
          while (!v_consumed < !v_encoded) do
            let v_header = ref (v_packed.(!v_consumed)) in
            v_consumed := (!v_consumed + 1);
            (if (!v_header >= 129) then begin
              (begin
                let v_iteration_0 = ref (0) in
                while (!v_iteration_0 < (257 - !v_header)) do
                  let v_value = ref (v_packed.(!v_consumed)) in
                  (if (v_scan.(!v_decoded) <> !v_value) then begin
                    raise (AppReturn ((~-(1))));
                    ()
                  end else begin
                    ()
                  end);
                  v_digest := ((((!v_digest * 31) + !v_value) + (!v_decoded mod 17)) mod 16777213);
                  v_decoded := (!v_decoded + 1);
                  ();
                  v_iteration_0 := (!v_iteration_0 + 1);
                  ();
                  ()
                done
              end);
              v_consumed := (!v_consumed + 1);
              ()
            end else begin
              (begin
                let v_iteration_1 = ref (0) in
                while (!v_iteration_1 < (!v_header + 1)) do
                  let v_value = ref (v_packed.(!v_consumed)) in
                  (if (v_scan.(!v_decoded) <> !v_value) then begin
                    raise (AppReturn ((~-(1))));
                    ()
                  end else begin
                    ()
                  end);
                  v_digest := ((((!v_digest * 31) + !v_value) + (!v_decoded mod 17)) mod 16777213);
                  v_consumed := (!v_consumed + 1);
                  v_decoded := (!v_decoded + 1);
                  ();
                  v_iteration_1 := (!v_iteration_1 + 1);
                  ();
                  ()
                done
              end);
              ()
            end);
            ();
            ()
          done
        end);
        v_digest := ((((!v_digest * 31) + (!v_encoded * 7)) + !v_decoded) mod 16777213);
        ();
        v_row := (!v_row + 1);
        ();
        ()
      done
    end);
    raise (AppReturn (!v_digest));
    ();
    0
  with AppReturn result -> result

let () = Callback.register "benchmark" benchmark
