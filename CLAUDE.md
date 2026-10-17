# can_bus_toolkit

Single Flutter plugin package (pub.dev) giving Android apps a CAN bus toolkit over
USB OTG: transport, logging, statistics, OBD-II, UDS, ISO-TP, DBC decoding.
Repo: https://github.com/Ahmadhussain0335/can_bus_toolkit (MIT, Ahmad Hussain).
Protocol reference (read-only): `_reference/native-debugger`.

## Platform
- Android only, minSdk 24, targetSdk 36. No iOS code (no general USB host on iOS).
- Kotlin package `com.ahmadhussain.can_bus_toolkit`, org `com.ahmadhussain`.
- Ask before changing compileSdk/targetSdk/minSdk.

## Layout
- `lib/core.dart`, `usb.dart`, `obd.dart`, `dbc.dart`; `lib/can_bus_toolkit.dart` exports all.
- Implementation in `lib/src/{core,usb,obd,dbc}/`; tests mirror in `test/{core,usb,obd,dbc}/`.
- `lib/src/core`, `lib/src/obd`, `lib/src/dbc` must NOT import Flutter or `src/usb`.
  They depend only on `src/core`, so they work with any CanBus (incl. VirtualCanBus).
- Native code: `android/src/main/kotlin/com/ahmadhussain/can_bus_toolkit/`.
- Pigeon definitions: `pigeons/`. Example app: `example/`. Plans: `docs/`.

## Architecture
- The plugin has NO UI. All UI lives in `example/`.
- Dart <-> Kotlin commands via Pigeon only. Streams (frames, device events, stats,
  bus state) via Pigeon EventChannel support if available, else plain EventChannels.
- RX frames go to Dart in batches (flush every 10 ms or 256 frames). Never one
  platform call per frame.
- Periodic sending, ID/mask filtering and statistics run in Kotlin.
- Native `CanAdapter` interface, one class per adapter. Protocol parsing lives in pure
  Kotlin codecs with no Android imports (`SlcanCodec`, `PcanUsbCodec`, `GsUsbCodec`).
- CDC-ACM implemented directly on `UsbDeviceConnection`. No usb-serial-for-android,
  no JitPack. Dependencies from Maven Central / Google Maven only.
- Kotlin coroutines + Flow. No LiveData, ViewModel or UI classes in the plugin.
- USB/GATT-style callbacks are not on the main thread; never assume it.
- Android 16 safe: explicit PendingIntent mutability, `RECEIVER_NOT_EXPORTED`,
  foreground service type `connectedDevice` + `FOREGROUND_SERVICE_CONNECTED_DEVICE`.
- Public Dart API never exposes generated Pigeon types.
- Port SLCAN / PCAN-USB behaviour from `_reference/`; do not invent protocol behaviour.
  Ask before assuming packet formats, opcodes or timing not found there.

## Safety
- Anything that changes vehicle/ECU state (OBD mode 04, UDS write DID, UDS clear DTC,
  session change, security access) requires explicit `allowWrites: true` and carries a
  dartdoc warning.
- Docs recommend listen-only mode when first connecting to a vehicle bus.
- No secrets in code or logs. Logged frames/VINs may be personal data (GDPR).

## Quality
- Every public member has dartdoc with a short example (`public_member_api_docs` on).
- core/obd/dbc: >90% line coverage. Kotlin codecs: full JUnit coverage incl. malformed
  input and frames split across USB reads.
- Status: PCAN-USB is primary, bench-tested at 250k (docs/HARDWARE_TEST.md); vehicle testing pending. SLCAN and gs_usb are EXPERIMENTAL.

## Commands
- `dart format .`
- `flutter analyze`
- `flutter test --coverage`
- Pigeon: `dart run pigeon --input pigeons/can_bus_toolkit_api.dart && dart format lib/src/usb/generated`
  (never edit `*.g.dart` / `*.g.kt` by hand)
- `cd example && flutter build apk --debug`
- `cd example/android && ./gradlew :can_bus_toolkit:testDebugUnitTest`
  (coverage: `:can_bus_toolkit:createDebugUnitTestCoverageReport`)
  (needs one example build or `flutter build apk --config-only` first)

## Workflow
- End of every phase: format, analyze, all Dart tests, Kotlin unit tests; fix
  everything; commit with a conventional commit message; then STOP for review.
- Never modify `_reference/`. Never run `dart pub publish` (dry-run is fine).
- Never delete files; list obsolete files and ask the maintainer.
- No Co-Authored-By trailers or generated-by footers in commits.
