(* OCaml bytecode compiled directly by wasm_of_ocaml. *)
external install : (int -> int) -> unit = "glorp_install"
exception Result of int
let consumers = Array.make 3072 0
let edge_next = Array.make 3072 0
let head_out = Array.make 1024 0
let indegree = Array.make 1024 0
let earliest = Array.make 1024 0
let durations = Array.make 1024 0
let pending = Array.make 1024 0

let mix digest value =
  try
    raise (Result ((((digest * 31) + value) mod 16777213)));
    0
  with Result n -> n

let benchmark () =
  try
    let digest = ref (17) in
    let scene = ref (0) in
    while (!scene < 32) do
      let pass_id = ref (0) in
      while (!pass_id < 1024) do
        head_out.(!pass_id) <- 0;
        indegree.(!pass_id) <- 0;
        earliest.(!pass_id) <- 0;
        durations.(!pass_id) <- (1 + ((((!pass_id * 19) + ((!pass_id / 17) * 31)) + (!scene * 13)) mod 57));
        pass_id := (!pass_id + 1);
      done;
      let edge = ref (0) in
      pass_id := 1;
      while (!pass_id < 1024) do
        let count = ref ((1 + (((!pass_id * 31) + (!scene * 11)) mod 3))) in
        let j = ref (0) in
        while (!j < !count) do
          let producer = ref (((((!pass_id * (19 + !j)) + (!scene * (13 + (!j * 19)))) + ((!pass_id / 31) * 11)) mod !pass_id)) in
          consumers.(!edge) <- !pass_id;
          edge_next.(!edge) <- head_out.(!producer);
          head_out.(!producer) <- (!edge + 1);
          indegree.(!pass_id) <- (indegree.(!pass_id) + 1);
          edge := (!edge + 1);
          j := (!j + 1);
        done;
        pass_id := (!pass_id + 1);
      done;
      let read_index = ref (0) in
      let write_index = ref (1) in
      pending.(0) <- 0;
      while (!read_index < !write_index) do
        pass_id := pending.(!read_index);
        edge := head_out.(!pass_id);
        let finish = ref ((earliest.(!pass_id) + durations.(!pass_id))) in
        while (!edge > 0) do
          let consumer = ref (consumers.((!edge - 1))) in
          if (!finish > earliest.(!consumer)) then begin
            earliest.(!consumer) <- !finish;
          end;
          indegree.(!consumer) <- (indegree.(!consumer) - 1);
          if (indegree.(!consumer) = 0) then begin
            pending.(!write_index) <- !consumer;
            write_index := (!write_index + 1);
          end;
          edge := edge_next.((!edge - 1));
        done;
        read_index := (!read_index + 1);
      done;
      pass_id := 0;
      while (!pass_id < 1024) do
        digest := (mix (!digest) (earliest.(!pass_id)));
        pass_id := (!pass_id + 1);
      done;
      digest := (mix (!digest) (!write_index));
      scene := (!scene + 1);
    done;
    raise (Result (!digest));
    0
  with Result n -> n

let () = install (fun _ -> benchmark ())
