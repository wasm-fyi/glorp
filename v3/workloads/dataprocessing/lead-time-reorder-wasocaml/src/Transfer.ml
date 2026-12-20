exception StopLoop
exception NextIteration

let v_stock = Array.make 32 0
let v_pipeline = Array.make 384 0
let v_estimate = Array.make 32 0
let v_pending = Array.make 32 0

let rec benchmark () =
  let v_digest = ref (17) in
  (begin
    let v_scenario = ref (0) in
    while (!v_scenario < 53) do
      (begin
        let v_i = ref (0) in
        while (!v_i < 384) do
          v_pipeline.(!v_i) <- 0;
          ();
          v_i := (!v_i + 1);
          ();
          ()
        done
      end);
      (begin
        let v_part = ref (0) in
        while (!v_part < 32) do
          v_stock.(!v_part) <- (51 + (((!v_part * 7) + (!v_scenario * 31)) mod 63));
          v_estimate.(!v_part) <- 96;
          v_pending.(!v_part) <- 0;
          ();
          v_part := (!v_part + 1);
          ();
          ()
        done
      end);
      (begin
        let v_day = ref (0) in
        while (!v_day < 138) do
          (begin
            let v_part = ref (0) in
            while (!v_part < 32) do
              let v_open = ref (((!v_part * 12) + (!v_day mod 12))) in
              let v_arriving = ref (v_pipeline.(!v_open)) in
              v_stock.(!v_part) <- (v_stock.(!v_part) + !v_arriving);
              v_pending.(!v_part) <- (v_pending.(!v_part) - !v_arriving);
              v_pipeline.(!v_open) <- 0;
              let v_rush = ref ((if ((((!v_day + (!v_part * 3)) + !v_scenario) mod 37) < 4) then 15 else 0)) in
              let v_demand = ref (((((((!v_day * 11) + (!v_part * 19)) + (!v_scenario * 7)) + ((!v_day / 13) * 17)) mod 21) + !v_rush)) in
              let v_provided = ref ((if (v_stock.(!v_part) < !v_demand) then v_stock.(!v_part) else !v_demand)) in
              v_stock.(!v_part) <- (v_stock.(!v_part) - !v_provided);
              v_estimate.(!v_part) <- (((7 * v_estimate.(!v_part)) + (!v_demand * 8)) / 8);
              let v_lead = ref ((2 + ((((!v_day / 13) + (!v_part * 3)) + !v_scenario) mod 9))) in
              let v_safety = ref ((10 + (!v_part mod 11))) in
              let v_target = ref ((((v_estimate.(!v_part) * (!v_lead + 2)) / 8) + !v_safety)) in
              let v_position = ref ((v_stock.(!v_part) + v_pending.(!v_part))) in
              (if (!v_position < !v_target) then begin
                let v_packs = ref ((((!v_target - !v_position) + 7) / 8)) in
                let v_units = ref ((!v_packs * 8)) in
                let v_slot = ref (((!v_part * 12) + ((!v_day + !v_lead) mod 12))) in
                v_pipeline.(!v_slot) <- (v_pipeline.(!v_slot) + !v_units);
                v_pending.(!v_part) <- (v_pending.(!v_part) + !v_units);
                v_digest := ((((!v_digest * 31) + (7 * !v_units)) + !v_day) mod 16777213);
                ()
              end else begin
                ()
              end);
              v_digest := (((((!v_digest * 31) + (17 * (!v_demand - !v_provided))) + v_stock.(!v_part)) + !v_part) mod 16777213);
              ();
              v_part := (!v_part + 1);
              ();
              ()
            done
          end);
          ();
          v_day := (!v_day + 1);
          ();
          ()
        done
      end);
      ();
      v_scenario := (!v_scenario + 1);
      ();
      ()
    done
  end);
  !v_digest

let () = Callback.register "benchmark" benchmark
