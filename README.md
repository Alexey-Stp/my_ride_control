# my_ride_control

**VirtualCog Bridge**: an iPhone app that adds virtual shifting (gears 1–24) to training apps such as Wahoo SYSTM and MyWhoosh on a single-speed Zwift Cog setup, using a Zwift Click or Shimano Di2 as the shifter.

Status: built; on-device checks in progress (SPEC §7). Terms are defined in [GLOSSARY.md](GLOSSARY.md); the plan lives in the issue labelled `wayfinder:map`.

## Working on it

`scripts/dev.sh` runs the everyday commands; `scripts/dev.sh help` lists them. In VS Code the same commands are tasks (**Terminal › Run Task…**):

| Task | Does |
|---|---|
| **iPhone: Run** (Cmd+Shift+B) | Builds, installs and launches on the iPhone plugged into the Mac |
| iPhone: Copy logs | Copies the app's `ride-*.log` files into `device-logs/` (git-ignored) |
| Core: Tests | `swift test` with warnings as errors |
| Core: Tests on Linux (as CI) | The same tests in Docker on CI's older Swift |
| Check: Everything CI runs | Tests (and the Linux tests when Docker is running), SwiftLint, the guard scripts and the unsigned build |

The first run needs `Local.xcconfig` (copy `Local.xcconfig.example`) and the iPhone unlocked and trusting the Mac. With a free Apple ID the app stops opening after 7 days; run **iPhone: Run** again to re-sign it.
