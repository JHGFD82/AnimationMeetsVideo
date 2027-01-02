# Agent Instructions

Guidance for AI coding agents (Claude Code, Copilot, etc.) working in this repository.

## Git commit messages: Google style

Follow Google's change-description conventions for every commit.

- **Subject line**: a short, imperative summary of what the change does, written
  as a complete sentence fragment. Capitalize the first word, no trailing
  period, aim for 50 characters or fewer (hard limit 72).
  Good: `Fix clip ordering when building the composition`.
  Bad: `fixed stuff`, `Fixes bug.`, `Update EditorView.swift`.
- **No type prefixes**: do not use Conventional Commits tags such as `feat:` or
  `fix:`. A short area prefix is fine when it adds clarity, for example
  `Exporter: Skip empty tracks`.
- **Blank line** after the subject, then a **body** wrapped at 72 columns.
- **Body explains why**, not just what: the problem, the reason for this
  approach, and any trade-offs or limitations. The diff already shows what
  changed. Leave the body out only for truly trivial changes.
- One logical change per commit. Do not mix unrelated fixes.
- Reference bugs or issues in a footer (`Bug: #123`) when applicable.
- Use real newlines in the message (pass it through a HEREDOC); never write a
  literal `\n`.
- Do not skip hooks or amend published commits.

## Project notes

- One target, `Sources/AnimationMeetsVideo`, grouped by folder for
  organization only; preference keys live in `App/Preferences.swift`.
  Put new UI code in the folder of the area that uses it, one main view per
  file; keep non-UI logic out of `UI/`.
- Tests in `Tests/AnimationMeetsVideoTests` mirror the source folders, with
  shared fixtures and harnesses in `Support/`.
- A designer (Motion, Keyframe, Mask, Text, Shape, Waveform, Color,
  Transition, Beat Match) is a `DraftCard` over the editor with a session of its own (`DraftUndo`, Done
  as one step, Cancel putting it back). It opens on the clip and timeline named at the
  click. Never look those up in a closure set in `onAppear`: a window
  appears with an empty project and the real one comes after
  (`EditorView.liveProject`). Test a new one from its menu item, in a
  project set after the window shows (`MaskDesignerMenuTests`).
  The Pattern Designer is a mode of the window instead (`WindowMode`):
  its card is where the timeline is, and the other panels go on working.
  It locks its pattern to its window (`ProjectState.TimelineLock`), so
  write the project through the window's binding or `liveProject`, never
  `projectState.value`, which is no window's and is refused.
- To look at a UI change without launching the app, run
  `SNAPSHOT_DIR=<folder> swift test --filter UISnapshots`. It renders
  the views in `Tests/AnimationMeetsVideoTests/UI/UISnapshots.swift` to
  PNGs in that folder, and is skipped when the variable isn't set. Add a
  case there for a view you change that has none.
- To check clicks, drags and keys on a view with real events, run
  `UI_EVENTS=1 swift test --filter <suite>` (for example
  `ClipBlockInteractionTests`). Those suites use `EventHarness` in
  `Tests/AnimationMeetsVideoTests/Support/`, which opens a key window
  and so takes the focus; they are skipped when the variable isn't set.
  A new suite of them is declared inside `EventSuites`
  (`extension EventSuites { @Suite(…) struct … }`) and takes
  `.eventsOneAtATime` beside `.serialized`, so its tests don't run
  alongside another suite's and fight over the key window; the trait
  fails a test declared outside, whose turn would otherwise be waited
  for in one of the run's parallel places and could hold up the whole
  run (`docs/code-review-notes.md`, F4). With it, `UI_EVENTS=1 swift
  test` runs them all at once.
- To trust a run's result, run it through `scripts/run-tests.sh` (the
  same arguments as `swift test`; none runs the suite as CI does). It
  passes the run only on Swift Testing's own summary, with
  `MIN_TESTS` tests at least and every suite in `REQUIRED_SUITES`
  having run, rather than on the exit status, which once said 0 for a
  run that ended early; a run with no test finishing for
  `STALL_SECONDS`, or, before the first has, nothing written for
  `FIRST_STALL_SECONDS`, is sampled and stopped (`RUNNER_HANG=1` runs
  `RunnerHangProbe`, a test that never ends, to try it). It keeps the
  Mac awake (`caffeinate`), and a run the Mac slept through anyway
  that didn't pass is started again, up to `SLEEP_RESTARTS` (3) times.
  Logs go to `build/test-logs`.
  The pre-commit hook runs the build and the suite through it within
  its own deadline (`AMV_COMMIT_DEADLINE`, 540 s, well under the
  hook's 1800 s `timeout`, past which a hook's silence lets the commit
  through), keeps the Mac awake meanwhile, passes a commit only on the runner's `PASS` in
  `AMV_VERDICT_FILE` (F150), and refuses new
  `Task.sleep` lines in tests (wait on a condition with `waitUntil`, or
  mark a wait that is meant to be real time `// real time: <why>`) and
  any test posting to the app's event queue, which ends the test
  process with status 0 (F2), and any new test read of samples
  (`copyNextSampleBuffer`) on Swift's cooperative pool: read inside
  `try await OffPool.run { … }` (`Support/OffPool.swift`), since reads
  filling the pool stall every read in the process for good (F159,
  F160), or mark one meant to be there `// on the pool: <why>`.
  It refuses compressed footage in new test lines too (`.h264`,
  `.hevc`, `codecName: "H.264"`): timelines are edited, rendered and
  exported from ProRes copies, so tests of that write ProRes, as
  `writeMovie`, `ReviewFixtures.writeMovie` and `DrawingFixture.addClip`
  do. Use `writeCompressedMovie` or `addClip(compressed: true)` only for
  what meets a file as imported (analysis, thumbnails, the browser,
  making the copies, a picture before its copy is made), or mark the
  line `// compressed: <why>`. A wrong frame in a test reading H.264 is
  not evidence of one in an edit or export (F237).
  `POOL_HOLD=1 swift test --filter OffPoolTests`, run alone, checks
  the helper with all but one of the pool's threads held.
- How long a loop's turn stands still, by each way of turning, is measured
  by `LOOP_GAP_PROBE=1` for `LoopGapProbe`, run alone; run it after a
  change to `LoopTurner`.
- Which source frame each timeline frame shows is checked by
  `FRAME_IDENTITY=1 swift test --filter FrameIdentityTests`, run alone
  (over 5 minutes; through `scripts/run-tests.sh`, with
  `STALL_SECONDS=600`, since most of it is one test): beside the whole
  suite its composition reads have
  stalled (`docs/code-review-notes.md`, F138). CI runs it alone after
  the suite; run it yourself after a change to how clips are placed,
  retimed or read, since the pre-commit hook's whole-suite run skips it.
- Edits read from a file and from its ProRes copies are compared frame by
  frame by `CopiesAgainstFilesTests`, in every run for the export; after a
  change to how pieces are laid on tracks, run it alone with
  `COPIES_IN_VIEWER=1` for the viewer too (about 3 minutes).
- The audio taps' probes run alone, each gated (F131 and F141 in
  `docs/code-review-notes.md`): `PLAYER_SWAP_STRESS=<swaps>` for
  `TappedItemSwapStress`, `TAP_FAULTS=1` for `TapFaultExportTests`,
  `TAP_TIMING=1` for `TapTimingProbe` (build it with `-c release
  -Xswiftc -enable-testing` to measure as shipped), and
  `TAP_OVERRUN_MS=<ms>` for `TapOverrunRepro`, the reproduction
  without the app (with `TAP_OVERRUN_AT=after`, `TAP_OVERRUN_TRACKS`,
  `TAP_OVERRUN_READERS`). `AudioTapFaults` holds the taps process-wide,
  and a hold with two tapped tracks crashes the test process, so never
  run these beside other suites. A whole run prints "AudioTapCounts at
  exit" (`TapCountsAtExit`): with the gated suites skipped, its leaked,
  rejected and silenced counts should all be 0.
  Where reads
  of sped-up sound stall (F145) is mapped one case a process by
  `STALL_PROBE=1` for `RetimedRangeStallProbe`.
  How often an export's sound read stalls where sound ends with the
  timeline (F249) is counted by `EXPORT_SOUND_STALL=<reads>` for
  `ExportSoundStallProbe`, run alone.
  What reads give past the end of a timeline ending in sped-up sound
  (F204) is counted by `NESTED_END=<reads>` for `NestedSoundEndProbe`.
  A test reading a mix must leave out what is past the composition's end.
  Exports mix without taps (`TapFreeMix`, F131); `TAP_FREE_MIX=1` for
  `TapFreeMixProbe` compares that with the taps' mix that playback
  hears, and writes `build/test-logs/tap-free-mix.tsv`; time it with
  `-c release -Xswiftc -enable-testing`.
- What AVFoundation decodes, and hands a compositor, for a frame read in
  order and alone, is printed by `DECODER_PROBE=1` for `SourceFrameProbe`
  and `DecoderProbe`, run alone; run the first after a macOS update that
  changes footage's colors (F235).
- Whether whole builds now and then show frames beside their own (F237) is
  tried by `FRAME_SHIFT=<seconds>` for `FrameShiftProbe`, run alone
  through `scripts/run-tests.sh`, with `STALL_SECONDS` longer than that;
  `FRAME_SHIFT_WORKERS` (6) is how many build side by side.
- Work stopped partway (renders by edits, the viewer's reads and seeks by
  scrubbing, exports by Stop) is tried at random moments, with nothing
  stood in for, by `CANCEL_STRESS=<rounds>` for `CancellationStress`
  (150 take about 8 minutes; `CANCEL_SEED` gives other moments); run it
  alone, after a change to `PlaybackModel`'s seeks and swaps,
  `ViewerPipeline`, `ScrubCache`, `RenderScheduler` or the exporters'
  cleaning up.
- How exports end on a full disk, a folder without permission, a disk
  detached partway and a stop is tried by `EXPORT_FAULTS=1 swift test
  --filter ExportFaultProbe`, run alone: it makes and attaches small
  disk images (hidden from the Finder) and detaches one by force.
- Performance is measured in release builds, against an older commit
  built on the same Mac: `DENSE_BENCHMARK=1` and `AMV_PROJECT=<package>`
  for `DenseProjectBenchmark` (opening, saving, undo, exports),
  `UI_BENCHMARK=all` for `UIResponsivenessBenchmark`, which takes the
  focus; its `episode` scenarios are 1,200 clips over 24 minutes.
  Run its `episode-sound` scenarios (waveforms) one a process: each holds
  some 2,450 threads that stay for the next (F223).
  `PAGE_TURN=1` for `PageTurnProbe` times how long the main thread is held
  as the timeline turns a page while an episode plays (about a minute;
  takes the focus).
  `UI_EVENTS=1 PANEL_TURN=1` for `PanelTurnProbe` times a click on the
  browser's tabs, with their turn and without, and the turn's pictures, in
  the project at `AMV_PROJECT` if set (half a minute; takes the focus).
  `INTERFACE_SCALE=all` for `InterfaceScaleBenchmark` times the keyframe
  graph, the browser's filmstrips and waveforms at an episode's size, and
  takes the focus too. `INTERFACE_SCALE_PACE=8` starts steps at least 8 ms
  apart, as a screen would, so a canvas isn't outrun.
  `MASK_GROWTH=1 UI_EVENTS=1` for `MaskDesignerGrowthProbe` draws 24 masks
  (`MASKS`) in the Mask Designer and times each one's clicks, whose cost
  shouldn't grow with them, with the memory held (under a minute; takes
  the focus). Run it after a change to the designer's list of parts.
  `PLAYBACK_BENCHMARK=all` for `PlaybackBenchmark` times exact frames,
  fast drags and playing heavy stacks at Auto as they reach the viewer;
  it needs the display awake (`caffeinate -d -u -t 5`).
  `OPENING_BENCHMARK=<case>` for `OpeningBenchmark` times opening a
  project to its first picture, one case a process, awake and taking the
  focus. `EPISODE_BENCHMARK=<video>` for `EpisodeBenchmark` times all that
  is worked out about a 24-minute episode on import, with the peak memory,
  and checks the cuts and beats found; `scripts/make-episode.py <folder>`
  makes the episode (about 11 minutes and 1.3 GB; needs ffmpeg and numpy).
  `LONG_SESSION=<rounds>` for `LongSessionProbe` edits, scrubs and plays
  a project for about 9 s a round, saying what memory and the cache
  folders hold as it goes, and after a memory warning and closing.
  `BACKGROUND_YIELD=all` for `BackgroundYieldProbe` opens a long take
  in the editor and says how soon its viewer copy is made alone and
  when played on and off, how playback fares beside a Subject Mask
  being made, and how soon edits show beside a copy.
  `LIMITS_PROBE=1` for `LimitsProbe` tries deep stacks at large
  frames (with `LIMITS_CASE=8192x4320,1,longShadow+lightRays`, filtered
  to `LimitsProbe/oneCase`, one frame's peak memory),
  `LOAD_LIMITS=<case>` for `LoadLimitsProbe` opens and builds larger and
  larger projects (the cases are in its comment), and
  `CACHE_SPACE=1` for `CacheSpaceProbe` a disk filling up; run each
  alone.
- After a change to `Rendering/Patterns` or `Model/Patterns`, run
  `PATTERN_BUDGET=1 swift test -c release -Xswiftc -enable-testing
  --filter PatternBudget`, alone: a frame of 1,000 instances has a budget
  on an M4 Pro (`docs/pattern-designer.md`, "What step 7 measured").
  `PatternSeamTests` runs with the suite; before a release, run it on each
  kind of Mac on the list there.
- After a change to `Analysis/SubjectMask`, score it on real shots:
  `SUBJECT_MASK_BENCH=<folder> swift test -c release -Xswiftc
  -enable-testing --filter SubjectMaskBenchmark` (the folder's layout is
  in the suite's comment; the footage isn't in the repository).
- After a change to `Export/VocalRemover.swift`, or on a new macOS, score
  it on songs whose vocals are known: `VOCALS_BENCH=<folder> swift test -c
  release -Xswiftc -enable-testing --filter VocalRemovalBenchmark` (the
  suite's comment says where free ones are; on CI, give the zip's address
  in `variables`).
  `--filter SungRangesBenchmark`, with the same folder, scores where songs
  are found sung (`Analysis/SungRanges.swift`).
- After a change to `Analysis/InkTrace`, score it on real frames:
  `INK_TRACE_BENCH=<folder> swift test -c release -Xswiftc
  -enable-testing --filter InkTraceBenchmark` (the folder's layout is in
  the suite's comment; a debug build takes minutes a frame).
- After a change to `Analysis/CreditsMatcher.swift`, try it on a real
  season: `CREDITS_BENCH=<folder> CREDITS_MARKS=S02E01,12.2,45 swift test
  --filter CreditsMatchBenchmark` lists where each episode has the stretch
  marked (an episode, and seconds from and to; several separated by
  semicolons). The first run reads every episode, best with `-c release
  -Xswiftc -enable-testing`; `build/credits-bench` keeps what it read.
- Mouse events over the app's windows while another app is active are
  taken before any view hears them (`InactiveMouse`, installed at launch,
  so not in tests). Don't add a local monitor by hand: a view that listens
  in its window is an `EventMonitorView` (`UI/Components/`), which keeps
  the rules for typing, draft cards and claimed keys, and an object is
  given an `EventMonitor`. Both hear the pointer (`pointerEvents`,
  `.pointer`) without those events: the system may call a monitor before
  `InactiveMouse`'s own. A view that reads the pointer some other
  way (`NSEvent.mouseLocation`, a timer) checks `NSApp.isActive` itself.
- Menus follow `docs/menu-bar.md`: a key without Command is shown with
  `menuKey`, never set as a shortcut or written in a title. After a change
  to them run `MENU_BAR=1 swift test --filter MenuBarProbe`, alone: it
  launches the built app, takes the focus, needs Accessibility allowed,
  and writes each menu to `build/test-logs`.
- New UI follows the rules in `docs/accessibility.md`: drawn or gesture-
  driven views need an accessibility element with actions, icon-only
  buttons need labels, and anything a drag does needs a keyboard path.
- Design docs live in `docs/` (start at `docs/README.md`). Each states whether
  it describes existing or planned behavior; keep them in sync with the code.
- CI (`.github/workflows/build.yml`) builds and tests on a macOS runner,
  but only when started by hand (`workflow_dispatch`); pushes and pull
  requests don't trigger it. Its `filter` input runs only the tests
  matching it. Its `variables` input sets the environment for them,
  as a probe needs, and `commit` tests another commit. When a change couldn't be built locally, say
  so rather than assuming CI will check it.
- `scripts/build-app.sh` wraps the executable into `AnimationMeetsVideo.app`
  with `Packaging/Info.plist`, which declares the `.amv` project type,
  the `.amveffect` effect package type and the `.amvbackup` project backup
  type; keep their type identifiers in sync with
  `ProjectStore.packageTypeIdentifier`,
  `EffectPackageStore.packageTypeIdentifier` and
  `ProjectBackups.typeIdentifier`. It also copies the resource
  bundle, which holds the effect packages that ship with the app.
- Python scripting (`docs/python-scripting.md`) lives in
  `Sources/AnimationMeetsVideo/Scripting/`, with its views in
  `UI/Scripting/` and the helper's own Python in
  `Resources/Python/amv_host/`. Suites that need a real interpreter
  (`PythonHelperTests`, `ConfinementTests`) run with
  `AMV_PYTHON=<python3> swift test --filter "PythonHelper|Confinement"`
  and are skipped without it; `--filter` matches suite names, not
  folders, so all of scripting is
  `--filter "Script|Python|Confinement|Expression|CodeApproval|ProjectBridge|BetweenFrames"`; the helper's Python tests also run alone with
  `python3 -B -m unittest discover -s Tests/AnimationMeetsVideoTests/Scripting/Python`.
  `scripts/build-app.sh` bundles the CPython that `scripts/fetch-python.sh`
  fetches by the release and SHA-256 committed in `scripts/python-pin`,
  and fails without it (`ALLOW_NO_PYTHON=1` builds one without, for
  development only); `scripts/fetch-python.sh --pin` looks up the latest
  release and rewrites the pin, to be committed on its own once the
  helper's suites pass on the bundled Python
  (`AMV_PYTHON=build/AnimationMeetsVideo.app/Contents/Resources/Python/bin/python3`).
  Run with no arguments it puts the pinned Python into the built app,
  always at `Contents/Resources/Python`.
- Building requires full Xcode (SwiftUI macro plugins are missing from the
  standalone Command Line Tools).
