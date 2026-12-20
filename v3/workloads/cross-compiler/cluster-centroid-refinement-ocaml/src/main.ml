(* OCaml bytecode compiled directly by wasm_of_ocaml. *)
external install : (int -> int) -> unit = "glorp_install"
exception Result of int
let coordinates_x = Array.make 1024 0
let coordinates_y = Array.make 1024 0
let coordinates_z = Array.make 1024 0
let centroid_x = Array.make 12 0
let centroid_y = Array.make 12 0
let centroid_z = Array.make 12 0
let accum_x = Array.make 12 0
let accum_y = Array.make 12 0
let accum_z = Array.make 12 0
let cluster_count = Array.make 12 0

let mix digest value =
  try
    raise (Result ((((digest * 31) + value) mod 16777213)));
    0
  with Result n -> n

let benchmark () =
  try
    let digest = ref (17) in
    let survey = ref (0) in
    while (!survey < 22) do
      let point = ref (0) in
      while (!point < 1024) do
        let motif = ref ((((!point * 113) + (!survey * 17)) mod 12)) in
        coordinates_x.(!point) <- ((!motif * 31) + ((((!point * 97) + ((!point / 17) * 71)) + (!survey * 13)) mod 97));
        coordinates_y.(!point) <- ((!motif * 23) + ((((!point * 113) + ((!point / 13) * 31)) + (!survey * 37)) mod 113));
        coordinates_z.(!point) <- ((((!motif * 29) + ((!point / 31) * 17)) mod 200) + (((!point * 29) + (!survey * 31)) mod 107));
        point := (!point + 1);
      done;
      let cluster = ref (0) in
      while (!cluster < 12) do
        point := (((!cluster * 59) + (!survey * 11)) mod 1024);
        centroid_x.(!cluster) <- coordinates_x.(!point);
        centroid_y.(!cluster) <- coordinates_y.(!point);
        centroid_z.(!cluster) <- coordinates_z.(!point);
        cluster := (!cluster + 1);
      done;
      let iteration = ref (0) in
      while (!iteration < 14) do
        cluster := 0;
        while (!cluster < 12) do
          accum_x.(!cluster) <- 0;
          accum_y.(!cluster) <- 0;
          accum_z.(!cluster) <- 0;
          cluster_count.(!cluster) <- 0;
          cluster := (!cluster + 1);
        done;
        let residual = ref (0) in
        point := 0;
        while (!point < 1024) do
          let x = ref (coordinates_x.(!point)) in
          let y = ref (coordinates_y.(!point)) in
          let z = ref (coordinates_z.(!point)) in
          let best = ref (1000000) in
          let winner = ref (0) in
          cluster := 0;
          while (!cluster < 12) do
            let dx = ref ((!x - centroid_x.(!cluster))) in
            let dy = ref ((!y - centroid_y.(!cluster))) in
            let dz = ref ((!z - centroid_z.(!cluster))) in
            let distance = ref ((((!dx * !dx) + (!dy * !dy)) + (!dz * !dz))) in
            if (!distance < !best) then begin
              best := !distance;
              winner := !cluster;
            end;
            cluster := (!cluster + 1);
          done;
          accum_x.(!winner) <- (accum_x.(!winner) + !x);
          accum_y.(!winner) <- (accum_y.(!winner) + !y);
          accum_z.(!winner) <- (accum_z.(!winner) + !z);
          cluster_count.(!winner) <- (cluster_count.(!winner) + 1);
          residual := (!residual + !best);
          point := (!point + 1);
        done;
        cluster := 0;
        while (!cluster < 12) do
          let count = ref (cluster_count.(!cluster)) in
          if (!count > 0) then begin
            let x_sum = ref (accum_x.(!cluster)) in
            let y_sum = ref (accum_y.(!cluster)) in
            let z_sum = ref (accum_z.(!cluster)) in
            centroid_x.(!cluster) <- (!x_sum / !count);
            centroid_y.(!cluster) <- (!y_sum / !count);
            centroid_z.(!cluster) <- (!z_sum / !count);
          end;
          cluster := (!cluster + 1);
        done;
        digest := (mix (!digest) (!residual));
        iteration := (!iteration + 1);
      done;
      cluster := 0;
      while (!cluster < 12) do
        digest := (mix (!digest) ((((centroid_x.(!cluster) * 11) + (centroid_y.(!cluster) * 17)) + (centroid_z.(!cluster) * 23))));
        digest := (mix (!digest) (cluster_count.(!cluster)));
        cluster := (!cluster + 1);
      done;
      survey := (!survey + 1);
    done;
    raise (Result (!digest));
    0
  with Result n -> n

let () = install (fun _ -> benchmark ())
