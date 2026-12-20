exception StopLoop
exception NextIteration

let v_input = Array.make 2048 0
let v_control = Array.make 2048 0

let rec benchmark () =
  let v_digest = ref (17) in
  (begin
    let v_take = ref (0) in
    while (!v_take < 47) do
      (begin
        let v_i = ref (0) in
        while (!v_i < 2048) do
          let v_signal = ref (((((!v_i * 17) + (!v_take * 31)) + ((!v_i / 51) * 5)) mod 511)) in
          v_input.(!v_i) <- ((!v_signal - 255) * 47);
          v_control.(!v_i) <- ((((!v_i * 51) + (!v_take * 11)) + ((!v_i / 37) * 29)) mod 20001);
          ();
          v_i := (!v_i + 1);
          ();
          ()
        done
      end);
      let v_envelope = ref (0) in
      let v_gain = ref (4096) in
      (begin
        let v_i = ref (0) in
        while (!v_i < 2048) do
          let v_weight = ref ((if (v_control.(!v_i) > !v_envelope) then 5 else 71)) in
          v_envelope := (((!v_envelope * !v_weight) + (v_control.(!v_i) * (72 - !v_weight))) / 72);
          let v_threshold = ref ((2400 + ((!v_take * 71) mod 2900))) in
          let v_desired = ref (4096) in
          (if (!v_envelope > !v_threshold) then begin
            v_desired := (((!v_threshold + ((!v_envelope - !v_threshold) / 4)) * 4096) / !v_envelope);
            ()
          end else begin
            ()
          end);
          let v_balance = ref ((if (!v_desired < !v_gain) then 2 else 15)) in
          v_gain := (((!v_gain * !v_balance) + (!v_desired * (16 - !v_balance))) / 16);
          let v_sample = ref (((v_input.(!v_i) * !v_gain) / 4096)) in
          v_digest := (((((!v_digest * 31) + !v_sample) + 16000) + (!v_envelope mod 111)) mod 16777213);
          ();
          v_i := (!v_i + 1);
          ();
          ()
        done
      end);
      ();
      v_take := (!v_take + 1);
      ();
      ()
    done
  end);
  !v_digest

let () = Callback.register "benchmark" benchmark
