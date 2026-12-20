library BenchmarkApp;

{$mode objfpc}

var
  v_image: array[0..4095] of LongInt;
  v_lifting: array[0..63] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_tile, v_pos, v_y, v_x, v_span, v_axis, v_scan, v_starting, v_stride, v_pair, v_half, v_p, v_a, v_d, v_pixel, v_detail, v_avg: LongInt;
begin
  FillChar(v_image, SizeOf(v_image), 0);
  FillChar(v_lifting, SizeOf(v_lifting), 0);
    v_digest := 17;
    v_tile := 0;
    while (v_tile < 28) do begin
      v_pos := 0;
      while (v_pos < 4096) do begin
        v_y := (v_pos div 64);
        v_x := (v_pos mod 64);
        v_image[v_pos] := ((((((v_x * 13) + (v_y * 17)) + (((v_x div 9) * (v_y div 13)) * 71)) + (v_tile * 19)) mod 257) + ((((v_x * v_y) * 31) + v_tile) mod 23));
        v_pos := (v_pos + 1);
      end;
      v_span := 64;
      while (v_span > 8) do begin
        v_axis := 0;
        while (v_axis < 2) do begin
          v_scan := 0;
          while (v_scan < v_span) do begin
            v_starting := (v_scan * 64);
            v_stride := 1;
            if (v_axis = 1) then begin
              v_starting := v_scan;
              v_stride := 64;
            end;
            v_pair := 0;
            v_half := (v_span div 2);
            while (v_pair < v_half) do begin
              v_p := (v_starting + ((v_pair * 2) * v_stride));
              v_a := v_image[v_p];
              v_d := (v_image[(v_p + v_stride)] - v_a);
              v_lifting[v_pair] := (v_a + (v_d div 2));
              v_lifting[(v_pair + v_half)] := v_d;
              v_pair := (v_pair + 1);
            end;
            v_pixel := 0;
            while (v_pixel < v_span) do begin
              v_image[(v_starting + (v_pixel * v_stride))] := v_lifting[v_pixel];
              v_pixel := (v_pixel + 1);
            end;
            v_scan := (v_scan + 1);
          end;
          v_axis := (v_axis + 1);
        end;
        v_span := (v_span div 2);
      end;
      v_pos := 0;
      while (v_pos < 4096) do begin
        if (((v_pos div 64) >= 8) or ((v_pos mod 64) >= 8)) then begin
          v_detail := v_image[v_pos];
          if ((v_detail > (-13)) and (v_detail < 13)) then begin
            v_image[v_pos] := 0;
          end;
        end;
        v_pos := (v_pos + 1);
      end;
      v_span := 16;
      while (v_span <= 64) do begin
        v_axis := 0;
        while (v_axis < 2) do begin
          v_scan := 0;
          while (v_scan < v_span) do begin
            v_starting := v_scan;
            v_stride := 64;
            if (v_axis = 1) then begin
              v_starting := (v_scan * 64);
              v_stride := 1;
            end;
            v_pair := 0;
            v_half := (v_span div 2);
            while (v_pair < v_half) do begin
              v_avg := v_image[(v_starting + (v_pair * v_stride))];
              v_d := v_image[(v_starting + ((v_pair + v_half) * v_stride))];
              v_a := (v_avg - (v_d div 2));
              v_lifting[(2 * v_pair)] := v_a;
              v_lifting[((2 * v_pair) + 1)] := (v_a + v_d);
              v_pair := (v_pair + 1);
            end;
            v_pixel := 0;
            while (v_pixel < v_span) do begin
              v_image[(v_starting + (v_pixel * v_stride))] := v_lifting[v_pixel];
              v_pixel := (v_pixel + 1);
            end;
            v_scan := (v_scan + 1);
          end;
          v_axis := (v_axis + 1);
        end;
        v_span := (v_span * 2);
      end;
      v_pos := 0;
      while (v_pos < 4096) do begin
        v_digest := v_mix(v_digest, (v_image[v_pos] + 1024));
        v_pos := (v_pos + 1);
      end;
      v_tile := (v_tile + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
