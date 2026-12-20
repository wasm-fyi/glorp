exception StopLoop
exception NextIteration

let v_x = Array.make 384 0
let v_y = Array.make 384 0
let v_head = Array.make 64 0
let v_next = Array.make 384 0
let v_support = Array.make 384 0
let v_group = Array.make 384 0
let v_queue = Array.make 384 0

let rec p_near argument_a argument_b =
  let v_a = ref argument_a in
  let v_b = ref argument_b in
  let v_dx = ref ((v_x.(!v_a) - v_x.(!v_b))) in
  let v_dy = ref ((v_y.(!v_a) - v_y.(!v_b))) in
  (if (((!v_dx * !v_dx) + (!v_dy * !v_dy)) <= 49) then 1 else 0)

and benchmark () =
  let v_digest = ref (17) in
  (begin
    let v_survey = ref (0) in
    while (!v_survey < 42) do
      (begin
        let v_cell = ref (0) in
        while (!v_cell < 64) do
          v_head.(!v_cell) <- (~-(1));
          ();
          v_cell := (!v_cell + 1);
          ();
          ()
        done
      end);
      (begin
        let v_i = ref (0) in
        while (!v_i < 384) do
          let v_cluster = ref ((!v_i mod 5)) in
          let v_cx = ref ((12 + ((((13 * !v_cluster) + (17 * !v_survey)) + (!v_cluster * !v_survey)) mod 37))) in
          let v_cy = ref ((12 + ((((19 * !v_cluster) + (23 * !v_survey)) + (!v_survey / 7)) mod 37))) in
          (if ((!v_i mod 9) = 0) then begin
            v_x.(!v_i) <- ((((37 * !v_i) + (19 * !v_survey)) + (!v_i / 13)) mod 64);
            v_y.(!v_i) <- (((61 * !v_i) + (13 * !v_survey)) mod 64);
            ()
          end else begin
            v_x.(!v_i) <- ((!v_cx + ((((!v_i * 17) + (!v_survey * 29)) + (!v_i / 19)) mod 17)) - 8);
            v_y.(!v_i) <- ((!v_cy + ((((!v_i * 23) + (!v_survey * 61)) + (!v_i / 7)) mod 17)) - 8);
            ()
          end);
          let v_bucket = ref (((8 * (v_y.(!v_i) / 8)) + (v_x.(!v_i) / 8))) in
          v_next.(!v_i) <- v_head.(!v_bucket);
          v_head.(!v_bucket) <- !v_i;
          v_group.(!v_i) <- 0;
          ();
          v_i := (!v_i + 1);
          ();
          ()
        done
      end);
      (begin
        let v_i = ref (0) in
        while (!v_i < 384) do
          let v_count = ref (0) in
          let v_row = ref ((v_y.(!v_i) / 8)) in
          let v_column = ref ((v_x.(!v_i) / 8)) in
          (begin
            let v_by = ref ((!v_row - 1)) in
            while (!v_by <= (!v_row + 1)) do
              (begin
                let v_bx = ref ((!v_column - 1)) in
                while (!v_bx <= (!v_column + 1)) do
                  (if ((((!v_by >= 0) && (!v_by < 8)) && (!v_bx >= 0)) && (!v_bx < 8)) then begin
                    let v_point = ref (v_head.(((8 * !v_by) + !v_bx))) in
                    (begin
                      while (!v_point >= 0) do
                        v_count := (!v_count + (p_near (!v_i) (!v_point)));
                        v_point := v_next.(!v_point);
                        ();
                        ()
                      done
                    end);
                    ()
                  end else begin
                    ()
                  end);
                  ();
                  v_bx := (!v_bx + 1);
                  ();
                  ()
                done
              end);
              ();
              v_by := (!v_by + 1);
              ();
              ()
            done
          end);
          v_support.(!v_i) <- !v_count;
          ();
          v_i := (!v_i + 1);
          ();
          ()
        done
      end);
      let v_clusterCount = ref (0) in
      (begin
        let v_i = ref (0) in
        while (!v_i < 384) do
          (if (v_group.(!v_i) = 0) then begin
            (if (v_support.(!v_i) < 5) then begin
              v_group.(!v_i) <- (~-(1));
              ()
            end else begin
              v_clusterCount := (!v_clusterCount + 1);
              v_group.(!v_i) <- !v_clusterCount;
              let v_start = ref (0) in
              let v_end = ref (1) in
              v_queue.(0) <- !v_i;
              (begin
                while (!v_start < !v_end) do
                  let v_center = ref (v_queue.(!v_start)) in
                  v_start := (!v_start + 1);
                  let v_row = ref ((v_y.(!v_center) / 8)) in
                  let v_column = ref ((v_x.(!v_center) / 8)) in
                  (begin
                    let v_by = ref ((!v_row - 1)) in
                    while (!v_by <= (!v_row + 1)) do
                      (begin
                        let v_bx = ref ((!v_column - 1)) in
                        while (!v_bx <= (!v_column + 1)) do
                          (if ((((!v_by >= 0) && (!v_by < 8)) && (!v_bx >= 0)) && (!v_bx < 8)) then begin
                            let v_point = ref (v_head.(((8 * !v_by) + !v_bx))) in
                            (begin
                              while (!v_point >= 0) do
                                (if ((v_group.(!v_point) <= 0) && ((p_near (!v_center) (!v_point)) = 1)) then begin
                                  let v_old = ref (v_group.(!v_point)) in
                                  v_group.(!v_point) <- !v_clusterCount;
                                  (if ((!v_old = 0) && (v_support.(!v_point) >= 5)) then begin
                                    v_queue.(!v_end) <- !v_point;
                                    v_end := (!v_end + 1);
                                    ()
                                  end else begin
                                    ()
                                  end);
                                  ()
                                end else begin
                                  ()
                                end);
                                v_point := v_next.(!v_point);
                                ();
                                ()
                              done
                            end);
                            ()
                          end else begin
                            ()
                          end);
                          ();
                          v_bx := (!v_bx + 1);
                          ();
                          ()
                        done
                      end);
                      ();
                      v_by := (!v_by + 1);
                      ();
                      ()
                    done
                  end);
                  ();
                  ()
                done
              end);
              ()
            end);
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
      (begin
        let v_i = ref (0) in
        while (!v_i < 384) do
          v_digest := ((((31 * !v_digest) + (17 * (v_group.(!v_i) + 1))) + v_support.(!v_i)) mod 16777213);
          ();
          v_i := (!v_i + 1);
          ();
          ()
        done
      end);
      v_digest := (((31 * !v_digest) + !v_clusterCount) mod 16777213);
      ();
      v_survey := (!v_survey + 1);
      ();
      ()
    done
  end);
  !v_digest

let () = Callback.register "benchmark" benchmark
