exception StopLoop
exception NextIteration

let v_real_part = Array.make 1752 0
let v_imag_part = Array.make 1752 0

let rec benchmark () =
  let v_digest = ref (17) in
  (begin
    let v_burst = ref (0) in
    while (!v_burst < 47) do
      let v_baseline_i = ref ((((!v_burst * 13) mod 31) - 15)) in
      let v_baseline_q = ref ((((!v_burst * 17) mod 29) - 14)) in
      (begin
        let v_i = ref (0) in
        while (!v_i < 1752) do
          let v_symbol = ref (((((!v_i * 57) + ((!v_i / 19) * 37)) + (!v_burst * 31)) mod 16)) in
          let v_expected_i = ref ((if (!v_i < 32) then (~-(54)) else ((36 * (!v_symbol mod 4)) - 54))) in
          let v_expected_q = ref ((if (!v_i < 32) then 54 else ((36 * (!v_symbol / 4)) - 54))) in
          let v_offset_i = ref ((((((!v_i * 13) + (!v_burst * 17)) + ((!v_i / 11) * 3)) mod 29) - 14)) in
          let v_offset_q = ref ((((((!v_i * 7) + (!v_burst * 19)) + ((!v_i / 31) * 3)) mod 27) - 13)) in
          v_real_part.(!v_i) <- ((!v_expected_i + !v_baseline_i) + !v_offset_i);
          v_imag_part.(!v_i) <- ((!v_expected_q + !v_baseline_q) + !v_offset_q);
          ();
          v_i := (!v_i + 1);
          ();
          ()
        done
      end);
      let v_mean_i = ref (0) in
      let v_mean_q = ref (0) in
      (begin
        let v_pilot = ref (0) in
        while (!v_pilot < 32) do
          v_mean_i := (!v_mean_i + (v_real_part.(!v_pilot) + 54));
          v_mean_q := (!v_mean_q + (v_imag_part.(!v_pilot) - 54));
          ();
          v_pilot := (!v_pilot + 1);
          ();
          ()
        done
      end);
      v_mean_i := (!v_mean_i / 32);
      v_mean_q := (!v_mean_q / 32);
      (begin
        let v_i = ref (32) in
        while (!v_i < 1752) do
          let v_measured_i = ref ((v_real_part.(!v_i) - !v_mean_i)) in
          let v_measured_q = ref ((v_imag_part.(!v_i) - !v_mean_q)) in
          let v_best = ref (99999) in
          let v_label = ref (0) in
          (begin
            let v_symbol = ref (0) in
            while (!v_symbol < 16) do
              let v_dx = ref ((!v_measured_i - ((36 * (!v_symbol mod 4)) - 54))) in
              let v_dy = ref ((!v_measured_q - ((36 * (!v_symbol / 4)) - 54))) in
              let v_distance = ref (((!v_dx * !v_dx) + (!v_dy * !v_dy))) in
              (if (!v_distance < !v_best) then begin
                v_best := !v_distance;
                v_label := !v_symbol;
                ()
              end else begin
                ()
              end);
              ();
              v_symbol := (!v_symbol + 1);
              ();
              ()
            done
          end);
          v_digest := ((((!v_digest * 31) + (!v_label * 7)) + (!v_best mod 101)) mod 16777213);
          ();
          v_i := (!v_i + 1);
          ();
          ()
        done
      end);
      ();
      v_burst := (!v_burst + 1);
      ();
      ()
    done
  end);
  !v_digest

let () = Callback.register "benchmark" benchmark
