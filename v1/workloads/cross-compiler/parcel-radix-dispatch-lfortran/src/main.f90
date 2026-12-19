program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Stable radix ordering and parcel weight reconciliation across 24 distribution centers.

  integer function benchmark() result(result_value)
    integer :: parcel_keys(0:2047)
    integer :: parcel_weights(0:2047)
    integer :: sorted_keys(0:2047)
    integer :: sorted_weights(0:2047)
    integer :: buckets(0:31)
    integer :: digest, depot, i, destination, service, radix, bucket, offset, count, weight, prev, key
    digest = 17
    depot = 0
    do while (depot < 24)
      i = 0
      do while (i < 2048)
        destination = mod((((i * i) + (depot * 13)) + ((i / 19) * 17)), 113)
        service = mod((((i * 13) + (depot * 7)) + (i / 37)), 6)
        parcel_keys(i) = ((128 * service) + destination)
        parcel_weights(i) = (mod((((i * 31) + ((i / 13) * 17)) + (depot * 13)), 983) + 17)
        i = (i + 1)
      end do
      radix = 1
      do while (radix <= 32)
        bucket = 0
        do while (bucket < 32)
          buckets(bucket) = 0
          bucket = (bucket + 1)
        end do
        i = 0
        do while (i < 2048)
          bucket = mod((parcel_keys(i) / radix), 32)
          buckets(bucket) = (buckets(bucket) + 1)
          i = (i + 1)
        end do
        bucket = 0
        offset = 0
        do while (bucket < 32)
          count = buckets(bucket)
          buckets(bucket) = offset
          offset = (offset + count)
          bucket = (bucket + 1)
        end do
        i = 0
        do while (i < 2048)
          bucket = mod((parcel_keys(i) / radix), 32)
          offset = buckets(bucket)
          sorted_keys(offset) = parcel_keys(i)
          sorted_weights(offset) = parcel_weights(i)
          buckets(bucket) = (offset + 1)
          i = (i + 1)
        end do
        i = 0
        do while (i < 2048)
          parcel_keys(i) = sorted_keys(i)
          parcel_weights(i) = sorted_weights(i)
          i = (i + 1)
        end do
        radix = (radix * 32)
      end do
      weight = 0
      prev = parcel_keys(0)
      i = 0
      do while (i < 2048)
        key = parcel_keys(i)
        if (key /= prev) then
          digest = mix(digest, prev)
          digest = mix(digest, weight)
          weight = 0
          prev = key
        end if
        weight = (weight + parcel_weights(i))
        digest = mix(digest, parcel_weights(i))
        i = (i + 1)
      end do
      digest = mix(digest, prev)
      digest = mix(digest, weight)
      depot = (depot + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
