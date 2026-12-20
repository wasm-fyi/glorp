(* A Liang-Barsky clipper that compares rational bounds without rounding. *)
let clip x0 y0 x1 y1 =
  let dx = x1 - x0 in
  let dy = y1 - y0 in
  let lower_num = ref 0 in
  let lower_den = ref 1 in
  let upper_num = ref 1 in
  let upper_den = ref 1 in
  let bound direction capacity =
    if direction = 0 then capacity >= 0
    else if direction < 0 then begin
      let numerator = 0 - capacity in
      let denominator = 0 - direction in
      if numerator * !lower_den > !lower_num * denominator then begin
        lower_num := numerator;
        lower_den := denominator
      end;
      true
    end else begin
      if capacity * !upper_den < !upper_num * direction then begin
        upper_num := capacity;
        upper_den := direction
      end;
      true
    end
  in
  if bound (0 - dx) x0 && bound dx (191 - x0) &&
     bound (0 - dy) y0 && bound dy (127 - y0) &&
     !lower_num * !upper_den <= !upper_num * !lower_den then begin
    let ax = (x0 * !lower_den + dx * !lower_num) / !lower_den in
    let ay = (y0 * !lower_den + dy * !lower_num) / !lower_den in
    let bx = (x0 * !upper_den + dx * !upper_num) / !upper_den in
    let by = (y0 * !upper_den + dy * !upper_num) / !upper_den in
    1 + 13 * ax + 17 * ay + 23 * bx + 31 * by
  end else 0

let benchmark () =
  let endpoints = Array.make 1920 0 in
  let digest = ref 17 in
  for view = 0 to 62 do
    for line = 0 to 479 do
      let offset = line * 4 in
      endpoints.(offset) <- ((line * 61 + view * 17 + line / 37 * 11) mod 339) - 76;
      endpoints.(offset + 1) <- ((line * 19 + view * 31) mod 281) - 70;
      endpoints.(offset + 2) <- ((line * 23 + view * 47 + line / 17 * 3) mod 340) - 75;
      endpoints.(offset + 3) <- ((line * 53 + view * 11) mod 278) - 67
    done;
    for line = 0 to 479 do
      let offset = line * 4 in
      let result = clip endpoints.(offset) endpoints.(offset + 1) endpoints.(offset + 2) endpoints.(offset + 3) in
      digest := (!digest * 31 + result + (line mod 11)) mod 16777213
    done
  done;
  !digest

let () = Callback.register "benchmark" benchmark
