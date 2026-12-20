(* OCaml bytecode compiled directly by wasm_of_ocaml. *)
external install : (int -> int) -> unit = "glorp_install"
exception Result of int
let keys = Array.make 3072 0
let clocks = Array.make 3072 0
let entries = Array.make 3072 0
let heads = Array.make 3 0

let mix digest value =
  try
    raise (Result ((((digest * 31) + value) mod 16777213)));
    0
  with Result n -> n

let benchmark () =
  try
    let digest = ref (17) in
    let shard = ref (0) in
    while (!shard < 32) do
      let replica = ref (0) in
      while (!replica < 3) do
        heads.(!replica) <- 0;
        let key = ref (0) in
        let index = ref (0) in
        while (!index < 1024) do
          key := (!key + ((((!index * 29) + (!shard * 13)) + (!replica * 7)) mod 4));
          let offset = ref (((!replica * 1024) + !index)) in
          keys.(!offset) <- !key;
          clocks.(!offset) <- (1 + (((((!key * 17) + (!index * 37)) + (!shard * 13)) + (!replica * 23)) mod 213));
          entries.(!offset) <- ((((!key * 13) + (!index * 19)) + (!replica * 31)) mod 107);
          if ((((!key + (!replica * 7)) + !index) mod 11) = 0) then begin
            entries.(!offset) <- 0;
          end;
          index := (!index + 1);
        done;
        replica := (!replica + 1);
      done;
      let pending = ref (1) in
      while (!pending > 0) do
        let key = ref (8192) in
        replica := 0;
        while (!replica < 3) do
          let cursor = ref (heads.(!replica)) in
          if (!cursor < 1024) then begin
            let offset = ref (((!replica * 1024) + !cursor)) in
            if (keys.(!offset) < !key) then begin
              key := keys.(!offset);
            end;
          end;
          replica := (!replica + 1);
        done;
        if (!key = 8192) then begin
          pending := 0;
        end else begin
          let winning_clock = ref (0) in
          let winning_value = ref (0) in
          replica := 0;
          while (!replica < 3) do
            let cursor = ref (heads.(!replica)) in
            let reading = ref (1) in
            while ((!cursor < 1024) && (!reading > 0)) do
              let offset = ref (((!replica * 1024) + !cursor)) in
              if (keys.(!offset) = !key) then begin
                if (clocks.(!offset) >= !winning_clock) then begin
                  winning_clock := clocks.(!offset);
                  winning_value := entries.(!offset);
                end;
                cursor := (!cursor + 1);
              end else begin
                reading := 0;
              end;
            done;
            heads.(!replica) <- !cursor;
            replica := (!replica + 1);
          done;
          if (!winning_value > 0) then begin
            digest := (mix (!digest) (!key));
            digest := (mix (!digest) (((!winning_clock * 113) + !winning_value)));
          end;
        end;
      done;
      digest := (mix (!digest) (!shard));
      shard := (!shard + 1);
    done;
    raise (Result (!digest));
    0
  with Result n -> n

let () = install (fun _ -> benchmark ())
