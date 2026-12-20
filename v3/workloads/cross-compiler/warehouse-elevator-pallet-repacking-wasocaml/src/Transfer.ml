exception StopLoop
exception NextIteration

let v_mass = Array.make 90 0
let v_overflow = Array.make 90 0
let v_transferred = Array.make 90 0

let rec p_mix argument_digest argument_value =
  let v_digest = ref argument_digest in
  let v_value = ref argument_value in
  (((!v_digest * 31) + !v_value) mod 16777213)

and benchmark () =
  let v_digest = ref (17) in
  let v_run_id = ref (0) in
  (begin
    while (!v_run_id < 36) do
      let v_bay = ref (0) in
      (begin
        while (!v_bay < 90) do
          v_mass.(!v_bay) <- 0;
          v_overflow.(!v_bay) <- 0;
          v_transferred.(!v_bay) <- 0;
          v_bay := (!v_bay + 1);
          ();
          ()
        done
      end);
      let v_load_id = ref (0) in
      (begin
        while (!v_load_id < 3810) do
          v_bay := ((((13 * !v_load_id) + (19 * (!v_load_id / 7))) + (23 * !v_run_id)) mod 90);
          let v_pieces = ref ((24 + (((5 * !v_load_id) + (11 * !v_run_id)) mod 263))) in
          let v_left = ref (!v_pieces) in
          let v_routes = ref (0) in
          (begin
            while ((!v_left > 0) && (!v_routes < 4)) do
              let v_headroom = ref (((1078 + (((61 * !v_bay) + (19 * !v_run_id)) mod 642)) - v_mass.(!v_bay))) in
              let v_moved = ref (!v_left) in
              (if (!v_headroom < !v_moved) then begin
                v_moved := !v_headroom;
                ()
              end else begin
                ()
              end);
              v_mass.(!v_bay) <- (v_mass.(!v_bay) + !v_moved);
              v_transferred.(!v_bay) <- (v_transferred.(!v_bay) + (!v_routes * !v_moved));
              v_left := (!v_left - !v_moved);
              v_bay := ((!v_bay + 11) mod 90);
              v_routes := (!v_routes + 1);
              ();
              ()
            done
          end);
          v_overflow.(!v_bay) <- (v_overflow.(!v_bay) + !v_left);
          (if ((!v_load_id mod 7) = 6) then begin
            let v_served_bay = ref ((((37 * !v_load_id) + !v_run_id) mod 90)) in
            v_mass.(!v_served_bay) <- (v_mass.(!v_served_bay) / 4);
            ()
          end else begin
            ()
          end);
          v_load_id := (!v_load_id + 1);
          ();
          ()
        done
      end);
      v_bay := 0;
      (begin
        while (!v_bay < 90) do
          v_digest := (p_mix (!v_digest) (((v_mass.(!v_bay) + (5 * v_overflow.(!v_bay))) + v_transferred.(!v_bay))));
          v_bay := (!v_bay + 1);
          ();
          ()
        done
      end);
      v_run_id := (!v_run_id + 1);
      ();
      ()
    done
  end);
  !v_digest

let () = Callback.register "benchmark" benchmark
