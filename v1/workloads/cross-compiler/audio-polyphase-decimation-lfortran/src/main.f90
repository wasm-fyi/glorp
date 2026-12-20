program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Decimates multi-channel recording segments with an integer polyphase FIR and a soft output limiter.

  integer function benchmark() result(result_value)
    integer :: signal_block(0:4127)
    integer :: filter_tap(0:31)
    integer :: digest, track, slot, distance, coefficient, i, phase, overtone, current, filtered, partial, sample, excess
    digest = 17
    track = 0
    do while (track < 30)
      slot = 0
      do while (slot < 32)
        distance = slot
        if (slot >= 16) then
          distance = (31 - slot)
        end if
        coefficient = (distance * (distance + 1))
        if ((mod(distance, 6) < 3) .and. (distance < 12)) then
          coefficient = (0 - coefficient)
        end if
        filter_tap(slot) = coefficient
        signal_block(slot) = 0
        slot = (slot + 1)
      end do
      i = 0
      do while (i < 4096)
        phase = mod((i * (31 + mod(track, 11))), 1024)
        if (phase >= 512) then
          phase = (1023 - phase)
        end if
        overtone = mod(((i * (47 + mod(track, 13))) + ((i / 79) * 17)), 576)
        if (overtone >= 288) then
          overtone = (575 - overtone)
        end if
        signal_block((i + 32)) = ((((phase - 256) * 31) + ((overtone - 144) * 13)) + mod(((i * 157) + (track * 13)), 89))
        i = (i + 1)
      end do
      current = 0
      do while (current < 4096)
        phase = 0
        filtered = 0
        do while (phase < 4)
          slot = phase
          partial = 0
          do while (slot < 32)
            partial = (partial + (filter_tap(slot) * signal_block(((current + 32) - slot))))
            slot = (slot + 4)
          end do
          filtered = (filtered + partial)
          phase = (phase + 1)
        end do
        sample = (filtered / 256)
        if (sample > 16000) then
          excess = (sample - 16000)
          sample = (16000 + (excess / 4))
        else if (sample < (-16000)) then
          excess = (sample + 16000)
          sample = ((-16000) + (excess / 4))
        end if
        digest = mix(digest, (sample + 65536))
        current = (current + 4)
      end do
      track = (track + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
