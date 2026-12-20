(* OCaml bytecode compiled directly by wasm_of_ocaml. *)
external install : (int -> int) -> unit = "glorp_install"
exception Result of int
let min_x = Array.make 512 0
let max_x = Array.make 512 0
let min_y = Array.make 512 0
let max_y = Array.make 512 0
let pending = Array.make 512 0

let mix digest value =
  try
    raise (Result ((((digest * 31) + value) mod 16777213)));
    0
  with Result n -> n

let benchmark () =
  try
    let digest = ref (17) in
    let scene = ref (0) in
    while (!scene < 26) do
      let item = ref (0) in
      while (!item < 256) do
        let sector_x = ref (((!item / 16) mod 4)) in
        let sector_y = ref (((!item / 64) mod 4)) in
        let x = ref (((!sector_x * 128) + (((!item * 97) + (!scene * 71)) mod 113))) in
        let y = ref (((!sector_y * 128) + (((!item * 71) + (!scene * 97)) mod 113))) in
        min_x.((256 + !item)) <- !x;
        min_y.((256 + !item)) <- !y;
        max_x.((256 + !item)) <- ((!x + 4) + (((!item * 43) + (!scene * 17)) mod 29));
        max_y.((256 + !item)) <- ((!y + 4) + (((!item * 37) + (!scene * 23)) mod 25));
        item := (!item + 1);
      done;
      let node_id = ref (255) in
      while (!node_id > 0) do
        let left = ref ((2 * !node_id)) in
        let right = ref ((!left + 1)) in
        min_x.(!node_id) <- min_x.(!left);
        min_y.(!node_id) <- min_y.(!left);
        max_x.(!node_id) <- max_x.(!left);
        max_y.(!node_id) <- max_y.(!left);
        if (min_x.(!right) < min_x.(!node_id)) then begin
          min_x.(!node_id) <- min_x.(!right);
        end;
        if (min_y.(!right) < min_y.(!node_id)) then begin
          min_y.(!node_id) <- min_y.(!right);
        end;
        if (max_x.(!right) > max_x.(!node_id)) then begin
          max_x.(!node_id) <- max_x.(!right);
        end;
        if (max_y.(!right) > max_y.(!node_id)) then begin
          max_y.(!node_id) <- max_y.(!right);
        end;
        node_id := (!node_id - 1);
      done;
      let ray_id = ref (0) in
      while (!ray_id < 320) do
        let x = ref ((((!ray_id * 29) + (!scene * 47)) mod 99)) in
        let y = ref (((((!ray_id * 31) + (!scene * 67)) + ((!ray_id / 17) * 13)) mod 512)) in
        let slope = ref (((((!ray_id * 53) + (!scene * 23)) mod 145) - 72)) in
        let hits = ref (0) in
        let hit_ids = ref (0) in
        pending.(0) <- 1;
        let depth = ref (1) in
        while (!depth > 0) do
          depth := (!depth - 1);
          node_id := pending.(!depth);
          let start_x = ref (min_x.(!node_id)) in
          let stop_x = ref (max_x.(!node_id)) in
          if (!x > !start_x) then begin
            start_x := !x;
          end;
          if (!start_x <= !stop_x) then begin
            let at_start = ref (((64 * !y) + (!slope * (!start_x - !x)))) in
            let at_stop = ref (((64 * !y) + (!slope * (!stop_x - !x)))) in
            let bottom = ref (!at_start) in
            let top = ref (!at_stop) in
            if (!at_start > !at_stop) then begin
              bottom := !at_stop;
              top := !at_start;
            end;
            if ((!top >= (64 * min_y.(!node_id))) && (!bottom <= (64 * max_y.(!node_id)))) then begin
              if (!node_id >= 256) then begin
                hits := (!hits + 1);
                hit_ids := ((!hit_ids + !node_id) - 255);
              end else begin
                pending.(!depth) <- ((2 * !node_id) + 1);
                pending.((!depth + 1)) <- (2 * !node_id);
                depth := (!depth + 2);
              end;
            end;
          end;
        done;
        digest := (mix (!digest) (!hits));
        digest := (mix (!digest) (!hit_ids));
        ray_id := (!ray_id + 1);
      done;
      scene := (!scene + 1);
    done;
    raise (Result (!digest));
    0
  with Result n -> n

let () = install (fun _ -> benchmark ())
