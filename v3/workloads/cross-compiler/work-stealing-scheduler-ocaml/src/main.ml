(* OCaml bytecode compiled directly by wasm_of_ocaml. *)
external install : (int -> int) -> unit = "glorp_install"
exception Result of int
let heads = Array.make 8 0
let tails = Array.make 8 0
let task_ids = Array.make 8192 0
let completed = Array.make 8 0
let busy_until = Array.make 8 0

let mix digest value =
  try
    raise (Result ((((digest * 31) + value) mod 16777213)));
    0
  with Result n -> n

let benchmark () =
  try
    let digest = ref (17) in
    let execution = ref (0) in
    while (!execution < 28) do
      let worker = ref (0) in
      while (!worker < 8) do
        heads.(!worker) <- 0;
        tails.(!worker) <- 0;
        completed.(!worker) <- 0;
        busy_until.(!worker) <- 0;
        worker := (!worker + 1);
      done;
      let next_task = ref (1) in
      let tick_index = ref (0) in
      let total = ref (0) in
      let stolen = ref (0) in
      while (!tick_index < 2048) do
        if (((!tick_index mod 11) = 0) && (!next_task < 900)) then begin
          worker := (((!tick_index * 71) + (!execution * 13)) mod 8);
          let tail_pos = ref (tails.(!worker)) in
          task_ids.(((!worker * 1024) + !tail_pos)) <- !next_task;
          tails.(!worker) <- (!tail_pos + 1);
          next_task := (!next_task + 1);
        end;
        worker := 0;
        while (!worker < 8) do
          if (!tick_index >= busy_until.(!worker)) then begin
            let job = ref (0) in
            if (heads.(!worker) < tails.(!worker)) then begin
              let tail_pos = ref ((tails.(!worker) - 1)) in
              job := task_ids.(((!worker * 1024) + !tail_pos));
              tails.(!worker) <- !tail_pos;
            end else begin
              let offset = ref (1) in
              while ((!offset < 8) && (!job = 0)) do
                let victim = ref (((!worker + !offset) mod 8)) in
                if ((tails.(!victim) - heads.(!victim)) > 1) then begin
                  let head_pos = ref (heads.(!victim)) in
                  job := task_ids.(((!victim * 1024) + !head_pos));
                  heads.(!victim) <- (!head_pos + 1);
                  stolen := (!stolen + 1);
                end;
                offset := (!offset + 1);
              done;
            end;
            if (!job > 0) then begin
              let duration = ref ((1 + (((!job * 71) + (!execution * 37)) mod 19))) in
              busy_until.(!worker) <- (!tick_index + !duration);
              if (((((!job * 31) + !execution) mod 7) < 3) && (!next_task < 898)) then begin
                let tail_pos = ref (tails.(!worker)) in
                task_ids.(((!worker * 1024) + !tail_pos)) <- !next_task;
                task_ids.((((!worker * 1024) + !tail_pos) + 1)) <- (!next_task + 1);
                tails.(!worker) <- (!tail_pos + 2);
                next_task := (!next_task + 2);
              end;
              completed.(!worker) <- (completed.(!worker) + !duration);
              total := (!total + 1);
            end;
          end;
          worker := (!worker + 1);
        done;
        tick_index := (!tick_index + 1);
      done;
      digest := (mix (!digest) (!total));
      digest := (mix (!digest) (!stolen));
      worker := 0;
      while (!worker < 8) do
        digest := (mix (!digest) (completed.(!worker)));
        worker := (!worker + 1);
      done;
      execution := (!execution + 1);
    done;
    raise (Result (!digest));
    0
  with Result n -> n

let () = install (fun _ -> benchmark ())
