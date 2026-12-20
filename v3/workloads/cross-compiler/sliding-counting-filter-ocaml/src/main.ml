(* OCaml bytecode compiled directly by wasm_of_ocaml. *)
external install : (int -> int) -> unit = "glorp_install"
exception Result of int
let recent = Array.make 384 0
let exact = Array.make 4096 0
let hashed = Array.make 1024 0

let mix digest value =
  try
    raise (Result ((((digest * 31) + value) mod 16777213)));
    0
  with Result n -> n

let benchmark () =
  try
    let digest = ref (17) in
    let site = ref (0) in
    while (!site < 30) do
      let pos = ref (0) in
      while (!pos < 1024) do
        hashed.(!pos) <- 0;
        pos := (!pos + 1);
      done;
      pos := 0;
      while (!pos < 4096) do
        exact.(!pos) <- 0;
        pos := (!pos + 1);
      done;
      let packet = ref (0) in
      let predicted = ref (0) in
      let duplicate = ref (0) in
      let false_positive = ref (0) in
      while (!packet < 8192) do
        let slot = ref ((!packet mod 384)) in
        if (!packet >= 384) then begin
          let previous_id = ref (recent.(!slot)) in
          let a = ref (((((!previous_id * 73) + ((!previous_id / 13) * 31)) + (!site * 29)) mod 1024)) in
          let b = ref (((((!previous_id * 19) + ((!previous_id / 31) * 47)) + (!site * 17)) mod 1024)) in
          let c = ref (((((!previous_id * 47) + ((!previous_id / 11) * 73)) + (!site * 13)) mod 1024)) in
          hashed.(!a) <- (hashed.(!a) - 1);
          hashed.(!b) <- (hashed.(!b) - 1);
          hashed.(!c) <- (hashed.(!c) - 1);
          exact.(!previous_id) <- (exact.(!previous_id) - 1);
        end;
        let device_id = ref (((((!packet * 193) + ((!packet / 17) * 71)) + (!site * 83)) mod 4096)) in
        if ((((!packet * 71) + (!site * 29)) mod 83) < 34) then begin
          device_id := ((((!packet * 53) + ((!packet / 23) * 71)) + (!site * 17)) mod 384);
        end;
        let a = ref (((((!device_id * 73) + ((!device_id / 13) * 31)) + (!site * 29)) mod 1024)) in
        let b = ref (((((!device_id * 19) + ((!device_id / 31) * 47)) + (!site * 17)) mod 1024)) in
        let c = ref (((((!device_id * 47) + ((!device_id / 11) * 73)) + (!site * 13)) mod 1024)) in
        if ((hashed.(!a) > 0) && (hashed.(!b) > 0) && (hashed.(!c) > 0)) then begin
          predicted := (!predicted + 1);
          if (exact.(!device_id) = 0) then begin
            false_positive := (!false_positive + 1);
          end;
        end;
        if (exact.(!device_id) > 0) then begin
          duplicate := (!duplicate + 1);
        end;
        hashed.(!a) <- (hashed.(!a) + 1);
        hashed.(!b) <- (hashed.(!b) + 1);
        hashed.(!c) <- (hashed.(!c) + 1);
        exact.(!device_id) <- (exact.(!device_id) + 1);
        recent.(!slot) <- !device_id;
        if ((!packet mod 67) = 0) then begin
          digest := (mix (!digest) (!predicted));
          digest := (mix (!digest) (!duplicate));
          digest := (mix (!digest) (!false_positive));
        end;
        packet := (!packet + 1);
      done;
      digest := (mix (!digest) (!predicted));
      digest := (mix (!digest) (!duplicate));
      digest := (mix (!digest) (!false_positive));
      site := (!site + 1);
    done;
    raise (Result (!digest));
    0
  with Result n -> n

let () = install (fun _ -> benchmark ())
