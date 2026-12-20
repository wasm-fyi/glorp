library BenchmarkApp;

{$mode objfpc}

var
  v_band_exposure: array[0..15] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_frame, v_band, v_sample, v_x, v_y, v_raw_peak, v_dark, v_gain, v_corrected: LongInt;
begin
  FillChar(v_band_exposure, SizeOf(v_band_exposure), 0);
    v_digest := 17;
    v_frame := 0;
    while (v_frame < 32) do begin
      v_band := 0;
      while (v_band < 16) do begin
        v_band_exposure[v_band] := 0;
        v_band := (v_band + 1);
      end;
      v_sample := 0;
      while (v_sample < 16384) do begin
        v_x := (v_sample mod 128);
        v_y := (v_sample div 128);
        v_raw_peak := (((((73 * v_x) + (47 * v_y)) + (17 * v_frame)) + ((v_x * v_y) * 3)) mod 4096);
        v_dark := (80 + (((11 * v_x) + (5 * v_frame)) mod 240));
        v_gain := (4 + (((v_x div 8) + v_frame) mod 7));
        v_corrected := (v_raw_peak - v_dark);
        if (v_corrected < 0) then begin
          v_corrected := 0;
        end;
        if (((((29 * v_x) + (17 * v_y)) + (7 * v_frame)) mod 119) < 21) then begin
          v_corrected := ((v_corrected div 4) + 704);
        end else begin
          v_corrected := ((v_corrected * v_gain) div 8);
        end;
        if (v_corrected > 4095) then begin
          v_corrected := 4095;
        end;
        v_band := (v_x div 8);
        v_band_exposure[v_band] := (v_band_exposure[v_band] + v_corrected);
        v_sample := (v_sample + 1);
      end;
      v_band := 0;
      while (v_band < 16) do begin
        v_digest := v_mix(v_digest, v_band_exposure[v_band]);
        v_band := (v_band + 1);
      end;
      v_frame := (v_frame + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
