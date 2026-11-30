# Releasing Loopdesk

## Before making the repository public

- [ ] **Name.** Another GitHub project, `LoopDesk-LiveVideoWallpaper`, is also a live video wallpaper app. Decide whether to keep "Loopdesk" or rename (app name, bundle IDs `local.loopdesk` / `local.loopdesk.saver`, screen saver name, README).
- [ ] **Bundle IDs.** Switch `local.loopdesk` to a reverse-DNS ID you control (for example `io.github.<user>.loopdesk`) in `build-app.sh` and `Settings.swift`'s comment. Existing users' settings live under the old ID.
- [ ] **Screenshots.** Add a screenshot of the main window to the README.
- [ ] **Signing (optional).** Without an Apple Developer ID, users must right-click → Open on first launch (the README explains this). With one: sign the app and saver with `codesign --options runtime --sign "Developer ID Application: …"`, then `xcrun notarytool submit build/Loopdesk-<version>.zip --wait` and `xcrun stapler staple build/Loopdesk.app`.

## Each release

1. Bump `VERSION` in `build-app.sh`.
2. `scripts/make-test-clips.sh` and run the self-test (all checks must pass):
   `build/Loopdesk.app/Contents/MacOS/Loopdesk --selftest test-media/selftest`
3. `./build-app.sh --release` → `build/Loopdesk-<version>.zip` and `.dmg`, each with a `.sha256`.
4. Create a GitHub release tagged `v<version>`, attach the zip and the dmg, and paste both SHA-256s into the notes.
