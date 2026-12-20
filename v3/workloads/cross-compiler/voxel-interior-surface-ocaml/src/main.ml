(* OCaml bytecode compiled directly by wasm_of_ocaml. *)
external install : (int -> int) -> unit = "glorp_install"
exception Result of int
let voxels = Array.make 13824 0
let accessible = Array.make 13824 0
let queue = Array.make 13824 0

let mix digest value =
  try
    raise (Result ((((digest * 31) + value) mod 16777213)));
    0
  with Result n -> n

let benchmark () =
  try
    let digest = ref (17) in
    let part = ref (0) in
    while (!part < 24) do
      let cell = ref (0) in
      while (!cell < 13824) do
        let x = ref ((!cell mod 24)) in
        let y = ref (((!cell / 24) mod 24)) in
        let z = ref ((!cell / 576)) in
        let ax = ref ((!x - 11)) in
        let ay = ref ((!y - 11)) in
        let az = ref ((!z - 11)) in
        let radius = ref ((((!ax * !ax) + (!ay * !ay)) + (!az * !az))) in
        let shell = ref (0) in
        if ((!radius >= (31 + (!part mod 11))) && (!radius < (88 + (!part mod 21)))) then begin
          shell := 1;
        end;
        if (((((((!x * 31) + (!y * 19)) + (!z * 37)) + (!part * 13)) mod 97) < 5) && (!radius < 133)) then begin
          shell := 1;
        end;
        if ((((!x + !part) mod 7) = 0) && (((!y + (2 * !part)) mod 5) = 0)) then begin
          shell := 0;
        end;
        voxels.(!cell) <- !shell;
        accessible.(!cell) <- 0;
        cell := (!cell + 1);
      done;
      let read_index = ref (0) in
      let write_index = ref (1) in
      accessible.(0) <- 1;
      queue.(0) <- 0;
      let sides = ref (0) in
      while (!read_index < !write_index) do
        cell := queue.(!read_index);
        let x = ref ((!cell mod 24)) in
        let y = ref (((!cell / 24) mod 24)) in
        let z = ref ((!cell / 576)) in
        let direction = ref (0) in
        while (!direction < 6) do
          let neighbor = ref (!cell) in
          if ((!direction = 0) && (!x > 0)) then begin
            neighbor := (!cell - 1);
          end else if ((!direction = 1) && (!x < 23)) then begin
            neighbor := (!cell + 1);
          end else if ((!direction = 2) && (!y > 0)) then begin
            neighbor := (!cell - 24);
          end else if ((!direction = 3) && (!y < 23)) then begin
            neighbor := (!cell + 24);
          end else if ((!direction = 4) && (!z > 0)) then begin
            neighbor := (!cell - 576);
          end else if ((!direction = 5) && (!z < 23)) then begin
            neighbor := (!cell + 576);
          end;
          if (voxels.(!neighbor) = 1) then begin
            sides := (!sides + 1);
          end else if (accessible.(!neighbor) = 0) then begin
            accessible.(!neighbor) <- 1;
            queue.(!write_index) <- !neighbor;
            write_index := (!write_index + 1);
          end;
          direction := (!direction + 1);
        done;
        read_index := (!read_index + 1);
      done;
      let enclosed = ref (0) in
      cell := 0;
      while (!cell < 13824) do
        if ((voxels.(!cell) = 0) && (accessible.(!cell) = 0)) then begin
          enclosed := (!enclosed + 1);
        end;
        cell := (!cell + 1);
      done;
      digest := (mix (!digest) (!sides));
      digest := (mix (!digest) (!write_index));
      digest := (mix (!digest) (!enclosed));
      part := (!part + 1);
    done;
    raise (Result (!digest));
    0
  with Result n -> n

let () = install (fun _ -> benchmark ())
