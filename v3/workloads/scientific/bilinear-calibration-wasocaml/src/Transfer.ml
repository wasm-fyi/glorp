exception StopLoop
exception NextIteration

let v_correction = Array.make 88 0

let rec benchmark () =
  let v_digest = ref (17) in
  (begin
    let v_calibration = ref (0) in
    while (!v_calibration < 28) do
      (begin
        let v_temp = ref (0) in
        while (!v_temp < 8) do
          (begin
            let v_effort = ref (0) in
            while (!v_effort < 11) do
              v_correction.(((!v_temp * 11) + !v_effort)) <- (((((!v_temp * 17) + ((!v_effort * !v_effort) * 9)) + (!v_calibration * 7)) mod 255) - 91);
              ();
              v_effort := (!v_effort + 1);
              ();
              ()
            done
          end);
          ();
          v_temp := (!v_temp + 1);
          ();
          ()
        done
      end);
      (begin
        let v_observation = ref (0) in
        while (!v_observation < 3900) do
          let v_effort_coordinate = ref ((((!v_observation * 137) + ((!v_observation / 21) * 17)) mod 640)) in
          let v_temp_coordinate = ref (((((!v_observation * 23) + (!v_calibration * 17)) + ((!v_observation / 17) * 3)) mod 448)) in
          let v_column = ref ((!v_effort_coordinate / 64)) in
          let v_row = ref ((!v_temp_coordinate / 64)) in
          let v_fx = ref ((!v_effort_coordinate mod 64)) in
          let v_fy = ref ((!v_temp_coordinate mod 64)) in
          let v_index = ref (((!v_row * 11) + !v_column)) in
          let v_low = ref (((v_correction.(!v_index) * (64 - !v_fx)) + (v_correction.((!v_index + 1)) * !v_fx))) in
          let v_high = ref (((v_correction.((!v_index + 11)) * (64 - !v_fx)) + (v_correction.((!v_index + 12)) * !v_fx))) in
          let v_adjustment = ref ((((!v_low * (64 - !v_fy)) + (!v_high * !v_fy)) / 4096)) in
          let v_nominal = ref ((((!v_effort_coordinate * 21) / 64) + 47)) in
          v_digest := (((((!v_digest * 31) + !v_nominal) + !v_adjustment) + 111) mod 16777213);
          ();
          v_observation := (!v_observation + 1);
          ();
          ()
        done
      end);
      ();
      v_calibration := (!v_calibration + 1);
      ();
      ()
    done
  end);
  !v_digest

let () = Callback.register "benchmark" benchmark
