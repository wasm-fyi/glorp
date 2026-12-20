exception StopLoop
exception NextIteration

let v_wear = Array.make 72 0
let v_installed = Array.make 72 0
let v_renewals = Array.make 12 0

let rec p_mix argument_digest argument_value =
  let v_digest = ref argument_digest in
  let v_value = ref argument_value in
  (((!v_digest * 31) + !v_value) mod 16777213)

and benchmark () =
  let v_digest = ref (17) in
  let v_batch = ref (0) in
  (begin
    while (!v_batch < 34) do
      let v_tool = ref (0) in
      (begin
        while (!v_tool < 72) do
          v_wear.(!v_tool) <- 0;
          v_installed.(!v_tool) <- 0;
          v_tool := (!v_tool + 1);
          ();
          ()
        done
      end);
      let v_band = ref (0) in
      (begin
        while (!v_band < 12) do
          v_renewals.(!v_band) <- 0;
          v_band := (!v_band + 1);
          ();
          ()
        done
      end);
      let v_operation = ref (0) in
      let v_cursor = ref ((!v_batch mod 72)) in
      let v_service_time = ref (0) in
      (begin
        while (!v_operation < 2550) do
          v_band := ((((29 * !v_operation) + (7 * (!v_operation / 11))) + (5 * !v_batch)) mod 12);
          let v_depth = ref ((2 + (((31 * !v_operation) + (3 * !v_batch)) mod 35))) in
          let v_distance = ref (0) in
          let v_found = ref (0) in
          (begin
            while ((!v_distance < 72) && (!v_found = 0)) do
              v_tool := ((!v_cursor + !v_distance) mod 72);
              (if ((!v_tool mod 12) = !v_band) then begin
                (if ((v_wear.(!v_tool) + !v_depth) < 210) then begin
                  v_wear.(!v_tool) <- (v_wear.(!v_tool) + !v_depth);
                  v_installed.(!v_tool) <- (v_installed.(!v_tool) + 1);
                  v_cursor := !v_tool;
                  v_service_time := ((!v_service_time + !v_distance) + !v_depth);
                  v_found := 1;
                  ()
                end else begin
                  v_wear.(!v_tool) <- 0;
                  v_renewals.(!v_band) <- (v_renewals.(!v_band) + 1);
                  v_service_time := ((!v_service_time + 23) + !v_distance);
                  ()
                end);
                ()
              end else begin
                ()
              end);
              v_distance := (!v_distance + 1);
              ();
              ()
            done
          end);
          v_operation := (!v_operation + 1);
          ();
          ()
        done
      end);
      v_band := 0;
      (begin
        while (!v_band < 12) do
          v_digest := (p_mix (!v_digest) (v_renewals.(!v_band)));
          v_band := (!v_band + 1);
          ();
          ()
        done
      end);
      v_tool := 0;
      (begin
        while (!v_tool < 72) do
          v_digest := (p_mix (!v_digest) ((v_installed.(!v_tool) + v_wear.(!v_tool))));
          v_tool := (!v_tool + 1);
          ();
          ()
        done
      end);
      v_digest := (p_mix (!v_digest) (!v_service_time));
      v_batch := (!v_batch + 1);
      ();
      ()
    done
  end);
  !v_digest

let () = Callback.register "benchmark" benchmark
