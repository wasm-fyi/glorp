exception StopLoop
exception NextIteration

let v_bags = Array.make 85 0
let v_exchanges = Array.make 85 0
let v_failures = Array.make 85 0

let rec p_mix argument_digest argument_value =
  let v_digest = ref argument_digest in
  let v_value = ref argument_value in
  (((!v_digest * 31) + !v_value) mod 16777213)

and benchmark () =
  let v_digest = ref (17) in
  let v_schedule = ref (0) in
  (begin
    while (!v_schedule < 31) do
      let v_line_id = ref (0) in
      (begin
        while (!v_line_id < 85) do
          v_bags.(!v_line_id) <- 0;
          v_exchanges.(!v_line_id) <- 0;
          v_failures.(!v_line_id) <- 0;
          v_line_id := (!v_line_id + 1);
          ();
          ()
        done
      end);
      let v_flight = ref (0) in
      (begin
        while (!v_flight < 1910) do
          v_line_id := ((((17 * !v_flight) + (5 * (!v_flight / 13))) + (!v_schedule * 11)) mod 85);
          let v_candidate = ref (((!v_line_id + 23) mod 85)) in
          let v_load_size = ref ((7 + (((!v_flight * 31) + (!v_schedule * 13)) mod 147))) in
          (if (((v_bags.(!v_line_id) + !v_load_size) > 161) && ((v_bags.(!v_candidate) + !v_load_size) <= 161)) then begin
            v_exchanges.(!v_line_id) <- (v_exchanges.(!v_line_id) + !v_load_size);
            v_line_id := !v_candidate;
            ()
          end else begin
            ()
          end);
          (if ((v_bags.(!v_line_id) + !v_load_size) > 161) then begin
            v_failures.(!v_line_id) <- (v_failures.(!v_line_id) + !v_load_size);
            ()
          end else begin
            v_bags.(!v_line_id) <- (v_bags.(!v_line_id) + !v_load_size);
            ()
          end);
          (if ((!v_flight mod 3) = 2) then begin
            let v_exit_line = ref ((((31 * !v_flight) + !v_schedule) mod 85)) in
            v_bags.(!v_exit_line) <- (v_bags.(!v_exit_line) / 3);
            ()
          end else begin
            ()
          end);
          v_flight := (!v_flight + 1);
          ();
          ()
        done
      end);
      v_line_id := 0;
      (begin
        while (!v_line_id < 85) do
          v_digest := (p_mix (!v_digest) (((v_bags.(!v_line_id) + (3 * v_exchanges.(!v_line_id))) + (11 * v_failures.(!v_line_id)))));
          v_line_id := (!v_line_id + 1);
          ();
          ()
        done
      end);
      v_schedule := (!v_schedule + 1);
      ();
      ()
    done
  end);
  !v_digest

let () = Callback.register "benchmark" benchmark
