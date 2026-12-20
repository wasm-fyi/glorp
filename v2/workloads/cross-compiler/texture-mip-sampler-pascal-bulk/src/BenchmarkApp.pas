library BenchmarkApp;

{$mode objfpc}

var
  v_texels: array[0..4095] of LongInt;
  v_mip_one: array[0..1023] of LongInt;
  v_mip_two: array[0..255] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_mip_case, v_pos, v_x, v_y, v_base, v_sample, v_x_fp, v_y_fp, v_level, v_band, v_scale, v_xf, v_yf, v_r, v_b, v_a00, v_a01, v_a10, v_a11, v_top, v_bottom, v_value: LongInt;
begin
  FillChar(v_texels, SizeOf(v_texels), 0);
  FillChar(v_mip_one, SizeOf(v_mip_one), 0);
  FillChar(v_mip_two, SizeOf(v_mip_two), 0);
    v_digest := 17;
    v_mip_case := 0;
    while (v_mip_case < 28) do begin
      v_pos := 0;
      while (v_pos < 4096) do begin
        v_x := (v_pos mod 64);
        v_y := (v_pos div 64);
        v_texels[v_pos] := (((((v_x * 73) + (v_y * 43)) + (v_mip_case * 29)) + (((v_x div 9) * (v_y div 5)) * 67)) mod 256);
        v_pos := (v_pos + 1);
      end;
      v_pos := 0;
      while (v_pos < 1024) do begin
        v_base := (((v_pos div 32) * 128) + ((v_pos mod 32) * 2));
        v_mip_one[v_pos] := (((((v_texels[v_base] + v_texels[(v_base + 1)]) + v_texels[(v_base + 64)]) + v_texels[(v_base + 65)]) + 2) div 4);
        v_pos := (v_pos + 1);
      end;
      v_pos := 0;
      while (v_pos < 256) do begin
        v_base := (((v_pos div 16) * 64) + ((v_pos mod 16) * 2));
        v_mip_two[v_pos] := (((((v_mip_one[v_base] + v_mip_one[(v_base + 1)]) + v_mip_one[(v_base + 32)]) + v_mip_one[(v_base + 33)]) + 2) div 4);
        v_pos := (v_pos + 1);
      end;
      v_sample := 0;
      while (v_sample < 8192) do begin
        v_x_fp := ((((v_sample * (97 + (v_mip_case mod 11))) + ((v_sample div 37) * 71)) + (v_mip_case * 19)) mod 4096);
        v_y_fp := ((((v_sample * (59 + (v_mip_case mod 17))) + ((v_sample div 23) * 131)) + (v_mip_case * 37)) mod 4096);
        v_level := ((((v_sample * 13) + (v_mip_case * 7)) + ((v_sample div 89) * 31)) mod 3);
        v_band := 64;
        if (v_level = 1) then begin
          v_band := 32;
        end else if (v_level = 2) then begin
          v_band := 16;
        end;
        v_scale := (64 div v_band);
        v_x_fp := (v_x_fp div v_scale);
        v_y_fp := (v_y_fp div v_scale);
        v_x := (v_x_fp div 64);
        v_y := (v_y_fp div 64);
        v_xf := (v_x_fp mod 64);
        v_yf := (v_y_fp mod 64);
        v_r := ((v_x + 1) mod v_band);
        v_b := ((v_y + 1) mod v_band);
        v_a00 := 0;
        v_a01 := 0;
        v_a10 := 0;
        v_a11 := 0;
        if (v_level = 0) then begin
          v_a00 := v_texels[((v_y * v_band) + v_x)];
          v_a01 := v_texels[((v_y * v_band) + v_r)];
          v_a10 := v_texels[((v_b * v_band) + v_x)];
          v_a11 := v_texels[((v_b * v_band) + v_r)];
        end else if (v_level = 1) then begin
          v_a00 := v_mip_one[((v_y * v_band) + v_x)];
          v_a01 := v_mip_one[((v_y * v_band) + v_r)];
          v_a10 := v_mip_one[((v_b * v_band) + v_x)];
          v_a11 := v_mip_one[((v_b * v_band) + v_r)];
        end else begin
          v_a00 := v_mip_two[((v_y * v_band) + v_x)];
          v_a01 := v_mip_two[((v_y * v_band) + v_r)];
          v_a10 := v_mip_two[((v_b * v_band) + v_x)];
          v_a11 := v_mip_two[((v_b * v_band) + v_r)];
        end;
        v_top := ((v_a00 * (64 - v_xf)) + (v_a01 * v_xf));
        v_bottom := ((v_a10 * (64 - v_xf)) + (v_a11 * v_xf));
        v_value := ((((v_top * (64 - v_yf)) + (v_bottom * v_yf)) + 2048) div 4096);
        v_digest := v_mix(v_digest, v_value);
        v_sample := (v_sample + 1);
      end;
      v_mip_case := (v_mip_case + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
