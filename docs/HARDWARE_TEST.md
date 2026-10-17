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
- [ ] Plug the PCAN-USB in with the app closed: Android offers to open the app
      (intent filter). Accept with "always" and check the device shows "Permission granted".
- [ ] Plug in with the app open: the device appears without pulling to refresh.
- [ ] Tap the device, deny permission: snack bar "USB permission denied", no crash. Tap again
      and grant.
- [ ] Unplug while the permission dialog is open: no crash, dialog result ignored.

## 2. Bench (two nodes)
- [ ] Connect at 500k, listen-only off. Monitor shows frames from the second node with
      increasing hardware timestamps (no jumps backwards after 3 s or after idle periods).
- [ ] Send `123#1122334455667788`: it appears on the second node; Monitor shows it as TX.
- [ ] Periodic 10 ms for 60 s: Statistics shows about 100 TX frames/s, the second node
      receives about 6000 frames, Dropped stays 0.
- [ ] Each bitrate 125k, 250k, 500k, 1M works against the second node at the same rate.
- [ ] Disconnect the second node while sending: state goes Warning → Passive, TEC rises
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
- [ ] Unplug the adapter while receiving (auto-reconnect off): state Offline with reason
      "device detached", no crash, Send shows not connected, reconnecting works.
- [ ] Unplug while a periodic task runs: the task stops, no crash.
- [ ] Auto-reconnect on: unplug, state Connecting ("waiting for the adapter"), plug back in.
      If Android asks for permission, grant it; the bus becomes Active again with the same
      bitrate and the periodic task resumes.
- [ ] Unplug a different USB device (for example a USB stick on a hub) while the bus runs:
      the bus is not affected.
- [ ] Close and reopen the app quickly 5 times with the adapter connected: no "already open"
      errors after the app restarts.

## 5. Background logging
- [ ] Logs → Start background logging (notification permission requested on Android 13+).
      A notification "Logging PEAK PCAN-USB, N frames logged" appears with a Stop action.
- [ ] Turn the screen off for 10 minutes with traffic on the bus. Turn on: frame count kept
      increasing; the log file has no gaps (timestamps continuous).
- [ ] Swipe the app away from recents: logging continues (notification stays).
- [ ] Stop from the notification: notification disappears, file listed in Logs, share works.
- [ ] Unplug the adapter while logging: logging stops, file is complete up to the unplug.
- [ ] Open the shared `.log` in `canplayer` / `cantools` / a text editor: valid candump -L.

## 6. Replay
- [ ] Replay a recorded log onto the bench (second node receives the frames with similar
      timing). Do not replay onto a vehicle.

Report: phone, Android version, PCAN-USB firmware revision, results per item, and the
Statistics numbers from the load test.
