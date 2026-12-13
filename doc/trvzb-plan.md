# SONOFF TRVZB: plan to full support

What remains before the TRVZB counts as fully supported and tested, in
the order it is worked through. Each step is ticked here when done, with
the date; what a step finds goes to `hardware.md` (what the valve does)
or `trvzb.md` (what is inside it). When all are done, `devices.md` says
"Yes" for the valve and this file is removed.

Rules for the steps on the valve: no step leaves the heating other than
it found it. A write of a setting's current value comes first; a write
of another value is followed by a write back, and both are checked by
reading. Steps that change how the room is heated meanwhile (the mode)
are done with the owner's word.

## 1. On the valve: writes that change nothing

- [x] (2026-12-13) Set the weekly schedule to the one it has (in `hardware.md`):
      Monday to Friday, then Saturday and Sunday. Expect success, the
      days sent back by the valve, and `skep schedule` showing them from
      libskep's state, also after skepd restarts.
- [x] (2026-12-13) Write each of Sonoff's settings to its current value: child lock,
      open window detection, frost protection, valve opening and closing
      degrees, temperature accuracy, smart temperature control,
      temperature sensor, temperature calibration.

## 2. On the valve: writes that are undone

- [x] (2026-12-13) Each setting above to another value, read back, then restored:
      child lock on/off, open window on/off, frost protection 8 then
      7 °C, opening degree 90 then 100 %, closing degree 90 then 100 %,
      accuracy -0.8 then -1 °C, calibration 0.5 then 0 °C.
- [x] (2026-12-13) One day of the schedule (the away days if it takes
      them, else Sunday) to another program, then restored. Sunday; the
      away days are acknowledged but not sent back.
- [x] (2026-12-13) The heating setpoint to 19.5 °C then 19 °C.

## 3. On the valve: with the owner's word

- [x] (2026-12-13) The modes: `auto`, `off`, back to `heat`; what `on` (On/Off
      cluster) reads in each.
- [x] (2026-12-13) The clock: in `auto`, a transition set a few minutes ahead changes
      the setpoint at that time, which shows the valve took skepd's time
      (and the 1970 epoch). The schedule restored after.
- [ ] Boost and timer modes: start one, see the setpoint and duration,
      stop it. Tried 2026-12-13: the three settings are written and read
      back, in either order, but no mode starts (`hardware.md`). Open:
      find what starts one, on firmware 1.4.4 or after an update.
- [x] (2026-12-13) External temperature sensor: switch to external, write a
      temperature, see the valve use it, switch back to internal.

## 4. Rough edges in skep

- [x] (2026-12-13) `skep schedule`: a day of a thermostat that cannot be asked, and
      that libskep never learnt, says so in words, not "refused, status
      0x81".
- [x] (2026-12-13) Readings that are yes or no (`heating`, `open_window`,
      `child_lock`, `smart_temperature_control`) are shown as `on` is.
- [x] (2026-12-13) `skep schedule` leaves out the transitions a thermostat repeats to
      fill its six.
- [ ] A set of the away days that the TRVZB acknowledges without sending
      it back is kept by libskep as learnt, though the valve likely
      ignored it: decide whether a model can say which days it has.
- [x] (2026-12-13) That a thermostat cannot be asked its schedule is
      known from its device entry, so that the first `schedule` does not
      ask in vain.

## 5. What skep lacks

- [x] (2026-12-13) Cluster 0xFC57: Amazon's, for its hubs; nothing of it
      is worth a reading (`hardware.md`).
- [x] (2026-12-13) Firmware updates (OTA Upgrade cluster, server
      side): `skep update`, designed in `design.md`, for any device
      with the cluster. The valve updated from 1.4.4 to 1.4.9 with it
      (`hardware.md`).
- [ ] After the update: the valve's readings, settings writes, modes
      and schedule set on 1.4.9, as steps 1 to 3 did on 1.4.4; and
      whether `frost_protection` reads right again once written.

## 6. Closing

- [x] (2026-12-13) `devices.md`: the TRVZB's Tested column, from what
      steps 1 to 3 showed.
- [x] (2026-12-13) `hardware.md`: what each step found.
- [ ] The state of the VM's skepd goes back to the host before the
      host's skepd takes the dongle (the frame counters moved).
