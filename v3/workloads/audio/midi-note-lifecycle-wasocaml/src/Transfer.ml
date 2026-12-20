exception StopLoop
exception NextIteration

let v_midi = Array.make 1792 0
let v_begin = Array.make 128 0

let rec p_encode argument_track =
  let v_track = ref argument_track in
  v_midi.(0) <- 77;
  v_midi.(1) <- 84;
  v_midi.(2) <- 104;
  v_midi.(3) <- 100;
  v_midi.(4) <- 0;
  v_midi.(5) <- 0;
  v_midi.(6) <- 0;
  v_midi.(7) <- 6;
  v_midi.(8) <- 0;
  v_midi.(9) <- 0;
  v_midi.(10) <- 0;
  v_midi.(11) <- 1;
  v_midi.(12) <- 1;
  v_midi.(13) <- 224;
  v_midi.(14) <- 77;
  v_midi.(15) <- 84;
  v_midi.(16) <- 114;
  v_midi.(17) <- 107;
  let v_offset = ref (22) in
  let v_running = ref (0) in
  (begin
    let v_note = ref (0) in
    while (!v_note < 312) do
      let v_ticks = ref ((1 + ((((41 * !v_note) + (27 * !v_track)) + (13 * (!v_note / 17))) mod 183))) in
      (if (!v_ticks >= 128) then begin
        v_midi.(!v_offset) <- (128 + (!v_ticks / 128));
        v_offset := (!v_offset + 1);
        ()
      end else begin
        ()
      end);
      v_midi.(!v_offset) <- (!v_ticks mod 128);
      v_offset := (!v_offset + 1);
      let v_status = ref ((if ((((!v_note + (!v_note / 13)) + !v_track) mod 9) < 6) then 144 else 128)) in
      (if (!v_status <> !v_running) then begin
        v_midi.(!v_offset) <- !v_status;
        v_offset := (!v_offset + 1);
        v_running := !v_status;
        ()
      end else begin
        ()
      end);
      v_midi.(!v_offset) <- (36 + ((((13 * !v_note) + ((!v_note / 7) * 7)) + (19 * !v_track)) mod 51));
      v_midi.((!v_offset + 1)) <- (if (!v_status = 144) then (1 + (((17 * !v_note) + (7 * !v_track)) mod 120)) else 0);
      v_offset := (!v_offset + 2);
      ();
      v_note := (!v_note + 1);
      ();
      ()
    done
  end);
  v_midi.(!v_offset) <- 0;
  v_midi.((!v_offset + 1)) <- 255;
  v_midi.((!v_offset + 2)) <- 47;
  v_midi.((!v_offset + 3)) <- 0;
  v_offset := (!v_offset + 4);
  v_midi.(18) <- 0;
  v_midi.(19) <- 0;
  v_midi.(20) <- ((!v_offset - 22) / 256);
  v_midi.(21) <- ((!v_offset - 22) mod 256);
  !v_offset

and p_measure argument_length argument_seed =
  let v_length = ref argument_length in
  let v_seed = ref argument_seed in
  let exception AppReturn of int in
  try
    (if ((((v_midi.(0) <> 77) || (v_midi.(1) <> 84)) || (v_midi.(2) <> 104)) || (v_midi.(3) <> 100)) then begin
      raise (AppReturn ((~-(1))));
      ()
    end else begin
      ()
    end);
    (if (((v_midi.(20) * 256) + v_midi.(21)) <> (!v_length - 22)) then begin
      raise (AppReturn ((~-(1))));
      ()
    end else begin
      ()
    end);
    (begin
      let v_key = ref (0) in
      while (!v_key < 128) do
        v_begin.(!v_key) <- (~-(1));
        ();
        v_key := (!v_key + 1);
        ();
        ()
      done
    end);
    let v_offset = ref (22) in
    let v_clock = ref (0) in
    let v_current = ref (0) in
    let v_peak = ref (0) in
    let v_status = ref (0) in
    let v_digest = ref (!v_seed) in
    (begin
      try
        while (!v_offset < !v_length) do
          let v_delta = ref (0) in
          (begin
            while ((!v_offset < !v_length) && (v_midi.(!v_offset) >= 128)) do
              v_delta := ((!v_delta * 128) + (v_midi.(!v_offset) mod 128));
              v_offset := (!v_offset + 1);
              ();
              ()
            done
          end);
          v_delta := ((!v_delta * 128) + (v_midi.(!v_offset) mod 128));
          v_offset := (!v_offset + 1);
          v_clock := (!v_clock + !v_delta);
          (if (v_midi.(!v_offset) = 255) then begin
            raise StopLoop;
            ()
          end else begin
            ()
          end);
          (if (v_midi.(!v_offset) >= 128) then begin
            v_status := v_midi.(!v_offset);
            v_offset := (!v_offset + 1);
            ()
          end else begin
            ()
          end);
          let v_key = ref (v_midi.(!v_offset)) in
          let v_velocity = ref (v_midi.((!v_offset + 1))) in
          v_offset := (!v_offset + 2);
          (if (v_begin.(!v_key) >= 0) then begin
            v_digest := ((((31 * !v_digest) + (3 * (!v_clock - v_begin.(!v_key)))) + !v_key) mod 16777213);
            v_begin.(!v_key) <- (~-(1));
            v_current := (!v_current - 1);
            ()
          end else begin
            ()
          end);
          (if ((!v_status = 144) && (!v_velocity > 0)) then begin
            v_begin.(!v_key) <- !v_clock;
            v_current := (!v_current + 1);
            (if (!v_current > !v_peak) then begin
              v_peak := !v_current;
              ()
            end else begin
              ()
            end);
            ()
          end else begin
            ()
          end);
          ();
          ()
        done
      with StopLoop -> ()
    end);
    (begin
      let v_key = ref (0) in
      while (!v_key < 128) do
        (if (v_begin.(!v_key) >= 0) then begin
          v_digest := ((((31 * !v_digest) + (3 * (!v_clock - v_begin.(!v_key)))) + !v_key) mod 16777213);
          ()
        end else begin
          ()
        end);
        ();
        v_key := (!v_key + 1);
        ();
        ()
      done
    end);
    raise (AppReturn ((((((31 * !v_digest) + (11 * !v_peak)) + !v_length) + !v_clock) mod 16777213)));
    ();
    0
  with AppReturn result -> result

and benchmark () =
  let v_digest = ref (17) in
  (begin
    let v_track = ref (0) in
    while (!v_track < 95) do
      v_digest := (p_measure ((p_encode (!v_track))) (!v_digest));
      ();
      v_track := (!v_track + 1);
      ();
      ()
    done
  end);
  !v_digest

let () = Callback.register "benchmark" benchmark
