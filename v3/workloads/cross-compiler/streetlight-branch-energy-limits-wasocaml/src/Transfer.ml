exception StopLoop
exception NextIteration

let v_electrical_load = Array.make 128 0
let v_illumination = Array.make 128 0
let v_dimming = Array.make 128 0

let rec p_mix argument_digest argument_value =
  let v_digest = ref argument_digest in
  let v_value = ref argument_value in
  (((!v_digest * 31) + !v_value) mod 16777213)

and benchmark () =
  let v_digest = ref (17) in
  let v_city = ref (0) in
  (begin
    while (!v_city < 26) do
      let v_lamp = ref (0) in
      (begin
        while (!v_lamp < 128) do
          v_electrical_load.(!v_lamp) <- 0;
          v_dimming.(!v_lamp) <- 0;
          v_lamp := (!v_lamp + 1);
          ();
          ()
        done
      end);
      let v_step_id = ref (0) in
      (begin
        while (!v_step_id < 217) do
          v_lamp := 0;
          (begin
            while (!v_lamp < 128) do
              v_illumination.(!v_lamp) <- (36 + ((((31 * !v_lamp) + (13 * !v_step_id)) + (79 * !v_city)) mod 144));
              v_lamp := (!v_lamp + 1);
              ();
              ()
            done
          end);
          let v_feeder = ref (0) in
          (begin
            while (!v_feeder < 16) do
              let v_consumed = ref (0) in
              let v_idx = ref (0) in
              (begin
                while (!v_idx < 8) do
                  v_lamp := ((8 * !v_feeder) + !v_idx);
                  let v_need = ref (((v_illumination.(!v_lamp) + v_illumination.(((!v_lamp + 127) mod 128))) / 2)) in
                  (if (((!v_need < 100) && (v_dimming.(!v_lamp) < 7)) && (!v_consumed < 182)) then begin
                    v_dimming.(!v_lamp) <- (v_dimming.(!v_lamp) + 1);
                    ()
                  end else begin
                    (if (((!v_need > 110) || (!v_consumed > 194)) && (v_dimming.(!v_lamp) > 0)) then begin
                      v_dimming.(!v_lamp) <- (v_dimming.(!v_lamp) - 1);
                      ()
                    end else begin
                      ()
                    end);
                    ()
                  end);
                  let v_power = ref ((3 + (5 * v_dimming.(!v_lamp)))) in
                  v_electrical_load.(!v_lamp) <- (((v_electrical_load.(!v_lamp) * 7) + (!v_power * 16)) / 8);
                  v_consumed := (!v_consumed + !v_power);
                  v_idx := (!v_idx + 1);
                  ();
                  ()
                done
              end);
              v_feeder := (!v_feeder + 1);
              ();
              ()
            done
          end);
          v_step_id := (!v_step_id + 1);
          ();
          ()
        done
      end);
      v_lamp := 0;
      (begin
        while (!v_lamp < 128) do
          v_digest := (p_mix (!v_digest) (((v_electrical_load.(!v_lamp) * 9) + v_dimming.(!v_lamp))));
          v_lamp := (!v_lamp + 1);
          ();
          ()
        done
      end);
      v_city := (!v_city + 1);
      ();
      ()
    done
  end);
  !v_digest

let () = Callback.register "benchmark" benchmark
