# can_bus_toolkit example

Demo app for the `can_bus_toolkit` package. Every screen works with a USB adapter or
with the built-in **demo vehicle** (simulated ECUs and traffic, no hardware).

| Screen | What it shows |
|---|---|
| Devices | Attached adapters (refreshes on attach/detach), permission on tap, custom VID/PID, connect sheet (bitrate, listen-only, auto-reconnect), demo vehicle |
| Monitor | Live log (TX/RX/ERR colours, last 2000 frames, pause, ID filter) and trace view (latest frame per ID, changed bytes highlighted) |
| Send | ID + hex data, periodic sending, saved commands |
| Statistics | Frames/s, bus load, bus state, TEC/REC, totals, busiest IDs |
| Logs | Background logging (foreground service), in-app recording, share and replay candump files |
| OBD-II | Auto-detect, live PID dashboard, read/clear DTCs (with confirmation), VIN |
| DBC | Load a `.dbc` file (or the bundled demo DBC) and see decoded signals live |

The manifest declares the background logging service and permissions, and an
`USB_DEVICE_ATTACHED` intent filter with `res/xml/device_filter.xml` so the app opens when
a supported adapter is plugged in.

Hardware test steps: [`docs/HARDWARE_TEST.md`](../docs/HARDWARE_TEST.md).
