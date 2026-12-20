exception StopLoop
exception NextIteration

let v_energy = Array.make 3072 0
let v_outages = Array.make 3072 0
let v_delivered = Array.make 3072 0

let rec p_lesser argument_first argument_second =
  let v_first = ref argument_first in
  let v_second = ref argument_second in
  (if (!v_first < !v_second) then !v_first else !v_second)

and benchmark () =
  (begin
    let v_site = ref (0) in
    while (!v_site < 3072) do
      v_energy.(!v_site) <- ((7 * !v_site) mod 49);
      v_outages.(!v_site) <- 0;
      v_delivered.(!v_site) <- 0;
      ();
      v_site := (!v_site + 1);
      ();
      ()
    done
  end);
  let v_checksum = ref (17) in
  (begin
    let v_tick = ref (0) in
    while (!v_tick < 72) do
      (begin
        let v_bus = ref (0) in
        while (!v_bus < 32) do
          let v_cloud = ref (((((7 * !v_bus) + (29 * !v_tick)) + (3 * (!v_tick / 9))) mod 73)) in
          let v_available = ref (0) in
          (begin
            let v_connection = ref (0) in
            while (!v_connection < 96) do
              let v_site = ref ((!v_bus + (32 * !v_connection))) in
              let v_exposure = ref (((100 - !v_cloud) - ((17 * !v_site) mod 32))) in
              (if (!v_exposure > 0) then begin
                v_available := (!v_available + ((((13 * !v_site) mod 61) * !v_exposure) / 100));
                ()
              end else begin
                ()
              end);
              (if (!v_cloud > 50) then begin
                let v_discharge = ref ((p_lesser ((3 + (!v_site mod 11))) (v_energy.(!v_site)))) in
                v_energy.(!v_site) <- (v_energy.(!v_site) - !v_discharge);
                v_available := (!v_available + !v_discharge);
                ()
              end else begin
                ()
              end);
              ();
              v_connection := (!v_connection + 1);
              ();
              ()
            done
          end);
          (begin
            let v_priority = ref (0) in
            while (!v_priority < 2) do
              (begin
                let v_connection = ref (0) in
                while (!v_connection < 96) do
                  let v_site = ref ((!v_bus + (32 * !v_connection))) in
                  let v_essential = ref ((if (((!v_site / 32) mod 3) = 0) then 0 else 1)) in
                  (if (!v_essential = !v_priority) then begin
                    let v_demand = ref (((2 + ((7 * !v_site) mod 31)) + (((7 * !v_tick) + !v_bus) mod 12))) in
                    v_delivered.(!v_site) <- (p_lesser (!v_demand) (!v_available));
                    (if (v_delivered.(!v_site) < !v_demand) then begin
                      v_outages.(!v_site) <- (v_outages.(!v_site) + 1);
                      ()
                    end else begin
                      ()
                    end);
                    v_available := (!v_available - v_delivered.(!v_site));
                    ()
                  end else begin
                    ()
                  end);
                  ();
                  v_connection := (!v_connection + 1);
                  ();
                  ()
                done
              end);
              ();
              v_priority := (!v_priority + 1);
              ();
              ()
            done
          end);
          (begin
            let v_connection = ref (0) in
            while (!v_connection < 96) do
              let v_site = ref ((!v_bus + (32 * !v_connection))) in
              let v_storage = ref (((49 + (!v_site mod 43)) - v_energy.(!v_site))) in
              let v_charge = ref ((p_lesser (!v_storage) ((p_lesser ((3 + (!v_site mod 11))) (!v_available))))) in
              v_energy.(!v_site) <- (v_energy.(!v_site) + !v_charge);
              v_available := (!v_available - !v_charge);
              ();
              v_connection := (!v_connection + 1);
              ();
              ()
            done
          end);
          ();
          v_bus := (!v_bus + 1);
          ();
          ()
        done
      end);
      let v_phase = ref ((17 + !v_tick)) in
      (begin
        let v_site = ref (0) in
        while (!v_site < 3072) do
          v_phase := (((((31 * !v_phase) + (13 * v_energy.(!v_site))) + (17 * v_outages.(!v_site))) + (7 * v_delivered.(!v_site))) mod 16777213);
          ();
          v_site := (!v_site + 1);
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
