exception StopLoop
exception NextIteration

let v_temperature = Array.make 1344 0
let v_quantity = Array.make 1344 0
let v_age = Array.make 1344 0
let v_spoiled = Array.make 1344 0
let v_shipped = Array.make 1344 0
let v_budget = Array.make 24 0

let rec p_lesser argument_first argument_second =
  let v_first = ref argument_first in
  let v_second = ref argument_second in
  (if (!v_first < !v_second) then !v_first else !v_second)

and benchmark () =
  (begin
    let v_room = ref (0) in
    while (!v_room < 1344) do
      v_temperature.(!v_room) <- (10 + ((11 * !v_room) mod 21));
      v_quantity.(!v_room) <- (30 + ((19 * !v_room) mod 65));
      v_age.(!v_room) <- (!v_room mod 7);
      v_spoiled.(!v_room) <- 0;
      v_shipped.(!v_room) <- 0;
      ();
      v_room := (!v_room + 1);
      ();
      ()
    done
  end);
  let v_checksum = ref (17) in
  (begin
    let v_tick = ref (0) in
    while (!v_tick < 72) do
      (begin
        let v_depot = ref (0) in
        while (!v_depot < 24) do
          v_budget.(!v_depot) <- (130 + (((37 * !v_depot) + (29 * !v_tick)) mod 613));
          ();
          v_depot := (!v_depot + 1);
          ();
          ()
        done
      end);
      let v_digest = ref ((17 + !v_tick)) in
      (begin
        let v_room = ref (0) in
        while (!v_room < 1344) do
          let v_depot = ref ((!v_room mod 24)) in
          let v_desired = ref ((11 + (!v_room mod 13))) in
          v_temperature.(!v_room) <- (v_temperature.(!v_room) + (((((17 * !v_depot) + (11 * !v_tick)) + v_quantity.(!v_room)) mod 15) + (v_quantity.(!v_room) / 24)));
          let v_need = ref ((if (v_temperature.(!v_room) > !v_desired) then (v_temperature.(!v_room) - !v_desired) else 0)) in
          let v_cooling = ref ((p_lesser (!v_need) ((p_lesser (17) (v_budget.(!v_depot)))))) in
          v_budget.(!v_depot) <- (v_budget.(!v_depot) - !v_cooling);
          v_temperature.(!v_room) <- (v_temperature.(!v_room) - !v_cooling);
          v_age.(!v_room) <- (v_age.(!v_room) + 1);
          (if ((v_temperature.(!v_room) > 30) && (v_age.(!v_room) > 4)) then begin
            let v_waste = ref ((p_lesser ((1 + ((v_temperature.(!v_room) - 28) / 2))) (v_quantity.(!v_room)))) in
            v_quantity.(!v_room) <- (v_quantity.(!v_room) - !v_waste);
            v_spoiled.(!v_room) <- (v_spoiled.(!v_room) + !v_waste);
            ()
          end else begin
            ()
          end);
          (if (((!v_depot + v_age.(!v_room)) mod 7) = 0) then begin
            let v_outbound = ref ((p_lesser ((((7 * !v_tick) + (11 * !v_depot)) mod 29)) (v_quantity.(!v_room)))) in
            v_quantity.(!v_room) <- (v_quantity.(!v_room) - !v_outbound);
            v_shipped.(!v_room) <- (v_shipped.(!v_room) + !v_outbound);
            ()
          end else begin
            ()
          end);
          (if (v_quantity.(!v_room) < 12) then begin
            v_quantity.(!v_room) <- (30 + (((13 * !v_depot) + (17 * !v_tick)) mod 65));
            v_age.(!v_room) <- 0;
            ()
          end else begin
            ()
          end);
          let v_result = ref (((((v_temperature.(!v_room) + (3 * v_quantity.(!v_room))) + (7 * v_spoiled.(!v_room))) + (13 * v_shipped.(!v_room))) + !v_cooling)) in
          v_digest := (((31 * !v_digest) + !v_result) mod 16777213);
          ();
          v_room := (!v_room + 1);
          ();
          ()
        done
      end);
      (begin
        let v_depot = ref (0) in
        while (!v_depot < 24) do
          v_digest := (((31 * !v_digest) + v_budget.(!v_depot)) mod 16777213);
          ();
          v_depot := (!v_depot + 1);
          ();
          ()
        done
      end);
      v_checksum := (((31 * !v_checksum) + !v_digest) mod 16777213);
      ();
      v_tick := (!v_tick + 1);
      ();
      ()
    done
  end);
  !v_checksum

let () = Callback.register "benchmark" benchmark
