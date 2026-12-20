exception StopLoop
exception NextIteration

let v_position = Array.make 102 0
let v_tangent = Array.make 102 0

let rec benchmark () =
  let v_digest = ref (17) in
  (begin
    let v_clip = ref (0) in
    while (!v_clip < 43) do
      (begin
        let v_track = ref (0) in
        while (!v_track < 6) do
          (begin
            let v_key = ref (0) in
            while (!v_key < 17) do
              let v_i = ref (((!v_track * 17) + !v_key)) in
              v_position.(!v_i) <- ((((((!v_key * 43) + (!v_clip * 17)) + (!v_track * 51)) + ((!v_key / 3) * 29)) mod 271) - 130);
              v_tangent.(!v_i) <- (((((!v_key * 11) + (!v_track * 13)) + (!v_clip * 17)) mod 57) - 28);
              ();
              v_key := (!v_key + 1);
              ();
              ()
            done
          end);
          ();
          v_track := (!v_track + 1);
          ();
          ()
        done
      end);
      (begin
        let v_frame = ref (0) in
        while (!v_frame < 704) do
          let v_elapsed = ref (((!v_frame * 11) mod 704)) in
          let v_key = ref ((!v_elapsed / 44)) in
          let v_t = ref ((!v_elapsed mod 44)) in
          let v_a = ref ((((!v_t * !v_t) * ((2 * !v_t) - (3 * 44))) + ((44 * 44) * 44))) in
          let v_b = ref (((!v_t * (!v_t - 44)) * (!v_t - 44))) in
          let v_c = ref (((!v_t * !v_t) * ((3 * 44) - (2 * !v_t)))) in
          let v_d = ref (((!v_t * !v_t) * (!v_t - 44))) in
          (begin
            let v_track = ref (0) in
            while (!v_track < 6) do
              let v_index = ref (((!v_track * 17) + !v_key)) in
              let v_value = ref ((((((!v_a * v_position.(!v_index)) + (!v_b * v_tangent.(!v_index))) + (!v_c * v_position.((!v_index + 1)))) + (!v_d * v_tangent.((!v_index + 1)))) / ((44 * 44) * 44))) in
              v_digest := (((((!v_digest * 31) + !v_value) + 184) + (11 * !v_track)) mod 16777213);
              ();
              v_track := (!v_track + 1);
              ();
              ()
            done
          end);
          ();
          v_frame := (!v_frame + 1);
          ();
          ()
        done
      end);
      ();
      v_clip := (!v_clip + 1);
      ();
      ()
    done
  end);
  !v_digest

let () = Callback.register "benchmark" benchmark
