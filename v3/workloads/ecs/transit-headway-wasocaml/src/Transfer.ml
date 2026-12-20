exception StopLoop
exception NextIteration

let v_waiting = Array.make 288 0
let v_release = Array.make 288 0
let v_stop = Array.make 384 0
let v_travel = Array.make 384 0
let v_riders = Array.make 384 0
let v_revenue = Array.make 384 0

let rec p_lesser argument_first argument_second =
  let v_first = ref argument_first in
  let v_second = ref argument_second in
  (if (!v_first < !v_second) then !v_first else !v_second)

and benchmark () =
  (begin
    let v_station = ref (0) in
    while (!v_station < 288) do
      v_waiting.(!v_station) <- 0;
      v_release.(!v_station) <- 0;
      ();
      v_station := (!v_station + 1);
      ();
      ()
    done
  end);
  (begin
    let v_train = ref (0) in
    while (!v_train < 384) do
      v_stop.(!v_train) <- ((!v_train / 12) mod 24);
      v_travel.(!v_train) <- ((7 * !v_train) mod 19);
      v_riders.(!v_train) <- (!v_train mod 43);
      v_revenue.(!v_train) <- 0;
      ();
      v_train := (!v_train + 1);
      ();
      ()
    done
  end);
  let v_checksum = ref (17) in
  (begin
    let v_tick = ref (0) in
    while (!v_tick < 72) do
      let v_phase = ref (17) in
      (begin
        let v_station = ref (0) in
        while (!v_station < 288) do
          v_waiting.(!v_station) <- (v_waiting.(!v_station) + ((((17 * !v_station) + (31 * !v_tick)) + (13 * (!v_tick / 7))) mod 19));
          ();
          v_station := (!v_station + 1);
          ();
          ()
        done
      end);
      (begin
        let v_train = ref (0) in
        while (!v_train < 384) do
          let v_line = ref ((!v_train mod 12)) in
          let v_station = ref (((24 * !v_line) + v_stop.(!v_train))) in
          let v_capacity = ref ((43 + (!v_train mod 35))) in
          (if (v_travel.(!v_train) > 0) then begin
            v_travel.(!v_train) <- (v_travel.(!v_train) - 1);
            ()
          end else begin
            (if (!v_tick >= v_release.(!v_station)) then begin
              let v_alighting = ref ((p_lesser (v_riders.(!v_train)) (((((11 * !v_tick) + (17 * v_stop.(!v_train))) + v_riders.(!v_train)) mod 21)))) in
              v_riders.(!v_train) <- (v_riders.(!v_train) - !v_alighting);
              let v_boarding = ref ((p_lesser ((!v_capacity - v_riders.(!v_train))) (v_waiting.(!v_station)))) in
              v_riders.(!v_train) <- (v_riders.(!v_train) + !v_boarding);
              v_revenue.(!v_train) <- (v_revenue.(!v_train) + (!v_boarding * (2 + (!v_line mod 4))));
              v_waiting.(!v_station) <- (v_waiting.(!v_station) - !v_boarding);
              v_release.(!v_station) <- ((!v_tick + 1) + (!v_boarding / 17));
              v_travel.(!v_train) <- ((2 + (((19 * !v_station) + !v_line) mod 9)) + (!v_boarding / 12));
              v_stop.(!v_train) <- ((v_stop.(!v_train) + 1) mod 24);
              ()
            end else begin
              ()
            end);
            ()
          end);
          v_phase := ((((((31 * !v_phase) + (7 * v_riders.(!v_train))) + v_revenue.(!v_train)) + (13 * v_stop.(!v_train))) + v_travel.(!v_train)) mod 16777213);
          ();
          v_train := (!v_train + 1);
          ();
          ()
        done
      end);
      (begin
        let v_station = ref (0) in
        while (!v_station < 288) do
          v_phase := (((31 * !v_phase) + v_waiting.(!v_station)) mod 16777213);
          ();
          v_station := (!v_station + 1);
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
