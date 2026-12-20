library BenchmarkApp;

{$mode objfpc}

var
  v_pixels: array[0..12287] of LongInt;
  v_gradient: array[0..12287] of LongInt;
  v_orientation: array[0..12287] of LongInt;
  v_histogram: array[0..191] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_absolute(v_x: LongInt): LongInt; forward;
function v_benchmark: LongInt; cdecl; forward;

function v_absolute(v_x: LongInt): LongInt;
begin
    if (v_x < 0) then begin
      Exit((-v_x));
    end;
    Exit(v_x);
  end;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_frame, v_i, v_x, v_y, v_p, v_a, v_b, v_c, v_d, v_f, v_g, v_h, v_j, v_gx, v_gy, v_ax, v_ay, v_dir, v_offset, v_weight, v_bin: LongInt;
begin
  FillChar(v_pixels, SizeOf(v_pixels), 0);
  FillChar(v_gradient, SizeOf(v_gradient), 0);
  FillChar(v_orientation, SizeOf(v_orientation), 0);
  FillChar(v_histogram, SizeOf(v_histogram), 0);
    v_digest := 17;
    v_frame := 0;
    while (v_frame < 14) do begin
      v_i := 0;
      while (v_i < 12288) do begin
        v_x := (v_i mod 128);
        v_y := (v_i div 128);
        v_pixels[v_i] := (((((v_x * v_x) + (v_y * 9)) + (v_frame * 21)) + (((v_x div 23) * (v_y div 14)) * 71)) mod 256);
        v_gradient[v_i] := 0;
        v_i := (v_i + 1);
      end;
      v_i := 0;
      while (v_i < 192) do begin
        v_histogram[v_i] := 0;
        v_i := (v_i + 1);
      end;
      v_y := 1;
      while (v_y < 95) do begin
        v_x := 1;
        while (v_x < 127) do begin
          v_p := ((v_y * 128) + v_x);
          v_a := v_pixels[(v_p - 129)];
          v_b := v_pixels[(v_p - 128)];
          v_c := v_pixels[(v_p - 127)];
          v_d := v_pixels[(v_p - 1)];
          v_f := v_pixels[(v_p + 1)];
          v_g := v_pixels[(v_p + 127)];
          v_h := v_pixels[(v_p + 128)];
          v_j := v_pixels[(v_p + 129)];
          v_gx := (((((v_c + (2 * v_f)) + v_j) - v_a) - (2 * v_d)) - v_g);
          v_gy := (((((v_g + (2 * v_h)) + v_j) - v_a) - (2 * v_b)) - v_c);
          v_ax := v_absolute(v_gx);
          v_ay := v_absolute(v_gy);
          v_dir := 0;
          if ((v_ay * 2) < v_ax) then begin
            v_dir := 0;
          end else if ((v_ax * 2) < v_ay) then begin
            v_dir := 1;
          end else if ((v_gx * v_gy) >= 0) then begin
            v_dir := 2;
          end else begin
            v_dir := 3;
          end;
          v_orientation[v_p] := v_dir;
          v_gradient[v_p] := (v_ax + v_ay);
          v_x := (v_x + 1);
        end;
        v_y := (v_y + 1);
      end;
      v_y := 1;
      while (v_y < 95) do begin
        v_x := 1;
        while (v_x < 127) do begin
          v_p := ((v_y * 128) + v_x);
          v_dir := v_orientation[v_p];
          v_offset := 1;
          if (v_dir = 1) then begin
            v_offset := 128;
          end else if (v_dir = 2) then begin
            v_offset := 129;
          end else if (v_dir = 3) then begin
            v_offset := 127;
          end;
          v_weight := v_gradient[v_p];
          if ((v_weight > v_gradient[(v_p - v_offset)]) and (v_weight >= v_gradient[(v_p + v_offset)])) then begin
            v_bin := (((((v_y div 16) * 8) + (v_x div 16)) * 4) + v_dir);
            v_histogram[v_bin] := (v_histogram[v_bin] + v_weight);
          end;
          v_x := (v_x + 1);
        end;
        v_y := (v_y + 1);
      end;
      v_i := 0;
      while (v_i < 192) do begin
        v_digest := v_mix(v_digest, v_histogram[v_i]);
        v_i := (v_i + 1);
      end;
      v_frame := (v_frame + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
