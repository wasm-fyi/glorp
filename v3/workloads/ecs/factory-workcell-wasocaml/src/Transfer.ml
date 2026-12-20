exception StopLoop
exception NextIteration

let v_heat = Array.make 1024 0
let v_remaining = Array.make 1024 0
let v_defects = Array.make 1024 0
let v_completed = Array.make 1024 0
let v_queued = Array.make 64 0

let rec p_lesser argument_first argument_second =
  let v_first = ref argument_first in
  let v_second = ref argument_second in
  (if (!v_first < !v_second) then !v_first else !v_second)

and benchmark () =
  (begin
    let v_queue = ref (0) in
    while (!v_queue < 64) do
      v_queued.(!v_queue) <- 0;
      ();
      v_queue := (!v_queue + 1);
      ();
      ()
    done
  end);
  (begin
    let v_cell = ref (0) in
    while (!v_cell < 1024) do
      v_heat.(!v_cell) <- (!v_cell mod 31);
      v_remaining.(!v_cell) <- (!v_cell mod 53);
      v_completed.(!v_cell) <- 0;
      v_defects.(!v_cell) <- 0;
      ();
      v_cell := (!v_cell + 1);
      ();
      ()
    done
  end);
  let v_checksum = ref (17) in
  (begin
    let v_tick = ref (0) in
    while (!v_tick < 72) do
      (begin
        let v_queue = ref (0) in
        while (!v_queue < 64) do
          v_queued.(!v_queue) <- (v_queued.(!v_queue) + (((31 * !v_queue) + (17 * !v_tick)) mod 109));
          ();
          v_queue := (!v_queue + 1);
          ();
          ()
        done
      end);
      let v_phase = ref (17) in
      (begin
        let v_cell = ref (0) in
        while (!v_cell < 1024) do
          let v_queue = ref ((!v_cell mod 64)) in
          (if (v_heat.(!v_cell) >= 90) then begin
            v_heat.(!v_cell) <- (v_heat.(!v_cell) - 18);
            ()
          end else begin
            (if (v_remaining.(!v_cell) = 0) then begin
              v_remaining.(!v_cell) <- (p_lesser (v_queued.(!v_queue)) ((12 + (((17 * !v_queue) + !v_tick) mod 31))));
              v_queued.(!v_queue) <- (v_queued.(!v_queue) - v_remaining.(!v_cell));
              ()
            end else begin
              ()
            end);
            let v_produced = ref ((p_lesser (v_remaining.(!v_cell)) ((1 + ((7 * !v_cell) mod 13))))) in
            v_remaining.(!v_cell) <- (v_remaining.(!v_cell) - !v_produced);
            (if (!v_produced > 0) then begin
              v_heat.(!v_cell) <- (v_heat.(!v_cell) + (!v_produced + 2));
              let v_faults = ref (((((3 * v_heat.(!v_cell)) + (11 * !v_tick)) + !v_queue) mod (!v_produced + 1))) in
              (if (v_heat.(!v_cell) < 50) then begin
                v_faults := (!v_faults / 4);
                ()
              end else begin
                ()
              end);
              v_defects.(!v_cell) <- (v_defects.(!v_cell) + !v_faults);
              v_completed.(!v_cell) <- (v_completed.(!v_cell) + (!v_produced - !v_faults));
              v_queued.(((!v_queue + 17) mod 64)) <- (v_queued.(((!v_queue + 17) mod 64)) + !v_faults);
              ()
            end else begin
              v_heat.(!v_cell) <- (v_heat.(!v_cell) / 2);
              ()
            end);
            ()
          end);
          v_phase := ((((((31 * !v_phase) + v_remaining.(!v_cell)) + (3 * v_completed.(!v_cell))) + (11 * v_defects.(!v_cell))) + (7 * v_heat.(!v_cell))) mod 16777213);
          ();
          v_cell := (!v_cell + 1);
          ();
          ()
        done
      end);
      (begin
        let v_queue = ref (0) in
        while (!v_queue < 64) do
          v_phase := (((31 * !v_phase) + v_queued.(!v_queue)) mod 16777213);
          ();
          v_queue := (!v_queue + 1);
          ();
          ()
        done
      end);
      v_checksum := (((31 * !v_checksum) + !v_phase) mod 16777213);
      ();
      v_tick := (!v_tick + 1);
      ();
      ()
    done
  end);
  !v_checksum

let () = Callback.register "benchmark" benchmark
