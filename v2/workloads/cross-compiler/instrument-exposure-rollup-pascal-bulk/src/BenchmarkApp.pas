library BenchmarkApp;

{$mode objfpc}

var
  v_luminance: array[0..20479] of LongInt;
  v_usable: array[0..20479] of LongInt;
  v_tile_exposure: array[0..79] of LongInt;
  v_tile_saturation: array[0..79] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_frame, v_i, v_x, v_y, v_mask_value, v_tile, v_reading: LongInt;
begin
  FillChar(v_luminance, SizeOf(v_luminance), 0);
  FillChar(v_usable, SizeOf(v_usable), 0);
  FillChar(v_tile_exposure, SizeOf(v_tile_exposure), 0);
  FillChar(v_tile_saturation, SizeOf(v_tile_saturation), 0);
    v_digest := 17;
    v_frame := 0;
    while (v_frame < 18) do begin
      v_i := 0;
      while (v_i < 20480) do begin
        v_x := (v_i mod 160);
        v_y := (v_i div 160);
        v_luminance[v_i] := (((((v_x * 31) + (v_y * 19)) + ((v_x * v_y) * 13)) + (((v_x div 17) * v_frame) * 47)) mod 1024);
        v_mask_value := 1;
        if (((((v_x * 11) + (v_y * 17)) + (v_frame * 31)) mod 73) < 7) then begin
          v_mask_value := 0;
        end;
        v_usable[v_i] := v_mask_value;
        v_i := (v_i + 1);
      end;
      v_i := 0;
      while (v_i < 80) do begin
        v_tile_exposure[v_i] := 0;
        v_tile_saturation[v_i] := 0;
        v_i := (v_i + 1);
      end;
      v_i := 0;
      while (v_i < 20480) do begin
        v_x := (v_i mod 160);
        v_y := (v_i div 160);
        v_tile := ((v_x div 16) + (10 * (v_y div 16)));
        v_reading := v_luminance[v_i];
        v_tile_exposure[v_tile] := (v_tile_exposure[v_tile] + (v_reading * v_usable[v_i]));
        if ((v_reading >= 984) and (v_usable[v_i] > 0)) then begin
          v_tile_saturation[v_tile] := (v_tile_saturation[v_tile] + 1);
        end;
        v_i := (v_i + 1);
      end;
      v_i := 0;
      while (v_i < 80) do begin
        v_digest := v_mix(v_digest, v_tile_exposure[v_i]);
        v_digest := v_mix(v_digest, v_tile_saturation[v_i]);
        v_i := (v_i + 1);
      end;
      v_frame := (v_frame + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
