# Hardware test checklist: PEAK PCAN-USB

Phone with USB host (OTG), USB OTG adapter or cable, PEAK PCAN-USB (DB9), example app
(`cd example && flutter run --release`). Record the phone model, Android version and the
PCAN-USB firmware revision with each run (`bcdDevice` in `lsusb -v` on a PC, or PEAK's
PCAN-View). Listen-only needs firmware revision 4 or later. 

## Wiring

A CAN frame is only acknowledged when a second node is on the bus. One adapter alone sees
its own frames fail (error-passive), which is expected.

- Bench: two nodes, CAN_H to CAN_H, CAN_L to CAN_L, GND to GND, **120 ohm termination at
  both ends** (about 60 ohm measured between CAN_H and CAN_L with power off).
- PEAK DB9 pinout: **pin 7 CAN_H, pin 2 CAN_L, pin 3 GND**. Leave the other pins
  unconnected (some carry an optional supply depending on the adapter's jumpers).
- OBD-II connector: **pin 6 CAN_H, pin 14 CAN_L, pin 4 chassis GND, pin 5 signal GND**,
  pin 16 battery +12 V (do not connect to the DB9).
- OBD-II to DB9 cable: 6 → 7, 14 → 2, 5 (and/or 4) → 3. Check with a multimeter before
  plugging in. Vehicles already terminate the bus; do not add a terminator.

## 1. Detection and permission
- [x] Plug the PCAN-USB in with the app closed: Android offers to open the app
      (intent filter). Accept with "always" and check the device shows "Permission granted".
- [x] Plug in with the app open: the device appears without pulling to refresh.
- [x] Tap the device, deny permission: snack bar "USB permission denied", no crash. Tap again
      and grant.
- [x] Unplug while the permission dialog is open: no crash, dialog result ignored.

## 2. Bench (two nodes)
- [x] Connect at 500k, listen-only off. (Run at 250k: the bench node is fixed at 250k.) Monitor shows frames from the second node with
      increasing hardware timestamps (no jumps backwards after 3 s or after idle periods).
- [x] Send `123#1122334455667788`: it appears on the second node; Monitor shows it as TX.
- [x] Periodic 10 ms for 60 s: Statistics shows about 100 TX frames/s, the second node
      receives about 6000 frames, Dropped stays 0.
- [ ] Each bitrate 125k, 250k, 500k, 1M works against the second node at the same rate.
- [x] Disconnect the second node while sending: state goes Warning → Passive, TEC rises
      above 128 (Statistics), error frames appear in red. Reconnect: back to Active,
      counters fall.
- [ ] Short CAN_H to CAN_L briefly while sending: Bus-off is reported. (Use a bench setup only.)
- [ ] Listen-only: connect with listen-only on, second node sending. Frames are received;
      the second node reports no ACK from the phone (if it was the only other node).
      Send is disabled in the app.
- [ ] Load test: second node at maximum rate at 500k / 1M (> 4000 frames/s) for 2 min.
      Statistics: frames/s plausible, bus load plausible, Dropped 0 or small; UI stays
      responsive. Note the numbers.

## 3. Vehicle (OBD-II to DB9 cable)
- [ ] Ignition on, connect at 500k **listen-only**. Most vehicles show traffic; some
      gatewayed vehicles show nothing. No error frames means the bitrate is right.
- [ ] OBD-II → Auto-detect: result (bitrate, 11/29-bit, ECU count) matches the vehicle.
- [ ] Live dashboard: RPM, speed, coolant, load, throttle, module voltage update; values
      plausible (engine running).
- [ ] Read VIN: 17 characters, matches the vehicle.
- [ ] Read DTCs: matches a scan tool if available.
- [ ] Only if acceptable on this vehicle: Clear DTCs shows the warning dialog and clears.
- [ ] DBC: load a DBC that matches the vehicle (if you have one) and check a few signals.

## 4. Disconnects
- [x] Unplug the adapter while receiving (auto-reconnect off): state Offline with reason
      "device detached", no crash, Send shows not connected, reconnecting works.
- [x] Unplug while a periodic task runs: the task stops, no crash.
- [x] Auto-reconnect on: unplug, state Connecting ("waiting for the adapter"), plug back in.
      If Android asks for permission, grant it; the bus becomes Active again with the same
      bitrate and the periodic task resumes.
- [ ] Unplug a different USB device (for example a USB stick on a hub) while the bus runs:
      the bus is not affected.
- [x] Close and reopen the app quickly 5 times with the adapter connected: no "already open"
      errors after the app restarts.

## 5. Background logging
- [x] Logs → Start background logging (notification permission requested on Android 13+).
      A notification "Logging PEAK PCAN-USB, N frames logged" appears with a Stop action.
- [x] Turn the screen off for 10 minutes with traffic on the bus. Turn on: frame count kept
      increasing; the log file has no gaps (timestamps continuous).
- [x] Swipe the app away from recents: logging continues (notification stays).
- [x] Stop from the notification: notification disappears, file listed in Logs, share works.
- [x] Unplug the adapter while logging: logging stops, file is complete up to the unplug.
- [x] Open the shared `.log` in `canplayer` / `cantools` / a text editor: valid candump -L.

## 6. Replay
- [x] Replay a recorded log onto the bench (second node receives the frames with similar
      timing). Do not replay onto a vehicle.

Report: phone, Android version, PCAN-USB firmware revision, results per item, and the
Statistics numbers from the load test.

## Results

### Run 1: 2026-10-17, bench

- Phone: Samsung Galaxy A53 (SM-A536E), Android 16. App: example release build.
- Adapter: PEAK PCAN-USB 0C72:000C, firmware `VER2:02.8.01`, dated 06.05.2004 (USB
  product string).
- Bus: 250 kbit/s, two nodes (PCAN-USB and a CAN logger), extended ID `1FFFFFE0` for the
  logger's request/response traffic, `123` for periodic tests.

Passed: 19 of 31 items (sections 1, 5 and 6 complete; section 2 and 4 except the items
below). Measured: periodic 10 ms for 60 s gave 100 frames/s, about
6000 TX frames, Dropped 0, TEC/REC 0/0. Hardware timestamps of back-to-back frames were
0.6-1 ms apart, matching 29-bit 8-byte frames at 250k. A 12-minute background log at
100 ms (screen off for 10 min) was 274.1 KB with continuous timestamps.

Open (need other hardware or a vehicle):
- Section 2: other bitrates (bench node fixed at 250k), listen-only (needs a node that
  transmits by itself), load test (needs a node that can flood the bus), bus-off short
  (optional).
- Section 3: all vehicle items.
- Section 4: unplugging a different device on a USB hub.

Fixed during this run:
- Release builds hung on the splash screen: shared_preferences_android 2.5.0 loses its
  JNI classes under R8. Keep rules in `example/android/app/proguard-rules.pro`.
- Monitor log rows clipped data bytes of 29-bit 8-byte frames.
- Empty background logs and empty in-app recordings were kept; they are now removed, and
  the Logs list no longer fails when a file disappears during refresh.
- Auto-reconnect stayed in Connecting after replug when "always open" was set: Android
  grants permission after the attach broadcast without a broadcast of its own. The
  plugin now re-checks permission after an attach (`AttachPermissionWatcher`).

Observed, not reproduced: during the close/reopen test the adapter dropped off USB and
re-enumerated five times (back after about 0.3 s, new device number; the kernel removed
it before the app closed its connection). Idle for 6 minutes, five in-app reconnects,
five app restarts and five immediate close/reopen cycles did not repeat it. Watch for it
in later runs.
