exception StopLoop
exception NextIteration

let v_terrain = Array.make 2912 0
let v_cost = Array.make 2912 0
let v_forward = Array.make 2912 0
let v_backward = Array.make 2912 0
let v_bucketHead = Array.make 8192 0

let rec p_unlink argument_pixel argument_rank =
  let v_pixel = ref argument_pixel in
  let v_rank = ref argument_rank in
  let v_predecessor = ref (v_backward.(!v_pixel)) in
  let v_successor = ref (v_forward.(!v_pixel)) in
  (if (!v_predecessor >= 0) then begin
    v_forward.(!v_predecessor) <- !v_successor;
    ()
  end else begin
    v_bucketHead.(!v_rank) <- !v_successor;
    ()
  end);
  (if (!v_successor >= 0) then begin
    v_backward.(!v_successor) <- !v_predecessor;
    ()
  end else begin
    ()
  end);
  ()

and p_enqueue argument_pixel argument_rank =
  let v_pixel = ref argument_pixel in
  let v_rank = ref argument_rank in
  let v_next = ref (v_bucketHead.(!v_rank)) in
  (if (!v_next >= 0) then begin
    v_backward.(!v_next) <- !v_pixel;
    ()
  end else begin
    ()
  end);
  v_backward.(!v_pixel) <- (~-(1));
  v_forward.(!v_pixel) <- !v_next;
  v_bucketHead.(!v_rank) <- !v_pixel;
  v_cost.(!v_pixel) <- !v_rank;
  ()

and p_relax argument_pixel argument_basin argument_label =
  let v_pixel = ref argument_pixel in
  let v_basin = ref argument_basin in
  let v_label = ref argument_label in
  let v_barrier = ref ((if (v_terrain.(!v_pixel) > !v_basin) then v_terrain.(!v_pixel) else !v_basin)) in
  let v_trial = ref (((16 * !v_barrier) + !v_label)) in
  let v_previous = ref (v_cost.(!v_pixel)) in
  (if (!v_trial < !v_previous) then begin
    (if (!v_previous < 8192) then begin
      ignore (p_unlink (!v_pixel) (!v_previous));
      ()
    end else begin
      ()
    end);
    ignore (p_enqueue (!v_pixel) (!v_trial));
    ()
  end else begin
    ()
  end);
  ()

and benchmark () =
  let v_digest = ref (17) in
  (begin
    let v_scene = ref (0) in
    while (!v_scene < 28) do
      (begin
        let v_bucket = ref (0) in
        while (!v_bucket < 8192) do
          v_bucketHead.(!v_bucket) <- (~-(1));
          ();
          v_bucket := (!v_bucket + 1);
          ();
          ()
        done
      end);
      (begin
        let v_cell = ref (0) in
        while (!v_cell < 2912) do
          let v_y = ref ((!v_cell / 56)) in
          let v_x = ref ((!v_cell mod 56)) in
          let v_dx = ref ((!v_x - (17 + (!v_scene mod 19)))) in
          let v_dy = ref ((!v_y - (19 + (!v_scene mod 11)))) in
          v_terrain.(!v_cell) <- ((((((!v_dx * !v_dx) + (!v_dy * !v_dy)) + ((!v_x * !v_y) * 3)) + (!v_x * 13)) + (!v_y * 17)) mod 503);
          v_cost.(!v_cell) <- 8192;
          ();
          v_cell := (!v_cell + 1);
          ();
          ()
        done
      end);
      (begin
        let v_label = ref (1) in
        while (!v_label <= 8) do
          let v_seed = ref ((((!v_label * 173) + (!v_scene * 37)) mod 2912)) in
          ignore (p_enqueue (!v_seed) (((16 * v_terrain.(!v_seed)) + !v_label)));
          ();
          v_label := (!v_label + 1);
          ();
          ()
        done
      end);
      (begin
        let v_rank = ref (0) in
        while (!v_rank < 8192) do
          (begin
            while (v_bucketHead.(!v_rank) >= 0) do
              let v_cell = ref (v_bucketHead.(!v_rank)) in
              let v_x = ref ((!v_cell mod 56)) in
              let v_y = ref ((!v_cell / 56)) in
              let v_basin = ref ((!v_rank / 16)) in
              let v_label = ref ((!v_rank mod 16)) in
              ignore (p_unlink (!v_cell) (!v_rank));
              (if (!v_x <> 0) then begin
                ignore (p_relax ((!v_cell - 1)) (!v_basin) (!v_label));
                ()
              end else begin
                ()
              end);
              (if (!v_x < 55) then begin
                ignore (p_relax ((!v_cell + 1)) (!v_basin) (!v_label));
                ()
              end else begin
                ()
              end);
              (if (!v_y <> 0) then begin
                ignore (p_relax ((!v_cell - 56)) (!v_basin) (!v_label));
                ()
              end else begin
                ()
              end);
              (if (!v_y < 51) then begin
                ignore (p_relax ((!v_cell + 56)) (!v_basin) (!v_label));
                ()
              end else begin
                ()
              end);
              ();
              ()
            done
          end);
          ();
          v_rank := (!v_rank + 1);
          ();
          ()
        done
      end);
      let v_boundary = ref (0) in
      (begin
        let v_cell = ref (0) in
        while (!v_cell < 2912) do
          let v_label = ref ((v_cost.(!v_cell) mod 16)) in
          (if (((!v_cell mod 56) < 55) && (!v_label <> (v_cost.((!v_cell + 1)) mod 16))) then begin
            v_boundary := (!v_boundary + 1);
            ()
          end else begin
            ()
          end);
          (if (((!v_cell / 56) < 51) && (!v_label <> (v_cost.((!v_cell + 56)) mod 16))) then begin
            v_boundary := (!v_boundary + 1);
            ()
          end else begin
            ()
          end);
          v_digest := ((((!v_digest * 31) + (71 * !v_label)) + (v_cost.(!v_cell) / 16)) mod 16777213);
          ();
          v_cell := (!v_cell + 1);
          ();
          ()
        done
      end);
      v_digest := ((((31 * !v_digest) + !v_boundary) + !v_scene) mod 16777213);
      ();
      v_scene := (!v_scene + 1);
      ();
      ()
    done
  end);
  !v_digest

let () = Callback.register "benchmark" benchmark
