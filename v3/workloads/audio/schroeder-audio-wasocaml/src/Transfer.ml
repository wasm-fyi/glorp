exception StopLoop
exception NextIteration

let v_long_delay = Array.make 389 0
let v_short_delay = Array.make 233 0
let v_diffusion = Array.make 71 0

let rec benchmark () =
  let v_digest = ref (17) in
  (begin
    let v_mix = ref (0) in
    while (!v_mix < 19) do
      (begin
        let v_i = ref (0) in
        while (!v_i < 389) do
          v_long_delay.(!v_i) <- 0;
          ();
          v_i := (!v_i + 1);
          ();
          ()
        done
      end);
      (begin
        let v_i = ref (0) in
        while (!v_i < 233) do
          v_short_delay.(!v_i) <- 0;
          ();
          v_i := (!v_i + 1);
          ();
          ()
        done
      end);
      (begin
        let v_i = ref (0) in
        while (!v_i < 71) do
          v_diffusion.(!v_i) <- 0;
          ();
          v_i := (!v_i + 1);
          ();
          ()
        done
      end);
      (begin
        let v_sample = ref (0) in
        while (!v_sample < 4900) do
          let v_phase = ref ((((!v_sample * (19 + !v_mix)) + ((!v_sample / 32) * 11)) mod 511)) in
          let v_signal = ref (((!v_phase - 255) * 9)) in
          (if ((!v_sample mod 317) < 3) then begin
            v_signal := (!v_signal + 3390);
            ()
          end else begin
            ()
          end);
          let v_first = ref ((!v_sample mod 389)) in
          let v_second = ref ((!v_sample mod 233)) in
          let v_third = ref ((!v_sample mod 71)) in
          let v_delayed_a = ref (v_long_delay.(!v_first)) in
          let v_delayed_b = ref (v_short_delay.(!v_second)) in
          let v_delayed_c = ref (v_diffusion.(!v_third)) in
          v_long_delay.(!v_first) <- (!v_signal + ((!v_delayed_a * (23 + !v_mix)) / 64));
          v_short_delay.(!v_second) <- (!v_signal + ((!v_delayed_b * (37 - !v_mix)) / 64));
          let v_comb = ref (((!v_delayed_a + !v_delayed_b) / 2)) in
          v_diffusion.(!v_third) <- (!v_comb + ((!v_delayed_c * 17) / 32));
          let v_wet = ref ((!v_delayed_c - ((!v_comb * 17) / 32))) in
          let v_digital = ref ((((!v_signal * 3) + (!v_wet * 5)) / 8)) in
          (if ((!v_sample mod 11) = 0) then begin
            v_digest := ((((!v_digest * 31) + !v_digital) + 16000) mod 16777213);
            ()
          end else begin
            ()
          end);
          ();
          v_sample := (!v_sample + 1);
          ();
          ()
        done
      end);
      ();
      v_mix := (!v_mix + 1);
      ();
      ()
    done
  end);
  !v_digest

let () = Callback.register "benchmark" benchmark
