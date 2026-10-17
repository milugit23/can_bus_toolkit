# Releasing can_bus_toolkit

Run every command from the repository root. Publishing to pub.dev is permanent: a
version can't be deleted or overwritten, only retracted within 7 days. Work through
the checklist before running the publish command.

## 1. Before the first release

- [ ] Hardware checklist done: [HARDWARE_TEST.md](HARDWARE_TEST.md) passes with a
      real PCAN-USB, at minimum the detection, bench, unplug and background
      logging sections.
- [ ] README adapter table: once the checklist passes, change the PCAN-USB status
      from "Primary target; hardware sign-off pending" to "Tested". Add the phone,
      Android version and PCAN-USB firmware revision you tested with.
- [ ] Demo GIF: record the example app, commit it as `docs/images/demo.gif`, and
      replace the HTML comment near the top of `README.md` with the image line it
      contains. The image uses an absolute raw.githubusercontent.com URL, so it
      renders on pub.dev, while `docs/` stays out of the published archive.
- [ ] The README links point to the `main` branch. Make sure `main` exists on GitHub
      before publishing (step 3).
- [ ] Remove the leftover placeholder files listed in the Phase 1 notes (`.gitkeep`
      files and `test/library_exports_test.dart`), if you haven't already.

## 2. Verify

```sh
flutter pub get
dart format --output=none --set-exit-if-changed .
flutter analyze
flutter test
(cd example && flutter analyze && flutter test && flutter build apk --debug)
(cd example/android && ./gradlew :can_bus_toolkit:testDebugUnitTest)
dart pub global activate pana
pana --no-warning .
dart pub publish --dry-run
```

Expected results:
- `pana` reports 160/160.
- The dry-run reports "Package has 0 warnings."
- The dry-run file list contains no `_reference/`, `docs/`, `CLAUDE.md`, `build/` or
  `.gradle/` entries.

The dry-run also warns if the git tree has uncommitted changes. Commit first.

## 3. Push the branches

The repository has no remote yet. Add it, then push `develop` and fast-forward
`main` to it:

```sh
git remote add origin https://github.com/Ahmadhussain0335/can_bus_toolkit.git
git push -u origin develop
git branch main develop        # first time only; later: merge develop into main via a PR
git push -u origin main
```

On GitHub, set `main` as the default branch (Settings > General). The pub.dev
repository link and the README links depend on it.

## 4. Publish

```sh
dart pub login                 # first time only, opens a browser
dart pub publish
```

Read the file list and the version (`0.1.0`) in the prompt before you type `y`.

## 5. Tag the release

Tag the exact commit that was published:

```sh
git tag -a v0.1.0 -m "can_bus_toolkit 0.1.0"
git push origin v0.1.0
```

Optional: create a GitHub release from the tag and paste the `0.1.0` section of
`CHANGELOG.md` into it.

## 6. After publishing

- Check https://pub.dev/packages/can_bus_toolkit: score, platforms (Android only),
  topics, and README rendering, including images and links.
- Optional: create a verified publisher (pub.dev > Create publisher, which needs a
  domain you own) and transfer the package to it.

## Later releases

1. Bump `version` in `pubspec.yaml` following semver. Before 1.0.0, a breaking change
   bumps the minor version (0.1.x to 0.2.0).
2. Add a section at the top of `CHANGELOG.md`.
3. Repeat steps 2, 4 and 5 with the new version and tag (`vX.Y.Z`).

Optional automation: pub.dev supports publishing from GitHub Actions with OIDC,
triggered by pushing a `v*` tag. See https://dart.dev/tools/pub/automated-publishing.
Enable it in the package admin page on pub.dev after the first manual publish.
