library BenchmarkApp;

{$mode objfpc}

var
  v_parcel_keys: array[0..2047] of LongInt;
  v_parcel_weights: array[0..2047] of LongInt;
  v_sorted_keys: array[0..2047] of LongInt;
  v_sorted_weights: array[0..2047] of LongInt;
  v_buckets: array[0..31] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_depot, v_i, v_destination, v_service, v_radix, v_bucket, v_pass_key, v_offset, v_count, v_weight, v_prev, v_key: LongInt;
begin
  FillChar(v_parcel_keys, SizeOf(v_parcel_keys), 0);
  FillChar(v_parcel_weights, SizeOf(v_parcel_weights), 0);
  FillChar(v_sorted_keys, SizeOf(v_sorted_keys), 0);
  FillChar(v_sorted_weights, SizeOf(v_sorted_weights), 0);
  FillChar(v_buckets, SizeOf(v_buckets), 0);
    v_digest := 17;
    v_depot := 0;
    while (v_depot < 24) do begin
      v_i := 0;
      while (v_i < 2048) do begin
        v_destination := ((((v_i * v_i) + (v_depot * 13)) + ((v_i div 19) * 17)) mod 113);
        v_service := ((((v_i * 13) + (v_depot * 7)) + (v_i div 37)) mod 6);
        v_parcel_keys[v_i] := ((128 * v_service) + v_destination);
        v_parcel_weights[v_i] := (((((v_i * 31) + ((v_i div 13) * 17)) + (v_depot * 13)) mod 983) + 17);
        v_i := (v_i + 1);
      end;
      v_radix := 1;
      while (v_radix <= 32) do begin
        v_bucket := 0;
        while (v_bucket < 32) do begin
          v_buckets[v_bucket] := 0;
          v_bucket := (v_bucket + 1);
        end;
        v_i := 0;
        while (v_i < 2048) do begin
          v_pass_key := v_parcel_keys[v_i];
          v_bucket := ((v_pass_key div v_radix) mod 32);
          v_buckets[v_bucket] := (v_buckets[v_bucket] + 1);
          v_i := (v_i + 1);
        end;
        v_bucket := 0;
        v_offset := 0;
        while (v_bucket < 32) do begin
          v_count := v_buckets[v_bucket];
          v_buckets[v_bucket] := v_offset;
          v_offset := (v_offset + v_count);
          v_bucket := (v_bucket + 1);
        end;
        v_i := 0;
        while (v_i < 2048) do begin
          v_pass_key := v_parcel_keys[v_i];
          v_bucket := ((v_pass_key div v_radix) mod 32);
          v_offset := v_buckets[v_bucket];
          v_sorted_keys[v_offset] := v_parcel_keys[v_i];
          v_sorted_weights[v_offset] := v_parcel_weights[v_i];
          v_buckets[v_bucket] := (v_offset + 1);
          v_i := (v_i + 1);
        end;
        v_i := 0;
        while (v_i < 2048) do begin
          v_parcel_keys[v_i] := v_sorted_keys[v_i];
          v_parcel_weights[v_i] := v_sorted_weights[v_i];
          v_i := (v_i + 1);
        end;
        v_radix := (v_radix * 32);
      end;
      v_weight := 0;
      v_prev := v_parcel_keys[0];
      v_i := 0;
      while (v_i < 2048) do begin
        v_key := v_parcel_keys[v_i];
        if (v_key <> v_prev) then begin
          v_digest := v_mix(v_digest, v_prev);
          v_digest := v_mix(v_digest, v_weight);
          v_weight := 0;
          v_prev := v_key;
        end;
        v_weight := (v_weight + v_parcel_weights[v_i]);
        v_digest := v_mix(v_digest, v_parcel_weights[v_i]);
        v_i := (v_i + 1);
      end;
      v_digest := v_mix(v_digest, v_prev);
      v_digest := v_mix(v_digest, v_weight);
      v_depot := (v_depot + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
