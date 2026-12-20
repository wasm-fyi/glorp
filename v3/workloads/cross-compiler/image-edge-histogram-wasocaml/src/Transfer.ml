(* Sobel orientation histograms after directional non-maximum suppression. *)
let benchmark () =
  let digest = ref 17 in
  let side = 128 in
  let offsets = [| 1; 128; 129; 127 |] in
  for frame = 0 to 13 do
    let pixels = Array.init (side * 96) (fun pixel ->
      let x = pixel mod side in
      let y = pixel / side in
      (x*x + 9*y + 21*frame + 71*(x/23)*(y/14)) mod 256) in
    let gradient = Array.make (Array.length pixels) 0 in
    let orientation = Array.make (Array.length pixels) 0 in
    let histogram = Array.make 192 0 in
    for y = 1 to 94 do
      for x = 1 to 126 do
        let p = y*side+x in
        let a = pixels.(p-129) and b = pixels.(p-128) and c = pixels.(p-127) in
        let d = pixels.(p-1) and f = pixels.(p+1) in
        let g = pixels.(p+127) and h = pixels.(p+128) and j = pixels.(p+129) in
        let gx = c+2*f+j-a-2*d-g in
        let gy = g+2*h+j-a-2*b-c in
        let ax = if gx < 0 then 0-gx else gx in
        let ay = if gy < 0 then 0-gy else gy in
        let dir =
          if 2*ay < ax then 0
          else if 2*ax < ay then 1
          else if gx*gy >= 0 then 2
          else 3 in
        gradient.(p) <- ax+ay;
        orientation.(p) <- dir
      done
    done;
    for y = 1 to 94 do
      for x = 1 to 126 do
        let p = y*side+x in
        let dir = orientation.(p) in
        let offset = offsets.(dir) in
        let strength = gradient.(p) in
        if gradient.(p-offset) < strength && strength >= gradient.(p+offset) then begin
          let bin = 32*(y/16)+4*(x/16)+dir in
          histogram.(bin) <- histogram.(bin)+strength
        end
      done
    done;
    Array.iter (fun value -> digest := (!digest*31+value) mod 16777213) histogram
  done;
  !digest

let () = Callback.register "benchmark" benchmark
