(* OCaml bytecode compiled directly by wasm_of_ocaml. *)
external install : (int -> int) -> unit = "glorp_install"
exception Result of int
let active_heap = Array.make 2048 0
let start_heads = Array.make 720 0
let event_links = Array.make 2048 0
let release_times = Array.make 2048 0

let mix digest value =
  try
    raise (Result ((((digest * 31) + value) mod 16777213)));
    0
  with Result n -> n

let benchmark () =
  try
    let digest = ref (17) in
    let day = ref (0) in
    while (!day < 24) do
      let minute = ref (0) in
      while (!minute < 720) do
        start_heads.(!minute) <- 0;
        minute := (!minute + 1);
      done;
      let event_id = ref (1) in
      while (!event_id < 2048) do
        let start = ref ((((!event_id * 101) + (((!event_id mod 17) * !day) * 13)) mod 720)) in
        if ((!event_id mod 5) < 2) then begin
          start := (220 + (!event_id mod 96));
        end;
        event_links.(!event_id) <- start_heads.(!start);
        start_heads.(!start) <- !event_id;
        release_times.(!event_id) <- ((!start + 5) + (((!event_id * 19) + (!day * 11)) mod 125));
        event_id := (!event_id + 1);
      done;
      let used = ref (0) in
      let peak = ref (0) in
      minute := 0;
      while (!minute < 720) do
        let removing = ref (1) in
        while (!removing > 0) do
          if (!used = 0) then begin
            removing := 0;
          end else if (active_heap.(0) > !minute) then begin
            removing := 0;
          end else begin
            used := (!used - 1);
            let replacement = ref (active_heap.(!used)) in
            let slot = ref (0) in
            let fixing = ref (1) in
            while (!fixing > 0) do
              let child = ref (((2 * !slot) + 1)) in
              if (!child >= !used) then begin
                fixing := 0;
              end else begin
                if ((!child + 1) < !used) then begin
                  if (active_heap.((!child + 1)) < active_heap.(!child)) then begin
                    child := (!child + 1);
                  end;
                end;
                if (active_heap.(!child) >= !replacement) then begin
                  fixing := 0;
                end else begin
                  active_heap.(!slot) <- active_heap.(!child);
                  slot := !child;
                end;
              end;
            done;
            active_heap.(!slot) <- !replacement;
          end;
        done;
        event_id := start_heads.(!minute);
        while (!event_id > 0) do
          let release = ref (release_times.(!event_id)) in
          let slot = ref (!used) in
          let fixing = ref (1) in
          while ((!slot > 0) && (!fixing > 0)) do
            let parent = ref (((!slot - 1) / 2)) in
            if (active_heap.(!parent) <= !release) then begin
              fixing := 0;
            end else begin
              active_heap.(!slot) <- active_heap.(!parent);
              slot := !parent;
            end;
          done;
          active_heap.(!slot) <- !release;
          used := (!used + 1);
          if (!used > !peak) then begin
            peak := !used;
          end;
          event_id := event_links.(!event_id);
        done;
        digest := (mix (!digest) (!used));
        minute := (!minute + 1);
      done;
      digest := (mix (!digest) (!peak));
      day := (!day + 1);
    done;
    raise (Result (!digest));
    0
  with Result n -> n

let () = install (fun _ -> benchmark ())
