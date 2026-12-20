program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Tracks string envelope decay and sympathetically coupled dampers through repeated pedal changes.

  integer function benchmark() result(result_value)
    integer :: amplitude(0:87)
    integer :: target_amp(0:87)
    integer :: release_tick(0:87)
    integer :: digest, performance, note, tick, attack, pedal, level, envelope
    digest = 17
    performance = 0
    do while (performance < 45)
      note = 0
      do while (note < 88)
        amplitude(note) = 0
        release_tick(note) = 0
        note = (note + 1)
      end do
      tick = 0
      do while (tick < 240)
        attack = mod(((17 * tick) + (11 * performance)), 88)
        amplitude(attack) = (370 + mod(((19 * tick) + (17 * performance)), 600))
        release_tick(attack) = ((tick + 3) + mod(tick, 17))
        pedal = mod(((tick / 7) + performance), 5)
        note = 0
        do while (note < 88)
          level = amplitude(note)
          if (tick >= release_tick(note)) then
            level = ((level * (7 + pedal)) / 13)
          else
            level = ((level * 17) / 19)
          end if
          if ((note >= 12) .and. (pedal >= 3)) then
            level = (level + (amplitude((note - 12)) / 19))
          end if
          target_amp(note) = level
          note = (note + 1)
        end do
        note = 0
        envelope = 0
        do while (note < 88)
          amplitude(note) = target_amp(note)
          envelope = (envelope + (amplitude(note) * (1 + mod(note, 7))))
          note = (note + 1)
        end do
        if (mod(tick, 6) == 5) then
          digest = mix(digest, envelope)
        end if
        tick = (tick + 1)
      end do
      performance = (performance + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
