library BenchmarkApp;

{$mode objfpc}

var
  v_window: array[0..127] of LongInt;
  v_histogram: array[0..255] of LongInt;
  v_buckets: array[0..15] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_channel, v_value, v_group, v_sample, v_corrected, v_center, v_reading, v_cursor, v_count, v_dropped, v_rank, v_median, v_diff: LongInt;
begin
  FillChar(v_window, SizeOf(v_window), 0);
  FillChar(v_histogram, SizeOf(v_histogram), 0);
  FillChar(v_buckets, SizeOf(v_buckets), 0);
    v_digest := 17;
    v_channel := 0;
    while (v_channel < 28) do begin
      v_value := 0;
      while (v_value < 256) do begin
        v_histogram[v_value] := 0;
        v_value := (v_value + 1);
      end;
      v_group := 0;
      while (v_group < 16) do begin
        v_buckets[v_group] := 0;
        v_group := (v_group + 1);
      end;
      v_sample := 0;
      v_corrected := 0;
      while (v_sample < 4096) do begin
        v_center := (80 + ((((v_sample div 17) * 19) + (v_channel * 17)) mod 95));
        v_reading := ((v_center + (((v_sample * 97) + (v_channel * 73)) mod 37)) - 18);
        if (((((v_sample * 53) + (v_channel * 47)) + ((v_sample div 13) * 19)) mod 83) < 6) then begin
          v_reading := (((v_sample * 97) + (v_channel * 19)) mod 256);
        end;
        v_cursor := (v_sample mod 128);
        v_count := (v_sample + 1);
        if (v_sample >= 128) then begin
          v_dropped := v_window[v_cursor];
          v_histogram[v_dropped] := (v_histogram[v_dropped] - 1);
          v_group := (v_dropped div 16);
          v_buckets[v_group] := (v_buckets[v_group] - 1);
          v_count := 128;
        end;
        v_window[v_cursor] := v_reading;
        v_histogram[v_reading] := (v_histogram[v_reading] + 1);
        v_group := (v_reading div 16);
        v_buckets[v_group] := (v_buckets[v_group] + 1);
        v_rank := ((v_count + 1) div 2);
        v_group := 0;
        while (v_rank > v_buckets[v_group]) do begin
          v_rank := (v_rank - v_buckets[v_group]);
          v_group := (v_group + 1);
        end;
        v_median := (16 * v_group);
        while (v_rank > v_histogram[v_median]) do begin
          v_rank := (v_rank - v_histogram[v_median]);
          v_median := (v_median + 1);
        end;
        v_diff := (v_reading - v_median);
        if (v_diff < 0) then begin
          v_diff := (0 - v_diff);
        end;
        if (v_diff > (43 + (v_channel mod 11))) then begin
          v_corrected := (v_corrected + 1);
          v_reading := v_median;
        end;
        v_digest := v_mix(v_digest, v_reading);
        v_sample := (v_sample + 1);
      end;
      v_digest := v_mix(v_digest, v_corrected);
      v_channel := (v_channel + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
