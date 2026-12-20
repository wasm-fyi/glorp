exception StopLoop
exception NextIteration

let v_tile = Array.make 1536 0

let rec benchmark () =
  let v_digest = ref (17) in
  (begin
    let v_view = ref (0) in
    while (!v_view < 37) do
      (try
        (begin
          let v_pixel = ref (0) in
          while (!v_pixel < 1536) do
            v_tile.(!v_pixel) <- (19 + (((((!v_pixel mod 48) * 3) + ((!v_pixel / 48) * 11)) + !v_view) mod 43));
            ();
            v_pixel := (!v_pixel + 1);
            ();
            ()
          done
        end);
        (begin
          let v_layer = ref (0) in
          while (!v_layer < 6) do
            (try
              let v_left = ref (((((!v_view * 13) + (!v_layer * 5)) mod 44) - 7)) in
              let v_top = ref (((((!v_view * 5) + (!v_layer * 11)) mod 36) - 9)) in
              let v_width = ref ((10 + ((!v_view + (!v_layer * 9)) mod 21))) in
              let v_height = ref ((8 + (((!v_view * 7) + (!v_layer * 3)) mod 18))) in
              (begin
                let v_y = ref (0) in
                while (!v_y < 32) do
                  (try
                    (if ((!v_y < !v_top) || (!v_y >= (!v_top + !v_height))) then begin
                      raise NextIteration;
                      ()
                    end else begin
                      ()
                    end);
                    (begin
                      let v_x = ref (0) in
                      while (!v_x < 48) do
                        (try
                          (if ((!v_x < !v_left) || (!v_x >= (!v_left + !v_width))) then begin
                            raise NextIteration;
                            ()
                          end else begin
                            ()
                          end);
                          let v_distance = ref ((((!v_x - !v_left) * 11) + ((!v_y - !v_top) * 29))) in
                          let v_alpha = ref ((48 + ((!v_distance + (!v_layer * 19)) mod 172))) in
                          let v_luma = ref ((61 + (((!v_layer * 41) + (!v_distance * 3)) mod 195))) in
                          let v_pixel = ref (((!v_y * 48) + !v_x)) in
                          v_tile.(!v_pixel) <- ((((!v_alpha * !v_luma) + ((255 - !v_alpha) * v_tile.(!v_pixel))) + 127) / 255);
                          ()
                         with NextIteration -> ());
                        v_x := (!v_x + 1);
                        ();
                        ()
                      done
                    end);
                    ()
                   with NextIteration -> ());
                  v_y := (!v_y + 1);
                  ();
                  ()
                done
              end);
              ()
             with NextIteration -> ());
            v_layer := (!v_layer + 1);
            ();
            ()
          done
        end);
        (begin
          let v_sample = ref (0) in
          while (!v_sample < 1536) do
            v_digest := ((((!v_digest * 31) + v_tile.(!v_sample)) + (!v_sample mod 67)) mod 16777213);
            ();
            v_sample := (!v_sample + 1);
            ();
            ()
          done
        end);
        ()
       with NextIteration -> ());
      v_view := (!v_view + 1);
      ();
      ()
    done
  end);
  !v_digest

let () = Callback.register "benchmark" benchmark
