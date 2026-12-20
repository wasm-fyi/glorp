library BenchmarkApp;

{$mode objfpc}

var
  v_readings: array[0..1535] of LongInt;
  v_residuals: array[0..1535] of LongInt;
  v_packet: array[0..32767] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_record_id, v_offset, v_previous, v_i, v_sample, v_delta, v_code, v_base, v_sum, v_divisor, v_prefix, v_remain, v_weight: LongInt;
begin
  FillChar(v_readings, SizeOf(v_readings), 0);
  FillChar(v_residuals, SizeOf(v_residuals), 0);
  FillChar(v_packet, SizeOf(v_packet), 0);
    v_digest := 17;
    v_record_id := 0;
    while (v_record_id < 24) do begin
      v_offset := 0;
      v_previous := 1024;
      v_i := 0;
      while (v_i < 1536) do begin
        v_sample := ((960 + ((v_i div 48) * 7)) + ((v_i mod 48) * (1 + ((v_record_id + (v_i div 193)) mod 5))));
        v_sample := (v_sample + (((v_i * 11) + (v_record_id * 31)) mod (3 + ((v_i div 128) mod 17))));
        v_delta := (v_sample - v_previous);
        v_code := (2 * v_delta);
        if (v_delta < 0) then begin
          v_code := ((0 - (2 * v_delta)) - 1);
        end;
        v_readings[v_i] := v_sample;
        v_residuals[v_i] := v_code;
        v_previous := v_sample;
        v_i := (v_i + 1);
      end;
      v_base := 0;
      while (v_base < 1536) do begin
        v_sum := 0;
        v_i := v_base;
        while (v_i < (v_base + 48)) do begin
          v_sum := (v_sum + v_residuals[v_i]);
          v_i := (v_i + 1);
        end;
        v_divisor := 1;
        while ((v_divisor * 96) < v_sum) do begin
          v_divisor := (v_divisor * 2);
        end;
        v_packet[v_offset] := v_divisor;
        v_offset := (v_offset + 1);
        v_i := v_base;
        while (v_i < (v_base + 48)) do begin
          v_code := v_residuals[v_i];
          v_prefix := (v_code div v_divisor);
          while (v_prefix > 0) do begin
            v_packet[v_offset] := 0;
            v_offset := (v_offset + 1);
            v_prefix := (v_prefix - 1);
          end;
          v_packet[v_offset] := 1;
          v_offset := (v_offset + 1);
          v_remain := (v_code mod v_divisor);
          v_weight := 1;
          while (v_weight < v_divisor) do begin
            v_packet[v_offset] := ((v_remain div v_weight) mod 2);
            v_offset := (v_offset + 1);
            v_weight := (v_weight * 2);
          end;
          v_i := (v_i + 1);
        end;
        v_base := (v_base + 48);
      end;
      v_digest := v_mix(v_digest, v_offset);
      v_previous := 1024;
      v_offset := 0;
      v_base := 0;
      while (v_base < 1536) do begin
        v_divisor := v_packet[v_offset];
        v_offset := (v_offset + 1);
        v_i := v_base;
        while (v_i < (v_base + 48)) do begin
          v_code := 0;
          while (v_packet[v_offset] = 0) do begin
            v_code := (v_code + v_divisor);
            v_offset := (v_offset + 1);
          end;
          v_offset := (v_offset + 1);
          v_weight := 1;
          while (v_weight < v_divisor) do begin
            v_code := (v_code + (v_weight * v_packet[v_offset]));
            v_offset := (v_offset + 1);
            v_weight := (v_weight * 2);
          end;
          v_delta := (v_code div 2);
          if ((v_code mod 2) > 0) then begin
            v_delta := ((0 - v_delta) - 1);
          end;
          v_previous := (v_previous + v_delta);
          v_digest := v_mix(v_digest, (v_previous + v_readings[v_i]));
          v_i := (v_i + 1);
        end;
        v_base := (v_base + 48);
      end;
      v_record_id := (v_record_id + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
