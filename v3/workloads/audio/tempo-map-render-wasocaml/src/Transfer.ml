exception StopLoop
exception NextIteration

let v_tempoTicks = Array.make 73 0
let v_tempoValues = Array.make 73 0
let v_eventTicks = Array.make 369 0
let v_eventVoices = Array.make 369 0

let rec benchmark () =
  let v_digest = ref (17) in
  (begin
    let v_sequence = ref (0) in
    while (!v_sequence < 29) do
      v_tempoTicks.(0) <- 0;
      (begin
        let v_ratio = ref (0) in
        while (!v_ratio < 73) do
          (if (!v_ratio > 0) then begin
            v_tempoTicks.(!v_ratio) <- ((v_tempoTicks.((!v_ratio - 1)) + 41) + (((!v_ratio * 151) + (!v_sequence * 37)) mod 487));
            ()
          end else begin
            ()
          end);
          v_tempoValues.(!v_ratio) <- (240000 + (((!v_ratio * 6713) + (!v_sequence * 11807)) mod 700000));
          ();
          v_ratio := (!v_ratio + 1);
          ();
          ()
        done
      end);
      let v_tick = ref (0) in
      (begin
        let v_event = ref (0) in
        while (!v_event < 369) do
          v_tick := (!v_tick + (3 + ((((!v_event * 17) + (!v_sequence * 13)) + ((!v_event / 21) * 31)) mod 71)));
          v_eventTicks.(!v_event) <- !v_tick;
          v_eventVoices.(!v_event) <- (((!v_event * 31) + (!v_sequence * 17)) mod 163);
          ();
          v_event := (!v_event + 1);
          ();
          ()
        done
      end);
      let v_tempo = ref (0) in
      let v_clockTick = ref (0) in
      let v_micros = ref (0) in
      let v_fraction = ref (0) in
      (begin
        let v_event = ref (0) in
        while (!v_event < 369) do
          let v_target = ref (v_eventTicks.(!v_event)) in
          (begin
            while (((!v_tempo + 1) < 73) && (v_tempoTicks.((!v_tempo + 1)) <= !v_target)) do
              let v_boundary = ref (v_tempoTicks.((!v_tempo + 1))) in
              let v_scaled = ref ((((!v_boundary - !v_clockTick) * v_tempoValues.(!v_tempo)) + !v_fraction)) in
              v_micros := (!v_micros + (!v_scaled / 480));
              v_fraction := (!v_scaled mod 480);
              v_clockTick := !v_boundary;
              v_tempo := (!v_tempo + 1);
              ();
              ()
            done
          end);
          let v_scaled = ref ((((!v_target - !v_clockTick) * v_tempoValues.(!v_tempo)) + !v_fraction)) in
          v_micros := (!v_micros + (!v_scaled / 480));
          v_fraction := (!v_scaled mod 480);
          v_clockTick := !v_target;
          v_digest := ((((((!v_digest * 31) + (!v_micros mod 100003)) + (7 * v_eventVoices.(!v_event))) + (13 * !v_tempo)) + !v_fraction) mod 16777213);
          ();
          v_event := (!v_event + 1);
          ();
          ()
        done
      end);
      ();
      v_sequence := (!v_sequence + 1);
      ();
      ()
    done
  end);
  !v_digest

let () = Callback.register "benchmark" benchmark
