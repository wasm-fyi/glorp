(* OCaml bytecode compiled directly by wasm_of_ocaml. *)
external install : (int -> int) -> unit = "glorp_install"
exception Result of int
let received = Array.make 4096 0
let payload_bytes = Array.make 4096 0
let burst_order = Array.make 256 0

let mix digest value =
  try
    raise (Result ((((digest * 31) + value) mod 16777213)));
    0
  with Result n -> n

let benchmark () =
  try
    let digest = ref (17) in
    let stream_id = ref (0) in
    while (!stream_id < 32) do
      let pos = ref (0) in
      while (!pos < 4096) do
        received.(!pos) <- 0;
        payload_bytes.(!pos) <- 0;
        pos := (!pos + 1);
      done;
      let item = ref (0) in
      while (!item < 256) do
        burst_order.(!item) <- (((73 * !item) + (!stream_id * 31)) mod 256);
        item := (!item + 1);
      done;
      item := 0;
      let delivered = ref (0) in
      let duplicates = ref (0) in
      while (!item < 256) do
        let fragment = ref (burst_order.(!item)) in
        let base = ref ((!fragment * 16)) in
        let size = ref ((16 + (((!fragment * 17) + (!stream_id * 13)) mod 27))) in
        if ((!base + !size) > 4096) then begin
          size := (4096 - !base);
        end;
        let local_pos = ref (0) in
        while (!local_pos < !size) do
          pos := (!base + !local_pos);
          if (received.(!pos) = 1) then begin
            duplicates := (!duplicates + 1);
          end else begin
            received.(!pos) <- 1;
            payload_bytes.(!pos) <- ((((!pos * 193) + ((!pos / 19) * 173)) + (!stream_id * 13)) mod 251);
          end;
          local_pos := (!local_pos + 1);
        done;
        let open_stream = ref (1) in
        let flushed = ref (0) in
        while ((!delivered < 4096) && (!open_stream > 0)) do
          if (received.(!delivered) = 1) then begin
            digest := (mix (!digest) (payload_bytes.(!delivered)));
            delivered := (!delivered + 1);
            flushed := (!flushed + 1);
          end else begin
            open_stream := 0;
          end;
        done;
        digest := (mix (!digest) (!flushed));
        item := (!item + 1);
      done;
      digest := (mix (!digest) (!delivered));
      digest := (mix (!digest) (!duplicates));
      stream_id := (!stream_id + 1);
    done;
    raise (Result (!digest));
    0
  with Result n -> n

let () = install (fun _ -> benchmark ())
