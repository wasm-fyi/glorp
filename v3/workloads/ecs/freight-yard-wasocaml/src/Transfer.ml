exception StopLoop
exception NextIteration

let v_cargo = Array.make 3072 0
let v_destination = Array.make 3072 0
let v_urgency = Array.make 3072 0
let v_lane = Array.make 3072 0
let v_distance = Array.make 3072 0
let v_fuel = Array.make 3072 0
let v_delay = Array.make 3072 0
let v_rejects = Array.make 3072 0

let rec benchmark () =
  (begin
    let v_shipment = ref (0) in
    while (!v_shipment < 3072) do
      v_cargo.(!v_shipment) <- (((!v_shipment * 41) mod 113) + 1);
      v_destination.(!v_shipment) <- ((!v_shipment / 7) mod 12);
      v_urgency.(!v_shipment) <- ((!v_shipment / 11) mod 9);
      v_lane.(!v_shipment) <- (!v_shipment mod 12);
      v_distance.(!v_shipment) <- ((!v_shipment * 11) mod 111);
      v_fuel.(!v_shipment) <- (83 + (!v_shipment mod 79));
      v_delay.(!v_shipment) <- (!v_shipment mod 5);
      v_rejects.(!v_shipment) <- 0;
      ();
      v_shipment := (!v_shipment + 1);
      ();
      ()
    done
  end);
  let v_checksum = ref (17) in
  (begin
    let v_tick = ref (0) in
    while (!v_tick < 72) do
      let v_phase = ref ((17 + !v_tick)) in
      (begin
        let v_i = ref (0) in
        while (!v_i < 3072) do
          (if (v_delay.(!v_i) = 0) then begin
            let v_consumption = ref (((((v_cargo.(!v_i) + (3 * v_lane.(!v_i))) + !v_tick) mod 13) + 1)) in
            (if (!v_consumption > v_fuel.(!v_i)) then begin
              v_fuel.(!v_i) <- (91 + (v_cargo.(!v_i) mod 17));
              ()
            end else begin
              v_fuel.(!v_i) <- (v_fuel.(!v_i) - !v_consumption);
              let v_travel = ref (((v_distance.(!v_i) + v_urgency.(!v_i)) + 1)) in
              v_lane.(!v_i) <- ((v_lane.(!v_i) + ((!v_travel / 120) * (1 + (v_urgency.(!v_i) mod 3)))) mod 12);
              v_distance.(!v_i) <- (!v_travel mod 120);
              ()
            end);
            ()
          end else begin
            ()
          end);
          (if (v_delay.(!v_i) <> 0) then begin
            v_delay.(!v_i) <- (v_delay.(!v_i) - 1);
            ()
          end else begin
            (if ((v_lane.(!v_i) = v_destination.(!v_i)) && (v_distance.(!v_i) < 16)) then begin
              let v_ticket = ref ((((!v_tick + v_fuel.(!v_i)) + v_urgency.(!v_i)) mod 7)) in
              (if (!v_ticket < 2) then begin
                v_delay.(!v_i) <- (2 + !v_ticket);
                v_rejects.(!v_i) <- (v_rejects.(!v_i) + 1);
                ()
              end else begin
                v_destination.(!v_i) <- ((v_destination.(!v_i) + 5) mod 12);
                v_urgency.(!v_i) <- ((v_urgency.(!v_i) + 2) mod 9);
                v_cargo.(!v_i) <- ((((v_cargo.(!v_i) * 11) + !v_ticket) mod 113) + 1);
                ()
              end);
              ()
            end else begin
              ()
            end);
            ()
          end);
          let v_reading = ref (((((v_distance.(!v_i) + (7 * v_lane.(!v_i))) + (11 * v_rejects.(!v_i))) + v_cargo.(!v_i)) + (5 * v_destination.(!v_i)))) in
          v_phase := (((31 * !v_phase) + !v_reading) mod 16777213);
          ();
          v_i := (!v_i + 1);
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
