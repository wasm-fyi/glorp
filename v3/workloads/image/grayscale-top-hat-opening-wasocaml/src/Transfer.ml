exception StopLoop
exception NextIteration

let v_pixels = Array.make 8960 0
let v_filtered = Array.make 8960 0
let v_image = Array.make 8960 0
let v_samples = Array.make 126 0
let v_prefix = Array.make 126 0
let v_suffix = Array.make 126 0

let rec p_select argument_a argument_b argument_open =
  let v_a = ref argument_a in
  let v_b = ref argument_b in
  let v_open = ref argument_open in
  let exception AppReturn of int in
  try
    (if (!v_open > 0) then begin
      raise (AppReturn ((if (!v_a > !v_b) then !v_a else !v_b)));
      ()
    end else begin
      ()
    end);
    raise (AppReturn ((if (!v_a < !v_b) then !v_a else !v_b)));
    ();
    0
  with AppReturn result -> result

and benchmark () =
  let v_digest = ref (17) in
  (begin
    let v_scene = ref (0) in
    while (!v_scene < 26) do
      (begin
        let v_row = ref (0) in
        while (!v_row < 80) do
          (begin
            let v_x = ref (0) in
            while (!v_x < 112) do
              let v_gradient = ref (((((!v_row * 7) + (!v_x * 3)) + (((!v_row / 17) * (!v_x / 9)) * 11)) mod 181)) in
              let v_speck = ref ((if (((((!v_row * 43) + (!v_x * 61)) + (17 * !v_scene)) mod 53) < 7) then 61 else 0)) in
              v_pixels.(((!v_row * 112) + !v_x)) <- ((!v_gradient + !v_speck) + ((((13 * !v_scene) + !v_row) + !v_x) mod 13));
              ();
              v_x := (!v_x + 1);
              ();
              ()
            done
          end);
          ();
          v_row := (!v_row + 1);
          ();
          ()
        done
      end);
      let v_radius = ref ((2 + (!v_scene mod 6))) in
      let v_width = ref (((2 * !v_radius) + 1)) in
      (begin
        let v_pass = ref (0) in
        while (!v_pass < 4) do
          let v_open = ref ((!v_pass / 2)) in
          let v_horizontal = ref ((if ((!v_pass mod 2) = 0) then 1 else 0)) in
          let v_lines = ref ((if (!v_horizontal = 1) then 80 else 112)) in
          let v_length = ref ((if (!v_horizontal = 1) then 112 else 80)) in
          let v_stride = ref ((if (!v_horizontal = 1) then 1 else 112)) in
          let v_padded = ref ((!v_length + (2 * !v_radius))) in
          (begin
            let v_line = ref (0) in
            while (!v_line < !v_lines) do
              let v_start = ref ((if (!v_horizontal = 1) then (!v_line * 112) else !v_line)) in
              (begin
                let v_i = ref (0) in
                while (!v_i < !v_padded) do
                  let v_position = ref ((!v_i - !v_radius)) in
                  (if (!v_position < 0) then begin
                    v_position := 0;
                    ()
                  end else begin
                    ()
                  end);
                  (if (!v_position >= !v_length) then begin
                    v_position := (!v_length - 1);
                    ()
                  end else begin
                    ()
                  end);
                  let v_path = ref ((!v_start + (!v_position * !v_stride))) in
                  (if (!v_pass = 0) then begin
                    v_samples.(!v_i) <- v_pixels.(!v_path);
                    ()
                  end else begin
                    (if (!v_horizontal = 1) then begin
                      v_samples.(!v_i) <- v_image.(!v_path);
                      ()
                    end else begin
                      v_samples.(!v_i) <- v_filtered.(!v_path);
                      ()
                    end);
                    ()
                  end);
                  v_prefix.(!v_i) <- (if ((!v_i mod !v_width) = 0) then v_samples.(!v_i) else (p_select (v_prefix.((!v_i - 1))) (v_samples.(!v_i)) (!v_open)));
                  ();
                  v_i := (!v_i + 1);
                  ();
                  ()
                done
              end);
              (begin
                let v_i = ref ((!v_padded - 1)) in
                while (!v_i >= 0) do
                  v_suffix.(!v_i) <- (if ((((!v_i + 1) mod !v_width) = 0) || (!v_i = (!v_padded - 1))) then v_samples.(!v_i) else (p_select (v_suffix.((!v_i + 1))) (v_samples.(!v_i)) (!v_open)));
                  ();
                  v_i := (!v_i - 1);
                  ();
                  ()
                done
              end);
              (begin
                let v_i = ref (0) in
                while (!v_i < !v_length) do
                  let v_result = ref ((p_select (v_suffix.(!v_i)) (v_prefix.(((!v_i + !v_width) - 1))) (!v_open))) in
                  let v_path = ref ((!v_start + (!v_i * !v_stride))) in
                  (if (!v_horizontal = 1) then begin
                    v_filtered.(!v_path) <- !v_result;
                    ()
                  end else begin
                    v_image.(!v_path) <- !v_result;
                    ()
                  end);
                  ();
                  v_i := (!v_i + 1);
                  ();
                  ()
                done
              end);
              ();
              v_line := (!v_line + 1);
              ();
              ()
            done
          end);
          ();
          v_pass := (!v_pass + 1);
          ();
          ()
        done
      end);
      (begin
        let v_p = ref (0) in
        while (!v_p < 8960) do
          let v_spot = ref ((v_pixels.(!v_p) - v_image.(!v_p))) in
          v_digest := ((((31 * !v_digest) + (11 * !v_spot)) + (!v_p mod 31)) mod 16777213);
          ();
          v_p := (!v_p + 1);
          ();
          ()
        done
      end);
      ();
      v_scene := (!v_scene + 1);
      ();
      ()
    done
  end);
  !v_digest

let () = Callback.register "benchmark" benchmark
