program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Tracks duplicate sensor sessions with three counting-filter projections and an exact active-window audit.

  integer function benchmark() result(result_value)
    integer :: recent(0:383)
    integer :: exact(0:4095)
    integer :: hashed(0:1023)
    integer :: digest, site, pos, packet, predicted, duplicate, false_positive, slot, previous_id, a, b, c, device_id
    digest = 17
    site = 0
    do while (site < 30)
      pos = 0
      do while (pos < 1024)
        hashed(pos) = 0
        pos = (pos + 1)
      end do
      pos = 0
      do while (pos < 4096)
        exact(pos) = 0
        pos = (pos + 1)
      end do
      packet = 0
      predicted = 0
      duplicate = 0
      false_positive = 0
      do while (packet < 8192)
        slot = mod(packet, 384)
        if (packet >= 384) then
          previous_id = recent(slot)
          a = mod((((previous_id * 73) + ((previous_id / 13) * 31)) + (site * 29)), 1024)
          b = mod((((previous_id * 19) + ((previous_id / 31) * 47)) + (site * 17)), 1024)
          c = mod((((previous_id * 47) + ((previous_id / 11) * 73)) + (site * 13)), 1024)
          hashed(a) = (hashed(a) - 1)
          hashed(b) = (hashed(b) - 1)
          hashed(c) = (hashed(c) - 1)
          exact(previous_id) = (exact(previous_id) - 1)
        end if
        device_id = mod((((packet * 193) + ((packet / 17) * 71)) + (site * 83)), 4096)
        if (mod(((packet * 71) + (site * 29)), 83) < 34) then
          device_id = mod((((packet * 53) + ((packet / 23) * 71)) + (site * 17)), 384)
        end if
        a = mod((((device_id * 73) + ((device_id / 13) * 31)) + (site * 29)), 1024)
        b = mod((((device_id * 19) + ((device_id / 31) * 47)) + (site * 17)), 1024)
        c = mod((((device_id * 47) + ((device_id / 11) * 73)) + (site * 13)), 1024)
        if ((hashed(a) > 0) .and. (hashed(b) > 0) .and. (hashed(c) > 0)) then
          predicted = (predicted + 1)
          if (exact(device_id) == 0) then
            false_positive = (false_positive + 1)
          end if
        end if
        if (exact(device_id) > 0) then
          duplicate = (duplicate + 1)
        end if
        hashed(a) = (hashed(a) + 1)
        hashed(b) = (hashed(b) + 1)
        hashed(c) = (hashed(c) + 1)
        exact(device_id) = (exact(device_id) + 1)
        recent(slot) = device_id
        if (mod(packet, 67) == 0) then
          digest = mix(digest, predicted)
          digest = mix(digest, duplicate)
          digest = mix(digest, false_positive)
        end if
        packet = (packet + 1)
      end do
      digest = mix(digest, predicted)
      digest = mix(digest, duplicate)
      digest = mix(digest, false_positive)
      site = (site + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
