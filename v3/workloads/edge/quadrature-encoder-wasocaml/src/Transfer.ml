exception StopLoop
exception NextIteration

let v_readings = Array.make 1536 0

let rec p_gray argument_index =
  let v_index = ref argument_index in
  let v_value = ref ((!v_index mod 4)) in
  (if (!v_value < 2) then !v_value else (5 - !v_value))

and p_phase argument_state =
  let v_state = ref argument_state in
  (if (!v_state < 2) then !v_state else (5 - !v_state))

and benchmark () =
  let v_position = ref (4096) in
  (begin
    let v_tick = ref (0) in
    while (!v_tick < 1536) do
      (if ((!v_tick mod 93) < 49) then begin
        v_position := (!v_position + 1);
        ()
      end else begin
        v_position := (!v_position - 1);
        ()
      end);
      let v_observed = ref (!v_position) in
      (if ((!v_tick mod 43) = 11) then begin
        v_observed := (!v_observed - 1);
        ()
      end else begin
        (if ((!v_tick mod 107) = 29) then begin
          v_observed := (!v_observed + 1);
          ()
        end else begin
          ()
        end);
        ()
      end);
      v_readings.(!v_tick) <- (p_gray (!v_observed));
      ();
      v_tick := (!v_tick + 1);
      ();
      ()
    done
  end);
  let v_previous = ref (0) in
  let v_count = ref (4096) in
  let v_invalid = ref (0) in
  let v_digest = ref (17) in
  (begin
    let v_tick = ref (0) in
    while (!v_tick < 1536) do
      let v_next = ref ((p_phase (v_readings.(!v_tick)))) in
      let v_difference = ref ((((!v_next - !v_previous) + 4) mod 4)) in
      (if (!v_difference = 1) then begin
        v_count := (!v_count + 1);
        ()
      end else begin
        (if (!v_difference = 3) then begin
          v_count := (!v_count - 1);
          ()
        end else begin
          (if (!v_difference = 2) then begin
            v_invalid := (!v_invalid + 1);
            ()
          end else begin
            ()
          end);
          ()
        end);
        ()
      end);
      (if ((!v_tick mod 13) = 0) then begin
        v_digest := ((((!v_digest * 31) + !v_count) + (!v_invalid * 3)) mod 16777213);
        ()
      end else begin
        ()
      end);
      v_previous := !v_next;
      ();
      v_tick := (!v_tick + 1);
      ();
      ()
    done
  end);
  ((((!v_digest * 31) + !v_count) + (!v_invalid * 7)) mod 16777213)

let () = Callback.register "benchmark" benchmark
