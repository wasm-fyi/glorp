exception StopLoop
exception NextIteration

let v_amplitude = Array.make 88 0
let v_target_amp = Array.make 88 0
let v_release_tick = Array.make 88 0

let rec p_mix argument_digest argument_value =
  let v_digest = ref argument_digest in
  let v_value = ref argument_value in
  (((!v_digest * 31) + !v_value) mod 16777213)

and benchmark () =
  let v_digest = ref (17) in
  let v_performance = ref (0) in
  (begin
    while (!v_performance < 45) do
      let v_note = ref (0) in
      (begin
        while (!v_note < 88) do
          v_amplitude.(!v_note) <- 0;
          v_release_tick.(!v_note) <- 0;
          v_note := (!v_note + 1);
          ();
          ()
        done
      end);
      let v_tick = ref (0) in
      (begin
        while (!v_tick < 240) do
          let v_attack = ref ((((17 * !v_tick) + (11 * !v_performance)) mod 88)) in
          v_amplitude.(!v_attack) <- (370 + (((19 * !v_tick) + (17 * !v_performance)) mod 600));
          v_release_tick.(!v_attack) <- ((!v_tick + 3) + (!v_tick mod 17));
          let v_pedal = ref ((((!v_tick / 7) + !v_performance) mod 5)) in
          v_note := 0;
          (begin
            while (!v_note < 88) do
              let v_level = ref (v_amplitude.(!v_note)) in
              (if (!v_tick >= v_release_tick.(!v_note)) then begin
                v_level := ((!v_level * (7 + !v_pedal)) / 13);
                ()
              end else begin
                v_level := ((!v_level * 17) / 19);
                ()
              end);
              (if ((!v_note >= 12) && (!v_pedal >= 3)) then begin
                v_level := (!v_level + (v_amplitude.((!v_note - 12)) / 19));
                ()
              end else begin
                ()
              end);
              v_target_amp.(!v_note) <- !v_level;
              v_note := (!v_note + 1);
              ();
              ()
            done
          end);
          v_note := 0;
          let v_envelope = ref (0) in
          (begin
            while (!v_note < 88) do
              v_amplitude.(!v_note) <- v_target_amp.(!v_note);
              v_envelope := (!v_envelope + (v_amplitude.(!v_note) * (1 + (!v_note mod 7))));
              v_note := (!v_note + 1);
              ();
              ()
            done
          end);
          (if ((!v_tick mod 6) = 5) then begin
            v_digest := (p_mix (!v_digest) (!v_envelope));
            ()
          end else begin
            ()
          end);
          v_tick := (!v_tick + 1);
          ();
          ()
        done
      end);
      v_performance := (!v_performance + 1);
      ();
      ()
    done
  end);
  !v_digest

let () = Callback.register "benchmark" benchmark
