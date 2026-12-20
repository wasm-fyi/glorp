exception StopLoop
exception NextIteration

let v_bitmap = Array.make 12000 0

let rec p_write16 argument_pos argument_value =
  let v_pos = ref argument_pos in
  let v_value = ref argument_value in
  v_bitmap.(!v_pos) <- (!v_value mod 256);
  v_bitmap.((!v_pos + 1)) <- (!v_value / 256);
  ()

and p_write32 argument_pos argument_value =
  let v_pos = ref argument_pos in
  let v_value = ref argument_value in
  let v_low = ref ((!v_value mod 65536)) in
  (if (!v_low < 0) then begin
    v_low := (!v_low + 65536);
    ()
  end else begin
    ()
  end);
  let v_high = ref (((!v_value - !v_low) / 65536)) in
  (if (!v_high < 0) then begin
    v_high := (!v_high + 65536);
    ()
  end else begin
    ()
  end);
  ignore (p_write16 (!v_pos) (!v_low));
  ignore (p_write16 ((!v_pos + 2)) (!v_high));
  ()

and p_read16 argument_pos =
  let v_pos = ref argument_pos in
  (v_bitmap.(!v_pos) + (256 * v_bitmap.((!v_pos + 1))))

and p_read32 argument_pos =
  let v_pos = ref argument_pos in
  let v_high = ref ((p_read16 ((!v_pos + 2)))) in
  (if (!v_high > 32767) then begin
    v_high := (!v_high - 65536);
    ()
  end else begin
    ()
  end);
  ((p_read16 (!v_pos)) + (65536 * !v_high))

and p_encode argument_width argument_height argument_scene =
  let v_width = ref argument_width in
  let v_height = ref argument_height in
  let v_scene = ref argument_scene in
  let v_stride = ref ((((!v_width + 3) / 4) * 4)) in
  let v_offset = ref (310) in
  ignore (p_write16 (0) (19778));
  ignore (p_write32 (2) ((!v_offset + (!v_stride * !v_height))));
  ignore (p_write32 (10) (!v_offset));
  ignore (p_write32 (14) (40));
  ignore (p_write32 (18) (!v_width));
  let v_signedRows = ref ((if ((!v_scene mod 2) = 0) then (~-(!v_height)) else !v_height)) in
  ignore (p_write32 (22) (!v_signedRows));
  ignore (p_write16 (26) (1));
  ignore (p_write16 (28) (8));
  ignore (p_write32 (46) (64));
  (begin
    let v_color = ref (0) in
    while (!v_color < 64) do
      let v_entry = ref ((54 + (4 * !v_color))) in
      v_bitmap.(!v_entry) <- (((!v_color * 23) + (!v_scene * 17)) mod 256);
      v_bitmap.((!v_entry + 1)) <- (((!v_color * 13) + (!v_scene * 11)) mod 256);
      v_bitmap.((!v_entry + 2)) <- (((!v_color * 19) + (!v_scene * 7)) mod 256);
      ();
      v_color := (!v_color + 1);
      ();
      ()
    done
  end);
  (begin
    let v_y = ref (0) in
    while (!v_y < !v_height) do
      let v_physical = ref ((if (!v_signedRows < 0) then !v_y else ((!v_height - 1) - !v_y))) in
      let v_row = ref ((!v_offset + (!v_stride * !v_physical))) in
      (begin
        let v_x = ref (0) in
        while (!v_x < !v_width) do
          v_bitmap.((!v_row + !v_x)) <- ((((((!v_x / 7) * 13) + ((!v_y / 5) * 19)) + (!v_x * !v_y)) + (5 * !v_scene)) mod 64);
          ();
          v_x := (!v_x + 1);
          ();
          ()
        done
      end);
      ();
      v_y := (!v_y + 1);
      ();
      ()
    done
  end);
  ()

and p_scan argument_seed =
  let v_seed = ref argument_seed in
  let exception AppReturn of int in
  try
    (if (((p_read16 (0)) <> 19778) || ((p_read16 (28)) <> 8)) then begin
      raise (AppReturn ((~-(1))));
      ()
    end else begin
      ()
    end);
    let v_width = ref ((p_read32 (18))) in
    let v_rows = ref ((p_read32 (22))) in
    let v_index = ref ((p_read32 (10))) in
    let v_base = ref ((14 + (p_read32 (14)))) in
    let v_stride = ref ((((!v_width + 3) / 4) * 4)) in
    let v_height = ref ((if (!v_rows < 0) then (~-(!v_rows)) else !v_rows)) in
    let v_digest = ref (!v_seed) in
    (begin
      let v_y = ref (0) in
      while (!v_y < !v_height) do
        let v_physical = ref ((if (!v_rows < 0) then !v_y else ((!v_height - 1) - !v_y))) in
        let v_row = ref ((!v_index + (!v_stride * !v_physical))) in
        (begin
          let v_x = ref (0) in
          while (!v_x < !v_width) do
            let v_color = ref ((!v_base + (4 * v_bitmap.((!v_row + !v_x))))) in
            let v_light = ref ((((((29 * v_bitmap.(!v_color)) + (150 * v_bitmap.((!v_color + 1)))) + (77 * v_bitmap.((!v_color + 2)))) + 128) / 256)) in
            v_digest := ((((31 * !v_digest) + !v_light) + ((!v_x + (2 * !v_y)) mod 37)) mod 16777213);
            ();
            v_x := (!v_x + 1);
            ();
            ()
          done
        end);
        ();
        v_y := (!v_y + 1);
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
    let v_scene = ref (0) in
    while (!v_scene < 47) do
      ignore (p_encode ((29 + ((17 * !v_scene) mod 91))) ((37 + ((11 * !v_scene) mod 49))) (!v_scene));
      v_digest := (p_scan (!v_digest));
      ();
      v_scene := (!v_scene + 1);
      ();
      ()
    done
  end);
  !v_digest

let () = Callback.register "benchmark" benchmark
