exception StopLoop
exception NextIteration

let v_wave = Array.make 2800 0

let rec p_eightBits argument_pos argument_a argument_b argument_c argument_d =
  let v_pos = ref argument_pos in
  let v_a = ref argument_a in
  let v_b = ref argument_b in
  let v_c = ref argument_c in
  let v_d = ref argument_d in
  v_wave.(!v_pos) <- !v_a;
  v_wave.((!v_pos + 1)) <- !v_b;
  v_wave.((!v_pos + 2)) <- !v_c;
  v_wave.((!v_pos + 3)) <- !v_d;
  ()

and p_tagAt argument_pos argument_a argument_b argument_c argument_d =
  let v_pos = ref argument_pos in
  let v_a = ref argument_a in
  let v_b = ref argument_b in
  let v_c = ref argument_c in
  let v_d = ref argument_d in
  ((((v_wave.(!v_pos) = !v_a) && (v_wave.((!v_pos + 1)) = !v_b)) && (v_wave.((!v_pos + 2)) = !v_c)) && (v_wave.((!v_pos + 3)) = !v_d))

and p_write16 argument_pos argument_value =
  let v_pos = ref argument_pos in
  let v_value = ref argument_value in
  let v_word = ref ((if (!v_value < 0) then (!v_value + 65536) else !v_value)) in
  v_wave.(!v_pos) <- (!v_word mod 256);
  v_wave.((!v_pos + 1)) <- (!v_word / 256);
  ()

and p_write32 argument_pos argument_value =
  let v_pos = ref argument_pos in
  let v_value = ref argument_value in
  ignore (p_write16 (!v_pos) ((!v_value mod 65536)));
  ignore (p_write16 ((!v_pos + 2)) ((!v_value / 65536)));
  ()

and p_read16 argument_pos =
  let v_pos = ref argument_pos in
  (v_wave.(!v_pos) + (256 * v_wave.((!v_pos + 1))))

and p_read32 argument_pos =
  let v_pos = ref argument_pos in
  ((p_read16 (!v_pos)) + (65536 * (p_read16 ((!v_pos + 2)))))

and p_encode argument_frames argument_padding argument_clip =
  let v_frames = ref argument_frames in
  let v_padding = ref argument_padding in
  let v_clip = ref argument_clip in
  ignore (p_eightBits (0) (82) (73) (70) (70));
  ignore (p_eightBits (8) (87) (65) (86) (69));
  ignore (p_eightBits (12) (102) (109) (116) (32));
  ignore (p_write32 (16) (16));
  ignore (p_write16 (20) (1));
  ignore (p_write16 (22) (2));
  ignore (p_write32 (24) (48000));
  ignore (p_write32 (28) (192000));
  ignore (p_write16 (32) (4));
  ignore (p_write16 (34) (16));
  ignore (p_eightBits (36) (74) (85) (78) (75));
  ignore (p_write32 (40) (!v_padding));
  let v_start = ref (((44 + !v_padding) + (!v_padding mod 2))) in
  ignore (p_eightBits (!v_start) (100) (97) (116) (97));
  ignore (p_write32 ((!v_start + 4)) ((!v_frames * 4)));
  (begin
    let v_frame = ref (0) in
    while (!v_frame < !v_frames) do
      let v_l = ref ((((((!v_frame * 137) + (!v_clip * 91)) mod 17001) - 8500) * (1 + ((!v_frame / 101) mod 3)))) in
      let v_r = ref ((((((!v_frame * 77) + (!v_clip * 47)) mod 15001) - 7500) * (1 + ((!v_frame / 157) mod 4)))) in
      let v_offset = ref (((!v_start + 8) + (4 * !v_frame))) in
      ignore (p_write16 (!v_offset) (!v_l));
      ignore (p_write16 ((!v_offset + 2)) (!v_r));
      ();
      v_frame := (!v_frame + 1);
      ();
      ()
    done
  end);
  let v_end = ref (((!v_start + 8) + (!v_frames * 4))) in
  ignore (p_write32 (4) ((!v_end - 8)));
  !v_end

and p_squareCross argument_magnitude =
  let v_magnitude = ref argument_magnitude in
  let v_low = ref ((!v_magnitude mod 256)) in
  (((512 * (!v_magnitude / 256)) * !v_low) + (!v_low * !v_low))

and p_rmsFloor argument_sumHigh argument_sumLow argument_count =
  let v_sumHigh = ref argument_sumHigh in
  let v_sumLow = ref argument_sumLow in
  let v_count = ref argument_count in
  let v_lo = ref (0) in
  let v_hi = ref (32768) in
  (begin
    while ((!v_hi - !v_lo) > 1) do
      let v_level = ref (((!v_lo + !v_hi) / 2)) in
      let v_upper = ref ((!v_level / 256)) in
      let v_cross = ref ((p_squareCross (!v_level))) in
      let v_lowProduct = ref (((!v_cross mod 32768) * !v_count)) in
      let v_highProduct = ref ((((((2 * !v_upper) * !v_upper) + (!v_cross / 32768)) * !v_count) + (!v_lowProduct / 32768))) in
      (if ((!v_highProduct < !v_sumHigh) || ((!v_highProduct = !v_sumHigh) && ((!v_lowProduct mod 32768) <= !v_sumLow))) then begin
        v_lo := !v_level;
        ()
      end else begin
        v_hi := !v_level;
        ()
      end);
      ();
      ()
    done
  end);
  !v_lo

and p_meter argument_size argument_seed =
  let v_size = ref argument_size in
  let v_seed = ref argument_seed in
  let exception AppReturn of int in
  try
    (if ((not ((p_tagAt (0) (82) (73) (70) (70)))) || (not ((p_tagAt (8) (87) (65) (86) (69))))) then begin
      raise (AppReturn ((~-(1))));
      ()
    end else begin
      ()
    end);
    let v_channels = ref (0) in
    let v_offset = ref (12) in
    let v_digest = ref (!v_seed) in
    (begin
      while ((!v_offset + 8) <= !v_size) do
        let v_chunk = ref (!v_offset) in
        let v_length = ref ((p_read32 ((!v_chunk + 4)))) in
        (if (!v_length > ((!v_size - !v_offset) - 8)) then begin
          raise (AppReturn ((~-(1))));
          ()
        end else begin
          ()
        end);
        v_offset := (!v_offset + 8);
        (if (p_tagAt (!v_chunk) (102) (109) (116) (32)) then begin
          v_channels := (p_read16 ((!v_offset + 2)));
          (if ((!v_channels <> 2) || ((p_read16 ((!v_offset + 14))) <> 16)) then begin
            raise (AppReturn ((~-(1))));
            ()
          end else begin
            ()
          end);
          ()
        end else begin
          (if ((p_tagAt (!v_chunk) (100) (97) (116) (97)) && (!v_channels = 2)) then begin
            let v_sumLow = ref (0) in
            let v_sumHigh = ref (0) in
            let v_count = ref (0) in
            let v_peak = ref (0) in
            let v_bytes = ref ((!v_length / 2)) in
            (begin
              let v_i = ref (0) in
              while (!v_i < !v_bytes) do
                let v_word = ref ((p_read16 ((!v_offset + (!v_i * 2))))) in
                let v_magnitude = ref ((if (!v_word > 32767) then (65536 - !v_word) else !v_word)) in
                let v_upper = ref ((!v_magnitude / 256)) in
                let v_cross = ref ((p_squareCross (!v_magnitude))) in
                v_sumLow := (!v_sumLow + (!v_cross mod 32768));
                v_sumHigh := (!v_sumHigh + ((((2 * !v_upper) * !v_upper) + (!v_cross / 32768)) + (!v_sumLow / 32768)));
                v_sumLow := (!v_sumLow mod 32768);
                v_count := (!v_count + 1);
                (if (!v_magnitude > !v_peak) then begin
                  v_peak := !v_magnitude;
                  ()
                end else begin
                  ()
                end);
                (if ((!v_count = 128) || ((!v_i + 1) = !v_bytes)) then begin
                  let v_rms = ref ((p_rmsFloor (!v_sumHigh) (!v_sumLow) (!v_count))) in
                  v_digest := (((((31 * !v_digest) + (7 * !v_rms)) + !v_peak) + !v_count) mod 16777213);
                  v_sumHigh := 0;
                  v_sumLow := 0;
                  v_count := 0;
                  v_peak := 0;
                  ()
                end else begin
                  ()
                end);
                ();
                v_i := (!v_i + 1);
                ();
                ()
              done
            end);
            ()
          end else begin
            ()
          end);
          ()
        end);
        v_offset := (!v_offset + (!v_length + (!v_length mod 2)));
        ();
        ()
      done
    end);
    raise (AppReturn (!v_digest));
    ();
    0
  with AppReturn result -> result

and benchmark () =
  let v_digest = ref (17) in
  (begin
    let v_clip = ref (0) in
    while (!v_clip < 69) do
      let v_size = ref ((p_encode ((250 + ((13 * !v_clip) mod 401))) (((7 * !v_clip) mod 21)) (!v_clip))) in
      v_digest := (p_meter (!v_size) (!v_digest));
      ();
      v_clip := (!v_clip + 1);
      ();
      ()
    done
  end);
  !v_digest

let () = Callback.register "benchmark" benchmark
