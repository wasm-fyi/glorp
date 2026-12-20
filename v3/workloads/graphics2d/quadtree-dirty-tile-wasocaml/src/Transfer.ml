exception StopLoop
exception NextIteration

let v_generation = Array.make 4096 0
let v_dirty = Array.make 1365 0

let rec benchmark () =
  let v_digest = ref (17) in
  (begin
    let v_scene = ref (0) in
    while (!v_scene < 29) do
      (try
        (begin
          let v_i = ref (0) in
          while (!v_i < 4096) do
            v_generation.(!v_i) <- 0;
            ();
            v_i := (!v_i + 1);
            ();
            ()
          done
        end);
        (begin
          let v_frame = ref (1) in
          while (!v_frame < 87) do
            (try
              (begin
                let v_change = ref (0) in
                while (!v_change < 42) do
                  (try
                    let v_x = ref (((((!v_change * 71) + (!v_frame * 17)) + (!v_scene * 31)) mod 64)) in
                    let v_y = ref (((((!v_change * 11) + (!v_frame * 41)) + (!v_scene * 23)) mod 64)) in
                    (if (v_generation.(((!v_y * 64) + !v_x)) = !v_frame) then begin
                      raise NextIteration;
                      ()
                    end else begin
                      ()
                    end);
                    v_generation.(((!v_y * 64) + !v_x)) <- !v_frame;
                    let v_side = ref (32) in
                    let v_base = ref (0) in
                    let v_row = ref ((!v_y / 2)) in
                    let v_col = ref ((!v_x / 2)) in
                    (begin
                      while (!v_side > 0) do
                        v_dirty.(((!v_base + (!v_row * !v_side)) + !v_col)) <- (!v_frame + (!v_scene * 87));
                        v_base := (!v_base + (!v_side * !v_side));
                        v_side := (!v_side / 2);
                        v_row := (!v_row / 2);
                        v_col := (!v_col / 2);
                        ();
                        ()
                      done
                    end);
                    ()
                   with NextIteration -> ());
                  v_change := (!v_change + 1);
                  ();
                  ()
                done
              end);
              let v_total = ref (0) in
              (begin
                let v_i = ref (0) in
                while (!v_i < 1365) do
                  (if (v_dirty.(!v_i) = (!v_frame + (!v_scene * 87))) then begin
                    v_total := (!v_total + (1 + (!v_i mod 31)));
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
              v_digest := ((((!v_digest * 31) + (13 * !v_total)) + !v_frame) mod 16777213);
              ()
             with NextIteration -> ());
            v_frame := (!v_frame + 1);
            ();
            ()
          done
        end);
        ()
       with NextIteration -> ());
      v_scene := (!v_scene + 1);
      ();
      ()
    done
  end);
  !v_digest

let () = Callback.register "benchmark" benchmark
