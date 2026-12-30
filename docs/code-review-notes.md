# Code review notes

Status: **review notes** for the first pass of
[code-review-plan.md](code-review-plan.md). Phases 1 to 3 have been
reviewed (phase 1 only in part), phases 4 to 6 are being reviewed, and
the plan's stabilization checkpoint is done: A, B and D (A's
last paths, F133's take at close and F73's backups off APFS, closed on
2026-11-29, F133 not yet tried on screen), and C is done, F4's hang
captured and fixed on 2026-12-01; the owner's decisions D3 to
D12 are recorded and built, but for release gates that wait for phase
12; phase 6 started as a recorded exception to the plan's order;
phase 7 started on 2026-12-01, once the checkpoint was done, and
phase 8 on 2026-12-12 and phase 9 on 2026-12-14; phases 10 to 12
haven't. Many findings
are still open: being reviewed is not being resolved. Where each phase
stands is under "Where each phase stands"; the ledger and the detail
after it hold the open findings, and those fixed, accepted or no longer
actionable are kept at the end, under "Closed findings: for reference".

A second review of this ledger (2026-11-28, from the document, not the
code) asked that *fixed* mean the original guarantee is met, that
budgets be safe in operation and that residuals be visible rather than
left in a finding's paragraph. Its points were checked against the code
before acting, under "From the second review of the ledger": F57's
budgets were per frame and are now per run and in bytes; residuals of
F6, F90, F91, F98, F99, F106, F107, F110 and F112 have their own IDs
(F113 to F121); F80 was a lost take, not a usability nit, and is fixed;
F60's two questions are kept apart; and F55's isolation is put to the
owner (D9).
Two of its readings didn't hold in the code: F106's mapping already
follows the clip's time map, ramps and holds included, and F107's
export already works on one copy of the project, but for the effect
approvals it reads as it draws (F120).

A third review of the ledger (2026-11-28, also from the document) found
its headline status ahead of its own evidence. Checked against the code:
checkpoint A was marked done with F35, F72's stems and F73 open, and is
now partial, with phase 6 allowed to start as a recorded exception
rather than because A is closed; F35 was severity 3, but its edit is
autosaved into a project the person isn't looking at, so it is 1; F67's
"two seconds before the move is noticed" covers imports, takes, analysis
and renders, which don't check for a move before they write, and a save
can be moved under between its check and its write (F123); F20's residual
pointed at F55, which is fixed and covered only confined expressions,
while scripts and the console share one process for the app's life
(F124, D10); *fixed* now means the finding's expected behavior holds,
not that its next action was done; F60's reads are a decision (D11),
not an accepted risk, until the owner accepts them; F119 separates
presentation from a fitted frame grid; and limits that each hold alone
are to be tried together (F125).

Checkpoint A's open paths were then taken up (2026-11-28, branch
`worktree-review-checkpoint-a`), each fix with a test shown to fail
without it: F72's stems now ask before replacing files of their names
and replace no others; F123's writes make no package where a moved one
was, and imports and takes follow the move first; and F127, found
measuring F73, deletes what a backup cut off left. F73 was measured
(`BackupCostBenchmark`) and put to the owner as D12, since what a
backup promises off APFS is theirs to decide.

## Reading this ledger

The fields follow the plan's "Recording findings":

- **Confidence**: *suspected* (a lead), *reported* (one reviewer read
  the code path and nobody has re-checked it), *code-verified* (read
  again and confirmed before acting), *reproduced* (a test, probe or run
  showed it).
- **Resolution**: *open*, *fixed*, *accepted risk* (with the reason and
  who accepted it), *not actionable* (with the owner's rule that makes it
  so), or *decision* (waiting on the owner). A finding no longer open
  moves, row and detail, to "Closed findings: for reference" at the end.
  A finding is
  *fixed* when its expected behavior holds, not when its next action is
  done: a next action can be narrower than what was expected. When part
  of it is left to another ID, the finding says which part is closed and
  each successor says which part of the expected behavior it carries.
  *Accepted risk* needs the owner's acceptance; until then it is a
  *decision*.
- **Fix · verification**: the fix commit, and its test: *fails without*
  (the test was run against the code without the fix and failed),
  *test* (a regression test, not run against the unfixed code), or *no
  test*. Every commit on this branch passed the full suite
  (`swift test`, gated suites excluded) in the project's pre-commit
  hook at that commit; gated suites (`UI_EVENTS`, `AMV_PYTHON`) are
  noted where they were run.
- **Gate**: *blocking* or *nonblocking* for a release, as proposed by
  this review; the owner decides.
- Severity is the plan's triage rank by impact (1 data safety and
  security, 2 crash or hang, 3 correctness, 4 performance, 5 usability,
  6 cosmetic), kept apart from the category.

The evidence is this pass's: the runs, probes and tests were made on the
branches `worktree-code-review-phase1` and, from phase 5,
`code-review-phase5`, on the Mac described under
"Phase 1 baseline", and the reviews' readings were by this pass's
reviewers. Nothing here has been checked by anyone outside it.

## Where each phase stands

| Phase | Coverage | What keeps it from complete | Open findings |
| --- | --- | --- | --- |
| 1. Scope and build baseline | Partial | The performance baseline is of the benchmarks' own timelines; the generated dense edit (checkpoint D) is yet to be benchmarked; composition reads stalled beside the whole suite (F138) | F139, F252 |
| 2. Architecture and maintainability | Complete | | F31, F32, F36–F47; its severity-1 findings are fixed, F35 (raised to 1 by the third review) included |
| 3. Security, privacy and dependencies | Complete | | F54, F59, F62, F125 (F53 accepted under D8; F57's budgets redone; F55 fixed under D9; F60 under D11 and F124 under D10, both fixed; F61 fixed) |
| Owner's decisions D3–D15 | Done but for release gates | D6's signing, notarization and signed-app confinement wait for phase 12; D7's footage for phases 7 and 8. D10 to D12 decided on 2026-11-29 and built, D13 decided and built on 2026-11-30, D14 (ProRes clip copies everywhere) decided and built on 2026-12-04, D15 (decoded copies of compressed sound) on 2026-12-12 | F121 |
| Stabilization checkpoint | Done | A to D done; C's F4 captured and fixed on 2026-12-01 (PR #65). A's F133 not yet tried on screen | |
| 4. Project model and persistence | Partial | Three reviews made and recorded; its severity-1 findings fixed, F73 by D12 | F69, F70, F86–F88, F122 |
| 5. Timeline, timing and music sync | Partial | Four reviews made and recorded, and the end-to-end sync export test built (`9207e570`); the beat tick and MIDI taps read, not tried on hardware; detection quality and beat timing judged on generated material, not episodes and songs (D7); the frame-identity check built (F119, run alone: F138) | F114–F116, F120, F163 (F117 and F118 closed: saved projects may change; F164 and F165 fixed) |
| 6. Concurrency and resource lifecycle | Partial, started as an exception | Started before its prerequisite was met, with checkpoint A then open for F73 and C for F4. Its evidence doesn't depend on them: it reads concurrency and lifetimes, which F73 doesn't touch, and ran event suites by filter while F4 was open. Done: the opt-out inventory, the compositor's requests, real-time audio read, stale results of the sound and thumbnail caches, event monitors and observers, Thread Sanitizer over the playback, rendering, analysis and export suites, what closing a project stops (analysis and renders, F132; a recording, asked about and kept, F133; a script run not, by design), and what valid offline reads hand the taps, against which the export's check is now set (F141, finding F145 to F147), and cancellation within a project, tried with real work stopped at random moments (`CancellationStress`: fast scrubbing with edits, finding F209 and F211 to F213; edits during renders and the renders pruned after them, and exports stopped and started again, both clean). Left: the Hangs instrument and the twenty-times open and close under Leaks (both need the running app), F131's crash, reproduced without the app, its sanitizer crashes matched to the held overlap and slow tap calls counted per export (`db1ab29b`), left to report to Apple and, for a tap-free export mix, to the owner's decision, F145's stall, fixed in the app (scrub reads drained where they end, or read on past the sound where they can't be, `c3c38b0d`) and left to report, and F147's, fixed in the app, with its report drafted (`build/f147-apple-report/`) and left to file with a `sudo spindump` | F129, F131, F149, F161 |
| 7. Rendering and effects | Partial, started 2026-12-01 | Checks taken in triage order, an export that differs from what was built first. Done: background renders in export (a stale, partial or reduced-size render can't be exported; a reused one is encoded twice, F152); the caches' keys and invalidation (all five hold; a test added for a replaced file; since 2026-12-13 renders neither the project nor the step one undo or redo goes back to are deleted, `RenderUse`, keeping more than needed when a plan is missing, never less, and nothing during an export); color (within one color space right; across two, F153, since fixed with F157: each clip converted to its timeline's colors); viewer against export (the viewer within its 8-bit decode; the export not always its compositor's picture, F154); precision (no banding added on the way to an export); preview quality (pixel-measured effects scale); geometry (rotation, letterboxing and odd sizes right; non-square pixels ignored, F155, since fixed; the viewer's handles on the drawn pixels, but a Half or Quarter picture letterboxed inside its box, F170, fixed); line art (no ringing; sharpening's halos small); the effect packages (all 77 load and compile and match their docs; 52 without a reference picture, for phase 11); effects that read other moments (Feedback, Slit-Scan and Flow Smear never drew in a real build: F156, fixed; a seek, a render and the export draw what playback does but for F157's color shift and F158's black tail, F158 since fixed: each copy ends with its clip). transitions (all 25 kinds draw the same after a seek, in renders and in exports, within the codec; F154 closed as the codec's loss, F157's cause found in the source's color tags); reads of video stalling together (F159, reproduced: only with the cooperative pool's every thread blocked, which the app's reads can't reach; the tests' could, F160, since fixed: every test reads off the pool); a real MKV whose open-GOP keyframes broke reads starting after them (F162, fixed: they are partial sync samples); graphics (shapes, paths, text and nested timelines as sharp scaled 400% as made that size, at Full, Half and in an export; SVG offered by the Import panel and unreadable, F167, fixed by importing SVG as shapes); compositing order (an adjustment reaching part of the way down took a lower adjustment whole, F168, fixed; an Opacity above a look applied after it, F169, fixed; anchors through pushed nested timelines and pass-through reach right; layers can now be hidden). Next: real footage by eye waits on the licensed projects (D7), with the moment effects' defaults and recipes, never seen until now | F152 |
| 8. Audio and export | Partial, started 2026-12-12 | Checks taken in triage order, data safety first. Done: destinations (an export over the project's media is refused, by path, which is what a finished export replaces; two exports to one place through a linked folder weren't told apart, F171, fixed; a mix and a stem of one name, F172, fixed; media files refused only once the job's turn came, and never another export's, F173, fixed; an earlier file of a replaced media item, F174, closed by making replacing final; the project package can't be picked for a movie or mix, and a save leaves files it doesn't know); stopping, a full disk, no permission and a disk taken away mid-export, tried on disk images (`ExportFaultProbe`): nothing ever left and stopping prompt, but no advice in the messages, F176, fixed; missing media and fonts found only after a movie's copies and mattes, F177, fixed; editing while an export runs (each job holds the project as asked for); the composition and each output reopened (blank stretches, an empty layer, every frame, rate, size, bt709 tags, sound and picture starting together and ending equal, by AVFoundation and ffprobe, `ExportOutputTests`; hidden layers, disabled clips, nested timelines, alignment offsets and tiling already had theirs); a 4444 export written opaque, now keeping transparency when asked (F178, fixed); the sound measured (5.1 mixed down by ITU-R BS.775, stems adding up to the mix within one 24-bit step, a mastered mix's true peak past full scale, now held at −1 dBTP, F179, fixed, `SoundOutputTests`). Left: recording, output devices, sample rates and mono. Real music by ear waits on D7 | F175, F180, F181 |
| 9. Performance and energy | Partial, started 2026-12-14 | Done on an M2 Max with macOS 27.2.1, plugged in: phase 1's benchmarks run beside the baseline's code on the same Mac; the dense edit's interface, opening, saving, undo, composition, exact frames, copies and exports (`DenseProjectBenchmark`); what caches do as the disk fills (F182); a first climb of limits together (`LimitsProbe`, F186, F125); scrubbing to the exact frame and playing heavy stacks at Auto (`PlaybackBenchmark`, F193–F195); opening to the first frame (`OpeningBenchmark`, F196–F198); analyzing a made 24-minute episode, as H.264 and 10-bit HEVC (`EpisodeBenchmark`, F199, F200); a long session in the editor, for what the caches and memory grow to (`LongSessionProbe`, F201); background work beside playback, for whether it gets done and stays out of the way, and editing beside it (`BackgroundYieldProbe`, F202); opening and building at the limits (`LoadLimitsProbe`, F125); the Timeline menu following playback (0.23 ms a check, left as it is: loose-ends.md). filmstrips, the keyframe graph and the timeline at an episode's size (`InterfaceScaleBenchmark`, the `episode` scenarios of `UIResponsivenessBenchmark`, F205–F208). waveforms at an episode's size, on the timeline, in the linked audio lane and in the browser (F222, F223), and the browser's grid of scenes (F207). Left: on battery and on the slowest supported Mac; Instruments (Time Profiler, Hangs, Allocations, Metal System Trace, Energy Log, File Activity) on the running app; analysis of a real episode; F125's estimate on a Mac with less memory | F125, F194, F218, F223 (F187 and F188 accepted; F189, F191, F193 and F195–F202, F204–F208 and F222 fixed; F181 changed) |
| 10 to 12 | Not started | The plan had them wait for checkpoints A to C, all done on 2026-12-01, so each can start. Phase 5 also started before A was closed, unrecorded until the third review | F113 |

## Stabilization checkpoint

From the plan's checkpoint, with the findings each part covers.

- **A. Data-loss paths. Done** (2026-11-29). Fixed: F25 (Beat Match
  Confirm), F26 (viewer handle drag), F27 (no lock without `flock`), F28
  (provenance), F29 (backups across a clock change), F51 (names made
  into paths), F52 (clips dropped at load), F71 (failed import), F74
  (folder marked before load), F79 (package replaced), F81 (undo past
  arrived analysis, reproduced first), F80 (a take left in the
  temporary folder); F67 (a moved package split in two); F72 (an export
  over a source, and stems over files of their names); F35 (a console
  line edited another open project with a Timeline window in front);
  F123 (writes in the moments after a move); F127 (backups cut off left
  hidden copies of the media); F133 (a take recording when its project
  closed or the app quit, found in phase 6; asked about and kept now,
  not yet tried on screen); F73 (backups off APFS copied all the media
  each time; made only on APFS now, as the owner decided, D12).
- **B. Untrusted input. Done.** Fixed: F48 and F49 (numbers, text
  runs), F50 (timeline cycles), F56 (non-finite samples), F57 (helper
  budgets: a payload only on an expression's result and only of its
  samples' size, frames not yet read held to 8 MiB for expressions and
  256 MiB for scripts, headers to 1 MiB and 64 MiB; first done per frame,
  redone after the second review), F58 (script rational times), F55
  (a helper process of its own for each expression run, D9). Defensive
  checks stay at the operations too (F16, F17, F23). Limits that each
  hold alone but are impractical together (F125) are phase 9's to
  measure.
- **C. Trust in the test harness. Done.**
  `scripts/run-tests.sh` (`c55c39b0`, `9bd1b800`, `4bc6cf20`) passes a
  run only on Swift Testing's summary, with `MIN_TESTS` and
  `REQUIRED_SUITES`, samples and stops only its own processes when no
  test finishes for `STALL_SECONDS`, and keeps logs; CI runs it. Tried:
  a run below `MIN_TESTS`, one whose required suite was skipped, and a
  stand-in hang beside a decoy test process (only the run's own was
  sampled and stopped). F4, the whole suite's hang under
  `UI_EVENTS`, was captured through it on 2026-12-01 and fixed
  (PR #65).
- **D. Representative fixtures. Done** (`683801be`). `ReviewFixtures`
  makes numbered long-GOP movies at five rates and a variable one, held
  drawings, flashes, fades, a gradient and outlines, click tracks on
  exact samples, and a 320-cut dense edit; `REVIEW_FIXTURES=<folder>`
  writes the set (38 MB). Real footage stays for a later qualitative
  check (D7).

## Findings ledger

| ID | Finding | Ph | Category | Sev | Confidence | Resolution | Fix · verification | Gate |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| F31 | The Waveform builds its own mix | 2 | sound | 3 | reported | open | | nonblocking |
| F32 | Typed value edit leaves rendered stretches stale | 2 | rendering | 3 | reported | open | | nonblocking |
| F36 | Render stretch may start between frames | 2 | timing | 3 | suspected | open | | nonblocking |
| F37 | Open projects can share IDs in app-wide tables | 2 | correctness | 3 | reported | open | | nonblocking |
| F38 | `TimelinePreviews.shared` serves every project | 2 | performance | 4 | code-verified | fixed | this entry's commit · no test: it is which store the views are given | nonblocking |
| F39 | Browser skim draws as export does | 2 | performance | 4 | code-verified, not measured | fixed | this entry's commit · `TimelinePreviewTests` | nonblocking |
| F40 | Tape scrub restarts effects every 2 s | 2 | sound | 5 | suspected | open | | nonblocking |
| F41 | Beat-marker choices in app-wide defaults | 2 | structure | 5 | reported | open | | nonblocking |
| F42 | Color panel and refusals across windows | 2 | usability | 5 | reported | open | | nonblocking |
| F43 | Failures nobody hears | 2 | usability | 5 | reported | open | | nonblocking |
| F44 | Low Power Mode and heat read directly | 2 | test harness | 5 | reported | open | | nonblocking |
| F45 | Gesture-driven views without event tests | 2 | test harness | 5 | reported | open | | nonblocking |
| F46 | Logic in `UI/` that belongs elsewhere | 2 | structure | 6 | reported | open | | nonblocking |
| F47 | Files with more than one job | 2 | structure | 6 | reported | open | | nonblocking |
| F54 | `audio.bin` with billions of levels | 3 | performance | 4 | reported | open | | nonblocking |
| F59 | Recording an app with permission refused | 3 | usability | 3 | suspected | open | | nonblocking |
| F62 | `--pin` trusts the first download | 3 | security | 5 | code-verified | open | | nonblocking |
| F69 | Forget Original deletes before saving | 4 | data safety | 5 | code-verified | open | | nonblocking |
| F70 | Errors don't name the project | 4 | usability | 5 | code-verified | open (part fixed) | `667aaad6`, `82160372` name the reload's and the open's | nonblocking |
| F86 | Damaged approval store emptied silently | 4 | usability | 5 | reported | open | | nonblocking |
| F87 | Naming an edit costs a scene scan | 4 | performance | 4 | suspected | open | | nonblocking |
| F88 | Fields not saved or reset on reopen | 4 | correctness | 6 | reported | open | | nonblocking |
| F225 | A pattern held past its end showed the frame after its last, where footage was read from the file and not its ProRes copy | 2 | export | 3 | reproduced | fixed | `ea6f4228` · fails without (`PatternClipTests.aHeldLastFrameIsItsOwn`) | nonblocking |
| F226 | An export showed the frame after a backwards clip's first, where other footage came before it on its layer and the file was read, not its ProRes copy | 2 | export | 3 | reproduced | fixed | this entry's commits · fails without (`CopiesAgainstFilesTests`) | nonblocking |
| F227 | Freeze frames, the trim preview and thumbnails showed the frame before the one asked for, in files with rounded frame times (from Matroska or MPEG-TS) | 4 | correctness | 3 | reproduced | fixed | this entry's commits · fails without (`DirectReadTimeTests`) | nonblocking |
| F228 | A slowed clip across two scenes showed the first scene's last frame for one frame too many, where one ProRes copy meets the next, in the viewer | 4 | correctness | 3 | reproduced | fixed | this entry's commits · fails without (`CopiesAgainstFilesTests`) | nonblocking |
| F229 | A playing loop stood still at each turn, in the editor and in Beat Match | 9 | performance | 2 | reported (the owner); cause code-verified | fixed, measured on CI; not yet tried by ear and eye | this entry's commit · `LoopTurnerTests`, `LoopGapProbe` | nonblocking |
| F230 | Kept thumbnails flashed black as a strip scrolled back into view, and finding the nearest kept one sorted every time ever asked for, on the main thread, on each move of a fast scrub | 9 | performance | 4 | code-verified | fixed, not measured | this entry's commit · `PictureTimesTests` | nonblocking |
| F231 | Filmstrips were decoded from the footage again each time a project was opened, thumbnails being kept in memory only | 9 | performance | 4 | code-verified | fixed, not measured | this entry's commit · `ThumbnailStoreTests` | nonblocking |
| F232 | With an output device chosen in Settings, every device was listed, on the main thread, at each frame skimmed in the browser and up to three times at each change of any preference | 9 | performance | 4 | code-verified | fixed, not measured | this entry's commit · `AudioDevicesTests` | nonblocking |
| F233 | Skimming the browser fast sought every frame exactly, in long-GOP originals, where the timeline's scrubbing seeks roughly until it rests | 9 | performance | 4 | code-verified | fixed, not measured | this entry's commit · `BrowserSkimTests` | nonblocking |
| F234 | A clip narrower than its timeline, in colors converted to the timeline's, filled its left black bar with its own color and ended a pixel short, in the viewer and exports | 7 | rendering | 2 | reproduced on CI | fixed | this entry's commit · fails without (`aNarrowerMovieIsPillarboxedInTheMiddle`), `KernelPlaceTests` | nonblocking |
| F235 | Footage in other colors than its timeline's was converted twice from the second frame of each read on: slightly off for SD, badly for HDR in SDR and SDR in HDR, in the viewer, renders and exports | 7 | color | 2 | reproduced on CI | fixed | this entry's commit · fails without (the seek tests of `RenderingChecksTests`), `f235UntaggedFootageIsDrawnAsWhatItIsTakenToBe` | nonblocking |
| F236 | Copying footage to ProRes read it on Swift's cooperative pool: several projects' copies at once stalled every read for good on a Mac with few cores, as in tests on CI | 9 | performance | 4 | reproduced on CI | fixed | this entry's commit · fails without (`RenderSchedulerTests` on CI) | nonblocking |
| F238 | The scrub cache read frames on Swift's cooperative pool: several editors' caches filling at once stalled every read and background task for good on a Mac with few cores, as in tests on CI | 9 | performance | 4 | reproduced on CI | fixed | this entry's commit · the event suites run together on CI (`PatternCanvasInteractionTests.aCellThatFollowsIsMeasured` stalled) | nonblocking |
| F239 | The filmstrip pictures shown while a fast scrub catches up were lighter than the frames they stood in for, so the footage flickered under the drag | 9 | color | 3 | reproduced on CI | fixed | this entry's commit · `itIsAsLightAsTheFootage`, `aSteadyDragNeverStepsBack` | nonblocking |
| F240 | Every edit looked at each ProRes copy's file and at the footage it was made from, on the main thread and twice an edit, and compared every scene wanted with every copy | 9 | performance | 4 | code-verified, not measured | fixed | this entry's commit · `ViewerCopiesTests` | nonblocking |
| F241 | Play, every edit and the render worker, four times a second, asked the disk whether each masked scene's mattes were made, on the main thread | 9 | performance | 4 | code-verified, not measured | fixed | this entry's commit · `SubjectMaskMakerTests` | nonblocking |
| F242 | Every plan asked the disk for each piece's render, and listed the cache's folder, on the main thread | 9 | performance | 4 | code-verified, not measured | fixed | this entry's commit · `RenderSchedulerTests` | nonblocking |
| F243 | A warning that memory is low emptied every picture cache, which filled again at once; nothing was let go before a warning, or while the app was hidden, and each file ever shown in a filmstrip kept its reader for the session | 9 | performance | 4 | code-verified, not measured | fixed | this entry's commit · `MemoryWatchTests`, `ClipPictureCacheTests`, `ScrubCacheTests`, `ViewerPipelineTests` | nonblocking |
| F244 | Each time the playhead rested, the scrub cache read its whole nine seconds again, frames it held too and those behind the playhead first | 9 | performance | 4 | code-verified, not measured | fixed | this entry's commit · `ScrubCacheTests`, `CancellationStress` | nonblocking |
| F245 | Each save, and opening a project, read `project.json` back and hashed it on the main thread | 9 | performance | 4 | code-verified, not measured | fixed | this entry's commit · `ProjectFileMonitorTests` | nonblocking |
| F246 | Each step of a value drag worked out what the picture shows three times, once for the step before, and compiled every sound curve in the project though none had changed | 9 | performance | 4 | code-verified, not measured | fixed | this entry's commit · `ViewerPipelineTests`, `AudioLevelTests` | nonblocking |
| F247 | Two of `LoopTurnerTests` failed now and then in whole-suite runs, and so blocked commits: a turn the busy Mac left to a seek, as designed, was counted against the turner | 9 | tests | 4 | seen in 6 whole-suite runs, one of `main`; never alone | fixed | `2894f64`, `46fb8fe`, and the commit of 2026-12-29 · `LoopTurnerTests` | nonblocking |
| F248 | With sound, four turns of a 2 s loop came to about 0.18 s less than was played, no seek among them: a turn may cut the loop's end short | 9 | timing | 3 | seen twice (whole-suite runs of 2026-12-28), not looked into | open | | nonblocking |
| F249 | An export whose sound read AVFoundation never ended went on for good, and Stop couldn't end it; seen with a sped-up clip changing pitch at the timeline's very end, whose read had 40 ms to drain in | 9 | export | 2 | reproduced (`ExportSoundStallProbe`, 56 of 60 reads) | fixed | this entry's commit · `StalledExportReadTests`, `RetimedSoundFlushTests`, `ExportSoundStallProbe` | blocking |
| F250 | A movie export stalled in AVFoundation's export session, on a clip played backwards at -37.5% | 9 | export | 2 | seen once (a whole-suite run of `main`, 2026-12-28) | open | | blocking |
| F251 | A loop's waiting player that never got ready was waited for as long as the loop played, every turn a seek with its pause | 9 | playback | 4 | seen once (`aTurnItIsntReadyForIsASeeks`, alone); why it wasn't ready isn't known | fixed (residual: the cause) | this entry's commit · `LoopTurnerTests` | nonblocking |
| F253 | After skimming a clip in the browser, skimming the timeline showed nothing until a clip was skimmed in the clip bin | 9 | usability | 3 | reproduced in a test; why the hover's end went missing in the app isn't known | fixed (residual: the cause) | this entry's commit · `BrowserHoverEventTests` | nonblocking |
| F254 | At a joined cut to a see-through clip, transitions drawn from two pictures (Cross Zoom and 18 more) showed the clip before through it until they ended | 9 | rendering | 2 | reported by the owner; found by reading, tested on drawn pictures | fixed | this entry's commit · `JoinedTransitionDrawingTests` | nonblocking |
| F255 | At a joined cut to a see-through clip, Cross Dissolve, Film Dissolve, Wipe, Slide, Zoom and Spin showed the clip before through it until they ended, and what is under both could be missing | 9 | rendering | 2 | found in fixing F254; tested on drawn pictures | fixed | this entry's commit · `JoinedTransitionDrawingTests`, `HiddenLayerTests` | nonblocking |
| F256 | Matte Wipe's noise uncovered 45% of the picture in its first frame, and Ripple lightened the whole picture by a quarter while it ran | 9 | rendering | 3 | found by F254's tests; measured | fixed | this entry's commit · `TransitionRendererTests` | nonblocking |
| F252 | Media reading, writing and compositing calls deprecated in macOS 27 | 1 | structure | 6 | reproduced | open | | nonblocking |
| F113 | Binaries record SDK 26.0, built with the 27.2 SDK | 1 | packaging | 5 | reproduced | open | | nonblocking |
| F114 | Detached sound fades at equal power, not the transition's curve | 5 | sound | 3 | code-verified | open | | nonblocking |
| F115 | Backwards clips' keyframe marks and handles unchecked on screen | 5 | usability | 5 | suspected | open | | nonblocking |
| F116 | Beat lead set on sharp clicks only | 5 | timing | 3 | suspected | open (generated attacks measured, none late; waits on the owner's annotated songs, D7) | `18df3698`, `e6c1461b` · `BeatPlacementTests` | blocking |
| F120 | An export reads effect approvals frame by frame | 5 | export | 3 | code-verified | open | | nonblocking |
| F121 | No way to forget approved effect packages | D8 | usability | 5 | code-verified | open | | nonblocking |
| F122 | Timeline windows lose their project after Save As or a move | 4 | usability | 5 | reported | open | | nonblocking |
| F125 | Limits that hold alone weren't bounded together: a frame's memory (`266f1b0b`), then nesting, stacked adjustments and what opening and building take | 3 | performance | 2 | reproduced (`LimitsProbe`, `LoadLimitsProbe`; 64 stacked adjustment layers or 48 nested timelines ended the app) | open (part fixed; the estimate on a Mac with less memory is left) | `266f1b0b`, `25350275`, `026b535a` · fails or crashes without (`NestingLimitTests`) | nonblocking |
| F204 | Sped-up sound ending a timeline is heard past its end: up to 80 ms when scrubbing, and 9 ms into a gap too short to drain it, in exports too | 9 | sound | 4 | reproduced (`NestedSoundEndProbe`; 679 of 1,500 scrub reads) | fixed | `302d695b`, `2f4be17f` · fails without (`RetimedSoundFlushTests`, `MixReadingTests`) | nonblocking |
| F139 | The runner lists no unfinished tests for a hung parameterized test | 1 | test harness | 5 | reproduced | open | | nonblocking |
| F131 | AudioToolbox crashes when a tap's process callback overruns | 6 | crash | 2 | reproduced (without the app, under injected holds: `TapOverrunRepro`) | open (part fixed) | `bb5f912a`, `905eed2e` for the taps' state · test; the crash is AudioToolbox's, report drafted; the sanitizer's crashes matched to the hold; `db1ab29b` counts slow calls per export · test; exports switched to a tap-free mix, `db1807aa` · fails without (`TapFaultExportTests`), playback's and the export's mixes held equal by `PlaybackExportMixTests`; open for playback | nonblocking |
| F149 | Playing from a clip sped up changing its pitch starts late: about 0.04 s for each times its speed past 4× through the app's player (1.65 s at 32×) | 6 | sound | 4 | reproduced (`PitchPlaybackStartProbe`, through `PlaybackModel`; cause: AVFoundation, a tap after Varispeed) | open (the owner chose to leave it, 2026-12-02) | | nonblocking |
| F152 | A ProRes 422 export of a rendered stretch is encoded twice | 7 | rendering | 3 | reproduced (`RenderReuseQualityProbe`) | decision | | nonblocking |
| F161 | `AudioThreadAllocationTests` counted 4 allocations in the taps' timing in one whole-suite run | 6 | performance | 2 | seen once (`run-20261202-195918.log`), not reproduced alone (3 runs) | open | — | nonblocking |
| F180 | `AudioThreadAllocationTests` counted 2252 allocations, past the 2049 stacks it keeps, in one whole-suite run | 8 | tests | 1 | seen once (`run-20261212-203800.log`), not reproduced alone (3 runs) or in the next whole run | open | — | nonblocking |
| F181 | `AudioThreadAllocationTests` counted about two allocations a buffer reading a fade's curve, in two whole-suite runs | 8 | performance | 2 | seen twice (`run-20261213-001037.log`, `run-20261218-083329.log`), and twice in `applyGains` (`run-20261219-132600.log`, `run-20261222-234210.log`); not reproduced alone (10 runs) | changed, unconfirmed (a plain loop in place of the generic call) | — | nonblocking |
| F187 | Nudging a clip redraws its whole row: 72 ms a key press with 320 clips on one layer (104 before `c7b0ecbf`), about 0.14 ms for each clip drawn on it | 9 | performance | 4 | reproduced (`UIResponsivenessBenchmark`, two rounds against the baseline) | accepted risk | | nonblocking |
| F188 | In the first seconds after a project opens, a drag stalled up to 135 ms; since `6fb76ed8` only as the browser lists a video's new scenes, up to 90 ms, once a video | 9 | performance | 4 | reproduced (every run that waits 3 s after opening, none that waits 10) | accepted risk | | nonblocking |
| F175 | A stems export's folder can be a project package, and its stems are written inside it | 8 | usability | 5 | suspected (read: the stems panel sets no file type, and a save leaves files it doesn't know) | open | | nonblocking |
| F218 | A closed project's songs stay open in the app: files of a project closed ten minutes before were still held, so its disk may refuse to eject | 9 | performance | 4 | seen once (`lsof` on the owner's app, 2026-12-19), not looked into | open | | nonblocking |
| F222 | With a layer's linked audio shown and 600 clips on it, zoomed out, a zoom step took 131 to 143 ms (156 to 171 with channels apart) and a scroll step 24 to 42 | 9 | performance | 4 | reproduced (`InterfaceScaleBenchmark`, `waveform-lane-600`) | fixed | this entry's commit · benchmark; `LinkedAudioLaneEventTests` for the clicks | nonblocking |
| F223 | An open timeline holds about two threads for each sound clip: 2,450 to 2,480 with 1,200; a process that had opened nine such editors reached 16,384 threads and hung in AVFoundation for good | 9 | performance | 3 | reproduced (the threads, every run of `episode-sound`); the hang seen once, in the benchmark, not in the app | open | | nonblocking |
| F224 | Pictures on a timeline clip were sometimes of another shot, of a frame or two off, or of where the clip had been | 4 | correctness | 3 | reproduced (`ClipThumbnailsTests`; reported by the owner, 2026-12-20) | fixed | this entry's commit · fails without | nonblocking |
| F163 | Clips after a rippled edit were moved by part of a frame, off the grid, when the edited clip's end was off its frame; the head edit that started it not reproduced | 5 | timing | 3 | reproduced (`RippleFrameGridTests`: frame blending turned on for the clip as saved) and in a real project's history | open (the ripple and reopening fixed; the head edit not identified) | `cf317a61` (PR #100) · fails without (`RippleFrameGridTests`) | nonblocking |

## Open findings: detail and next action

Every next action's owner is unassigned until the owner says otherwise.

### Phase 2

**F31 — The Waveform builds its own mix.** Leaves out pan, fades and
crossfades, the dynamics effects and Keep Pitch, and indexes a
late-starting track from its first sample. Documented in
[waveform-effect.md](waveform-effect.md). *Next:* share the mix's stages,
or accept with the documentation as it is.

**F32 — A typed value edit while paused leaves rendered stretches
stale** (`PlaybackModel.showValues`, `:304`); export is right. *Next:*
test `playedUsesRenders` after `showValues`.

**F36 — A render stretch may start between frames**
(`SegmentRenderer.swift:26`). *Next:* compare exported frames of an
animated stretch off the grid with and without the cache (phase 7).

**F37 — Open projects can share IDs** (Save As keeps them all) while
`DetectedBeats`, `TimelinePreviews`, `EqualizerSpectrum` and
`ExpressionRunner.running` are keyed by them app-wide. *Next:* key by
session.

**F38–F47.** `TimelinePreviews.shared` dropped another project's previews
(fixed: each editor's window has its own store); browser skim drew as export does
(fixed, not measured: a timeline skimmed is drawn by `DrawingOptions` of
its own, at most 1920 pixels across), and effect thumbnails still do
(`EffectThumbnails.swift:103`); tape scrub restarts the sound effects
every 2 s piece (`TapeScrub.swift:193–198`, suspected); beat-marker
choices live in app-wide defaults (`TimelineView.swift:113`); closing
any editor window ends the color panel and refusals show in whichever
window is key (`EditorView.swift:238`); failures nobody hears
(`MediaReplacer.swift:127`, `Waveform.swift:174`, `Spectrogram.swift:254`,
Save As folder listing, `PresetStore.swift:89`, `BlankFrame.swift:33`,
`EffectFolderWatcher.swift:44`); `ScrubCache.swift:150` and
`RenderScheduler.swift:246–250` read Low Power Mode and heat directly;
gesture-driven views without an `EventHarness` suite (`TimelineRuler`,
`BeatMatchWaveform`, `ToneGraph`, `EqualizerGraph`, the lanes, the
transition curve and gradient editors, `NumericField` scrubbing, the
tape scrubber, the scene splitter); logic in `UI/` (the export queue,
`MediaReplacementController`'s change detection, `MediaImportFlow`,
`TimelineEditorSurface.handle(_:)`, since moved to
`TimelineActionEdits`); and files with more than one job
(`Keyframing`, `AssetAnalysis`, `EffectPackageStore`, `ClipTransition`,
`BeatMatchSession`). *Next:* phases 6, 9, 10 and 11, in that order.

### Phase 3

**F54 — `audio.bin` with billions of levels** asks for memory in
proportion (its count must equal its length). *Next:* cap the levels.

**F59 — Recording another app with its permission refused** probably
gives a silent take with no message (`AudioCapture.swift:79–116`).
*Next:* try with `tccutil reset`.

**F62 — `--pin` trusts the first download:** it takes the hash from the
same release it fetches. Since D3 a new pin lands only in a reviewed
commit of its own, which narrows it to a release compromised when the
pin is made. *Next:* check the hash against a second source (the
release's signed attestation), or the owner accepts the risk.

### Phase 4

**F69 — Forget Original deletes `Reference/<id>` before `project.json`
is written** (`ProjectStore+Save.swift:91–94` against `:105`); a failed
write leaves the file saying the original is kept. *Consequence, read
again:* the data deleted is what the person asked to forget, and a
reference that can't be read loads as none
(`ProjectStore.readReference`); the session still holds it, so an undo
and a save that succeeds write it back. Severity 5, not 3. *Next:* delete
after.

**F70 — *(part fixed in `667aaad6`, `82160372` name the reload's and the open's)* Errors don't name the project** (`ProjectSession.swift:259`);
the reload's alert now does (`667aaad6`).

**F86 — A damaged approval store is emptied silently** and the next
approval writes over it (`CodeApproval.swift:54–58,176–185`). *Next:*
keep it aside and say so.

**F87 — Naming an edit runs a scene scan** of the clip's whole file per
keystroke (`ProjectChange.step` before the merge check,
`EditorView.swift:410–412`). *Next:* measure on a dense fixture (D).

**F88 — Fields not saved or reset on reopen:** an animated value's
`value`, `BeatMap.usesSections` without sections, held package controls
(intended); clip, effect and control IDs not checked for repeats at
load. *Next:* decide which matter; a round-trip test over generated
projects (phase 11).

### From the second review of the ledger

Residuals that can be acted on alone, taken out of the findings they
were left under, and what reading the code again found. A finding
marked *fixed (residual F1nn)* has the part of its expected behavior
its fix covers holding; the residual carries the rest, and says what it
expects. (As first written, this said the finding had met its own next
action, which can be narrower than what it expected: F99 copied the
fades but left Detach Audio sounding different, F114. See "Reading
this ledger".)

**F113 — The binaries record SDK 26.0, built with the 27.2 SDK** (from
F6). *Expected:* `LC_BUILD_VERSION`'s `sdk` is the SDK linked against.
*Observed:* `otool -l` on this branch's test bundle gives `minos 26.0`,
`sdk 26.0`, with `xcrun --show-sdk-version` 27.2, so frameworks treat
the app as linked on 26 and hold back behavior new in 27. *Since
2026-12-29 (D1):* the SDK recorded is the minimum, so with macOS 27.0
the debug app gives `minos 27.0`, `sdk 27.0`, and the behavior new in 27
is on; it is yet to be looked at on screen. *Next:* find which of
SwiftPM's link flags sets `-platform_version`'s SDK, check the app
`build-app.sh` makes as well, and either correct it or record why the
minimum is wanted.

**F252 — Media calls deprecated in macOS 27** (since D1). *Observed:*
with 27.0 the minimum, a clean debug build warns of them on 103 lines in
27 source files and 240 in 51 test files, where F24 had left none:
`AVAssetReader`'s `add`, `startReading` and `copyNextSampleBuffer`,
`AVAssetWriter`'s `add` and `startWriting`, its inputs and their pixel
buffer adaptor, `sourceFrame(byTrackID:)`, `AVAudioEngine`'s `connect`
and `audioUnit`. They work as before.

*Readers (2026-12-29):* every read in the app goes through
`OutputBuffers`, over `outputProvider(for:)`. `Provider.next()` is async
in name only: it blocks the thread it runs on, as `copyNextSampleBuffer`
did, and heeds no task's cancellation. Awaited on Swift's pool, a small
program with 32 reads of a ProRes movie at once never ended any of them
(F159 again); under an executor of its own, 48 ended with the pool free
throughout. So `OutputBuffers` runs it on the thread that asks, and what
`SampleReading`, `ReaderPull` and `MixReading` do about blocking reads
stands as it was. `FrameIdentityTests` took as long as before.

*Writers, compositor, player's output, audio engine (2026-12-29):* all
moved. A writer's `append` does suspend (24 movies written at once left
the pool answering within 20 ms), but heeds no task's cancellation
either, so loops check for it between frames; `appendImmediately` is for
live sources and turned down 196 of 200 frames given as fast as they
were made. `AnimatedPicture`, which is synchronous, waits for `append` on
its own thread (`CallingThread`). Engine calls that could only raise an
exception, such as playing on an engine that has just stopped, now
throw: nothing is heard, and the log says so.
The app's own code builds without a warning.

*Next:* the tests' own calls, which show only when the tests are built.

**F114 — Detached sound fades at equal power, not the picture
transition's curve** (from F99). *Expected:* Detach Audio leaves the
sound as it was heard (`LinkedAudio.swift`'s own comment). *Observed
(read):* at an open end the sound followed the picture transition's
curve; the Audio transition it now gets fades at equal power over the
same span, the same only where that curve was linear. *Next:* keep the
gain envelope the sound had, giving Audio transitions a curve if
needed, or the owner accepts the difference and the doc says so; a
loudness test over an eased dissolve either way.

**F115 — Backwards clips' keyframe marks and handles are unchecked on
screen** (from F106). The mapping moved for picture and evaluation;
the lanes' keyframe marks, the viewer's handles and the filmstrip (held
a footage frame under the out point) weren't looked at on a reversed
clip. *Next:* a `UISnapshots` case of a reversed, trimmed clip with
keyframes, and an event test that a dragged keyframe lands on the frame
it is shown on.

**F116 — The beat lead was set on sharp clicks only** (from F110). The
180-sample correction leaves click tracks within ±2 ms, but softer
attacks (pads, bass, vocals) may peak later relative to the hit, and
every project's saved beats were detected again with it. *Next:*
generated attacks of 5, 20 and 50 ms rise and a bass-heavy track,
measured as the clicks were, and the licensed songs by ear (D7), before
cuts snapped to detected beats are trusted. Gate: blocking, as F110 was.
*Generated material measured (2026-11-29, `18df3698`, `e6c1461b`;
recorded here 2026-12-01):* `BeatPlacementTests` places beats on swells
rising over 1, 5, 20, 50 and 200 ms (linear and exponential, noise and
tone) no later than their half-energy point plus 5 ms or a tenth of the
rise, kicks, 808s and snares within 4 ms of clicks, bass notes of 50 to
80 Hz and 808s on their hits, and drums under a pad, a voice and a
sustained sub 2 to 6 ms after the hit's start
(`docs/beat-detection.md`, "Where beats land"). So no generated attack
lands late. *Left, waiting on the owner:* real songs with beat
annotations (D7), beat matched in the app and kept in its beat library
(`docs/beat-library.md`), run through `BeatCorpus` (`BEAT_CORPUS=library`),
which is also where the pulse threshold, a bar-divisibility tempo
tie-breaker and grid agreement are to be set; the remedies brief's F116
page has the steps.

**F120 — An export reads effect approvals frame by frame** (from F107).
*Expected:* an export is of one fixed state, as its copy of the project
is. *Observed (read):* `PackageLooks` asks `EffectApproval.shared` as
each frame draws (`PackageLooks.swift:27,36`), so forgetting a package's
approval, or approving it, during an export changes only the frames
after. Whether a live reload of a package's kernel can reach an export
under way wasn't followed. *Next:* take the approvals, and the kernels,
with the job; a test that changes an approval mid-export.

**F121 — No way to forget approved effect packages** (from F90):
Forget Allowed Code covers Python only. *Next:* the same button for
packages in Settings.

**F122 — Timeline windows lose their project after Save As or a move**
(found fixing F67). A timeline window finds its project by the package
URL it was opened with (`TimelineWindowRef.projectURL`,
`ProjectWindows.session(showing:)`, which matches the session's URL as
it is now), so one open across a Save As, or across a move F67 follows,
no longer finds it (read, not tried). *Next:* key timeline windows by
the session, or move their refs with it; an event test across Save As.

*Classifications kept, consequences read again:* F67 (a moved package's
next save makes a second, unlocked one at the old path; since fixed),
F72 (stems replace same-named files unasked) and F35 (the console edits
the project behind a Timeline window) stay blocking, and with F73 are
the persistence work before phase 6 goes far. F69 is above, and F84 below.

### From the third review of the ledger

Three gaps the third review found, read in the code before recording, and a test that failed once while recording them (F126).

**F125 — Limits that hold alone aren't tried together** (from the
second review's budgets). *Expected (checkpoint B):* budgets keep memory
and work practical, refusing or degrading before anything is allocated.
*Observed:* each limit is checked by itself: frame sides up to 16,384,
256 passes of a package (F23), durations, `audio.bin`'s levels (F54), a
script's 64 MiB header that decodes to several times its size (F57's
*Left*), approved or not, since the app decodes it. Nothing bounds their
product: a 16,384-pixel frame through a deep stack of 256-pass effects
with intermediates, nested timelines each at their limits, an export
beside background renders and viewer copies. *Suspected, not tried.*
Severity 2: a project file could exhaust memory or hang the app.
*Next (phase 9):* generated projects at the limits together; measure
peak memory and time for a frame, an export and a load; then, for each
resource, a refusal or a lower-resolution draw that happens before
allocation and says so, with a test that it does.

### Phase 6

**F131 — AudioToolbox crashes when a tap's process callback overruns.**
*Observed (reproduced once):* the Thread Sanitizer run over the
playback, rendering, analysis and export suites stopped on a SEGV, a
null read inside `AudioQueueProcessingTapGetSourceAudio`, called from
`AudioLevelTap`'s process callback (`AudioLevelTap.swift:210`) on
AudioQueue's tap thread, the thread a playing `AVPlayer` taps on.
`VoiceIsolationPlaybackTests`, the only test playing a tapped item
through a real player, ends by pausing and releasing the player
mid-sound; it didn't crash in 12 runs alone under the sanitizer (each
failed one check instead: the offline read through voice isolation
measures 0 there, not without it). *Suspected for the app:* a swap
while playing sets the rate to 0 and releases the old tapped item at
once (`PlaybackModel.swift:389–390`), as every edit made during
playback does. Severity 2 if the app can hit it. *Next:* a stress
probe swapping tapped items while playing, without the sanitizer; if
it crashes, keep the old item until its tap is unprepared. *Tried:*
`TappedItemSwapStress` (run with `PLAYER_SWAP_STRESS=<swaps>`) plays a
tone through the taps and a compressor and swaps in a new tapped item
every 10 to 100 ms, stopped, replaced and played again as
`PlaybackModel` does: 2,400 swaps in four runs, one of them beside
twelve busy processes (load average about 8), and no crash. Not
reproduced outside the sanitizer, which also crashed in its own
allocator in a later run. *Gate proposed nonblocking:* seen once, under
instrumentation, inside Apple's code. Kept open, with the stress test
to run again in phase 9's profiling and on the signed app (phase 12).

*Status (2026-11-29): open.* A framework crash, reproduced without the
app under injected holds of a tap's `process`, on this configuration
(macOS 26.7.3, 25G342, Mac16,8): with two or more tapped tracks,
`unprepare` comes during the held `process` and AudioToolbox then
crashes in its own code; with one, the read completes silent (F141).
The taps' own state is kept alive through that overlap by a protocol
reviewed and tested at its boundaries; that is a mitigation of the
app's side, not a fix of the crash, which an export failing cleanly
(F141) can't prevent either. How this relates to the first crash,
inside `AudioQueueProcessingTapGetSourceAudio` under the sanitizer, is
plausible, not shown. 300 ms and 200 ms below are thresholds seen on
this machine when holding on purpose, not a documented timeout nor a
safe limit; the one- and many-track results describe the configuration
tested; and the swap probe's clean runs don't rule swaps out as another
way there. Clean stress runs add confidence; they can't show the crash
gone.

*Reproduced with the app's taps (`AudioTapFaults`):* holding one
`process` of each tap in the sound suites' offline reads
(`AudioMixSupport.loudest`) left them silent at 200 ms and crashed at
300 ms and more, five runs of five from 500 ms to 2 s: a null read on
AudioQueue's `AQProcessingTapManager` thread, in AudioToolbox's own
code. Holding `prepare` for up to 3 s did nothing; holding a playing
`AVPlayer`'s `process` for 1 to 3 s lost a buffer and left the sound
quiet, without an overlap or a crash, in the runs made.

*Reproduced without the app (`TapOverrunRepro`):* one generated tone
read by `AVAssetReader` through an audio mix whose taps only pass the
sound on, and hold their third `process`; no Audio Units, metering,
curves or epochs. The crash reports are kept with the runs' logs.

| Tapped tracks | Hold | Result |
|---|---|---|
| 1 | up to 100 ms, before or after the source audio | read whole, 12 of 12 |
| 1 | 200 ms to 1 s, before or after | `unprepare` during the held `process`; its source audio then fails (-12780); the reader stops, says it completed with no error, and the rest is silent: 24 of 24, and 24 of 24 with 4 or 8 readers at once |
| 2 | 100 ms | read whole, 3 of 3 |
| 2 | 200 or 500 ms, before or after | `unprepare` during it, then the `AQProcessingTapManager` crash: 12 of 12 |
| 3 | 500 ms | the same crash: 5 of 5 with one reader, 3 of 4 with 4 or 8 readers at once |

So the crash needs no app state, and two tapped tracks; the app's held
runs that crashed were whole suites, of projects with several. With
one, the read ends silent and says it completed: F141. *Report:*
drafted, not filed, in the main checkout's `build/f131-apple-report/`
(ignored by git, so it outlives the worktree): the Feedback text with
the configuration, steps, expected and actual for both places of the
hold, the one-track silence against the many-track crash, the overlap
trace, and the sanitizer crashes as possibly related; `TapOverrunRepro`
as the project, every run's log and the 11 crash reports. *Next (the
owner):* file it in Feedback Assistant, and ask DTS whether `unprepare`
may overlap an outstanding `process`, including when a reader gives up
on a late one, and what lifetime and recovery are promised when offline
tap processing stalls.

*Fixed, the taps' part (`bb5f912a`, then `905eed2e`):* what `prepare`
makes is one epoch, handed to `process` by `AudioTapLifecycle`. A
reader registers, then loads the epoch; a change withdraws it, then
reads whether a reader is registered, and frees only if none is,
retiring it otherwise; every step sequentially consistent, so a reader
still registered when a change reads none registered after that read,
and loads the new epoch. Readers borrow the epoch and the context
without retaining them, so no release runs on the audio thread. The
review of the first version found three gaps, closed in the second: a
`prepare` or `unprepare` overlapping another raced on the retired list
(now only the change that finds none under way owns it; one that
overlaps leaks the epoch it withdraws, counted); `finalize` during a
callback freed the context (now leaked, counted); and a second
`process` overlapping the first shared its epoch's filters and units
(now it gets none). A buffer with no epoch to mix with, or whose source
audio failed, is silenced, not passed through, where a muted clip would
be heard at full level. Retired epochs wait for the next change that
finds no reader, or the tap's going; the most at once is counted.

*The fallbacks' limits.* Leaking an epoch or a context is a fail-safe
for what shouldn't happen, not ordinary teardown, and each is counted.
Keeping the context at `finalize` covers a callback that has registered,
not one between reading the tap's storage and registering: the
context's own count can't guard its own entry. What does is
MediaToolbox's: every callback reaches the context through the tap
object it is passed, so a `finalize` racing a callback's start would be
the framework destroying a tap it is still calling. That is assumed,
not shown; every `finalize` seen came with no callback under way (94 of
94 in `TapOverrunRepro`'s runs, holds among them; none in any of the
app's counts). A `process` rejected for overlapping another silences
its buffer and records a fault; its count goes down by its own one, so
the first stays registered (`aRejectedProcessFinishingLeavesTheFirstRegistered`).
*Accounting:* the suite prints the taps' counts as its process exits
(`TapCountsAtExit`); a whole run, with the gated suites that hold taps
skipped, took no defensive branch: no epoch or context leaked, no
`process` rejected, no buffer silenced (a run of `4e7638ff`).
`TappedItemSwapStress` fails on any of those; `TapFaultExportTests`
checks them explicitly, none unheld and exactly the buffers it drops
silenced.

*Tested:* `AudioTapLifecycleTests` run the whole other side at each
boundary of one (8 cases), and step a reader and a change on two
threads through all 20 orders of their three steps each, for both
kinds of change (40 cases), among them a change reading no reader, then
a reader registering and loading, then the change freeing, then the
reader using what it loaded. With the change's two steps swapped
(reading, then withdrawing), 11 checks failed and the two-thread run
crashed in `swift_retain` on a freed epoch; with the protocol as
written, every case passes, under the Thread Sanitizer too (no report,
two runs). `TappedItemSwapStress` fails on any counted overlap and
passed 300 swaps under each sanitizer, every tap finalized.
AddressSanitizer reported nothing across those and `TapFaultExportTests`'
holds, in which `unprepare` does come during the app's `process`.
Neither sanitizer proves every lifetime path safe.

*Corrections.* Two pushed commits say more than was shown, and are left
as they are: `bb5f912a`'s message calls the crash AudioToolbox's alone
and the taps' callbacks 8 ms against 300 ms that crashes, and
`588a703c` (this ledger) said swaps never set it off, that the app gets
there only under a debugger or out of memory, and that the taps run 40
times faster than the threshold. At the time the crash had been seen
only with the app's taps, the swap probe's clean runs rule nothing
out, and timings on one machine are not a bound. This entry replaces
them.

*Measured, not bounded (`TapTimingProbe`, this machine):* the
longest share of its own buffer's length one `process` took, optimized
and idle, was 14.4% offline (voice isolation, 512 frames, 10.7 ms of
sound) and 12.0% playing (4,096 frames; the longest call 10.2 ms, 9.9
of them voice isolation); eight layers with every sound effect, 6.6%
and 5.5%. Beside 14 busy processes (load average up to 35), 15.4% and
3.6%; debug builds, up to 15.0%. Getting the source audio took at most
0.2 ms. In a whole run of the suite, eight tests at a time, one call
took 100.2% of its buffer's length (the longest call 3.6 ms; small
buffers, a busy machine): under load the share is not small. Memory
pressure, other machines and other macOS versions untried; F129's
allocations on the audio thread were still there (since fixed).

*The sanitizer's crashes told apart (2026-12-01):* `TapOverrunRepro`
under the Thread Sanitizer, two tracks: with no hold it read whole, 3
of 3; held 200 ms, before or after the source audio, `unprepare` came
during the hold and the read ended silent, as one track does without
the sanitizer, 6 of 6, with no crash and no race reported; three tracks
held 500 ms crashed 2 of 3 on the `AQProcessingTapManager` thread at pc
`0x0001972c6ef4`. That is the address of the crash in three of the four
sanitizer runs over the suites (same boot, so the same AudioToolbox
load address, `0x1971f6000`), and its offset, `+0xd0ef4`, is that of
all 11 crash reports from holds without the sanitizer: one crash, the
held overlap's. The sanitizer moves its threshold (two tracks at 200 ms
crash without it, not with it), likely by not reusing freed memory at
once, so a read of torn-down state finds stale data instead of null; a
reading, not shown. The other, inside `AudioQueueProcessingTapGetSourceAudio`
(`+0xb6ecc`, once), wasn't matched to a hold or to none: 0 of 12 runs.
Logs: `build/test-logs/f131-tsan-*.log`.
*Slow calls counted (2026-12-01, `db1ab29b`):* every `process` call is
timed against its buffer's length, those that fail or are silenced too
(a held call whose source audio then failed wasn't measured before),
with the rate from `prepare` when it has no epoch. Each mix read's
`AudioMixFaults.timing` counts calls over half and over all of their
buffer's length and the worst share, and its `check` logs them after
every export and mastering read ("A mix read's taps: …", the Export
category); `AudioTapCounts` counts them process-wide. Relaxed atomics
only; `TapTimingProbe` optimized showed no added cost offline (voice
isolation 14.6% before, 14.7% after; eight layers with every effect
6.7% and 6.6%; playing isn't comparable across the runs, the output's
buffers having changed size). A 300 ms hold logs one call at 2,823% of
its buffer; unheld reads, none over half. *Left:* the report to Apple,
and the owner's decision on the tap-free mix below.
*Tap-free export mix prototyped (2026-12-02, `7ed244fa`):* `TapFreeMix`
reads each composition audio track with an `AVAssetReaderTrackOutput`
of its own, at the track's time-pitch algorithm, mixes it by the taps'
own code run on the reading thread (`AudioLevelTap.Offline`: the same
`TapContext`, volumes, pans, fades and sound effects, a slice of 512
frames at a time as a tap is offline), and sums the tracks, to the
composition's length. No export uses it. `TapFreeMixProbe`
(`TAP_FREE_MIX=1`) reads today's mix (an audio mix output through the
taps, as mastering does) twice and the prototype's twice, over 43
projects: the 37 `ExportReachTests` cases (trims, gaps, speeds from an
eighth to 32 times, pitch kept and changed, PCM, AAC, Opus in four
containers, AC-3) and six of its own (every sound effect keyframed on
two layers, volume and pan keyframed, mono, mono panned, an
equal-power crossfade at a cut, a layer's EQ, compressor and volume);
`build/test-logs/tap-free-mix.tsv` has the table. Both mixes pass every
reach case's check of where sound is heard (`ExportReachTests.problems`,
now shared). Against today's: unretimed projects are the same to the
sample (-330 dB) but for the crossfade's rounding (largest 5e-6) and
every effect's 1.2e-5 (-110 dB, also between two of the prototype's
reads in another order, so not the prototype's: not traced); sound
retimed changing pitch is the same within 1e-6 (-150 dB or lower);
sound retimed keeping its pitch is the same away from its end (-330
dB) and differs only in 1 to 10 frames where it is cut at its end
(largest 0.22 from AC-3), within the reach check's boundary. Three
sources read differently each time in either mix, so nothing can be
compared there: 32 times from AAC (today's against itself +1 dB),
twelve times changing pitch from AAC at 16 kHz (-68 dB), and half speed
from Opus in Matroska (-12 dB). The hold that crashes AudioToolbox with
two tapped tracks does nothing here, there being no tap: a second's hold
in the middle of a read of two layers through every effect reads whole
(`aHeldReadStaysWhole`). *Cost (release, 60 s, eight layers, each read
three times in turn):* through every sound effect, today 11.1 to 11.3 s
and the prototype 9.6 to 9.7 s, and in a second run, busier, 18.9 to
23.3 s and 16.4 to 17.2 s (voice isolation takes most of it, and
removes these tones, so that mix is near silent); through the EQ,
compressor and limiter, 1.11 to 1.16 s and 0.39 to 0.45 s; through
none, 0.64 s and 0.12 s; the last two the same to the sample. Not
covered: the prototype reads N tracks with N readers at once (more
files open, more decoding threads), the mix's meter isn't fed, its
cancellation and progress aren't wired, and AVAssetExportSession's
movie export would need the mix rendered first, as mastering and stems
already do. *Next (the owner):* whether exports switch to it; if they
do, mastering, the mix and stem files, and the movie export's sound
read it, the taps stay for playback, and F141's checks of a late tap
go with them from export. *A switch wouldn't close F131.* It takes
exports out of the reproduced crash, which comes in offline reads, but
playback still mixes through taps, on AudioQueue's tap thread: where
the sanitizer's first crash was, inside
`AudioQueueProcessingTapGetSourceAudio`, still unmatched to any hold.
Holding a playing player's `process` for 1 to 3 s didn't crash in the
runs made, and `TappedItemSwapStress`'s swaps never have; neither shows
playback safe. F131 stays open for playback whatever is decided.
*Exports switched (2026-12-02, the owner's decision; `db1807aa`,
`1fda2b4a`, `207a4a72`):* every export's sound is read by `TapFreeMix`:
mastering's measure and render, the mix and stem files, and the movie's
mixed and stem tracks; a movie with no target or stems has its mix
rendered to a file first, as stems already were, rather than the export
session mixing through taps. It reads every track from one reader (the
comparison above unchanged by it), and a track whose output stops short
of its sound's end fails the export. `AudioMixFaults`, F141's check of
late taps, had nothing left to check and was removed with
`RetimedReachProbe`. *Tested:* `TapFaultExportTests` (`TAP_FAULTS=1`,
alone) holds the taps every way that broke a tapped export and requires
each export to keep all of its sound and make no tap. On the code
before, held 200 and 300 ms (before or after the source audio),
mastered and held 300 ms, and a slowed clip held partway each failed
the export, every export made taps, and two tracks held 500 ms ended
the test process with SIGSEGV; after, all of them, movie exports of one
and two tracks held up to 500 ms among them, keep their sound and make
no tap. `PlaybackExportMixTests`, in every run, holds playback's mix
through the taps and the export's to the same samples on six quick
projects (under a second); breaking the export's route on purpose
failed it (without the track's time-pitch algorithm, the Change Pitch
case; without the mixing code, the four with volumes, pans, fades or
effects). Whole suite through the hook each commit, AudioTapCounts at
exit leaked 0 and silenced 0. *Left:* playback and the scrubbers still
read through taps, the report to Apple, and the meter, which exports
never fed.

**F139 — The runner lists no unfinished tests for a hung parameterized
test.** `run-tests.sh` wrote an empty `*-unfinished.txt` for each F138
hang, though 251 tests had started and not finished: Swift Testing
reports a parameterized test's cases as "Test case passing … started"
and finishes them only in the test's summary, which the runner's
matching doesn't pair. *Next:* pair a test's cases with its summary, and
list the last case started of a test with none finished.

**F149 — Playing from a clip sped up changing its pitch starts late,
about 0.1 s for each times its speed.** *Expected:* play starts as
promptly as at the clip's own speed. *Observed (reproduced, 2026-12-01,
while trying F147's playback):* the viewer's composition
(`forPreview: true`, with its taps and mix) through an `AVPlayer`
seeked to a clip's start and played: the clock first moved after
0.35 s at the clip's own speed and 0.23 s at 32× keeping pitch, but
changing pitch (`.varispeed`) after 0.52 s at 4×, 1.69 s at 16× and
3.24 s at 32×, from 32-bit float or AAC alike. The
bare repro (`scripts/retimed-stall-repro.swift`, `play algo=varispeed`)
shows the same from 16-bit PCM and AAC, with the algorithm set on the
mix's input parameters alone, as the app sets it: so it is Varispeed's
and not the file's or the app's. Once moving, the sound is whole.
Severity 4: pressing play over such a clip, the viewer seems not to
respond for up to some 3 s. Not tried in the running app, whose own
start (`ViewerPipeline`'s swap and preroll) may hide or add to it.
*Measured through the app's player (2026-12-02,
`PitchPlaybackStartProbe`, `PITCH_START_PROBE=1`):* a timeline of one
tone clip loaded into a `PlaybackModel` through `swap`, as the viewer
loads it, and played as Space plays it (`togglePlayback`), after a 2 s
rest (its preroll done) or at once; three runs, within 0.1 s of each
other. The clock first moved after 0.29 s at 1× (0.38 s after a rest),
0.43 to 0.50 s at 4×, 0.95 to 1.02 s at 16× and 1.63 to 1.71 s at 32×
changing pitch, against 0.37 s at 32× keeping it: about half the bare
player's delay, the app's preroll helping, but past half a second from
about 8×. Resting first doesn't help (slightly slower), and prerolling
at the rate about to be played is what the app does already (1). The
player's own settings changed nothing at 32× (waiting to minimize
stalling, a forward buffer of 0.1 s, the algorithm set on the item too:
1.62 s each). *Cause:* the taps. Through a bare player with the viewer's
composition at 32×, no tap started in 0.69 s and the app's taps in
1.70 s; a tap that only passes its sound on did the same as the app's
after the time-pitch stage (1.61 s, `PostEffects`) and the same as no
tap before it (0.68 s, `PreEffects`). After that stage a tap costs about
0.04 s for each times the speed (0.41 s at 4×, 0.57 s at 8×, 0.93 s at
16×), without one 0.29 to 0.46 s up to 16×. So it is AVFoundation's,
with a tap after Varispeed, and the app's taps must be there: they apply
volume, effects and metering in timeline time, which before the stage
they would not be in (an equalizer before Varispeed would be shifted
with the pitch). The tap that measures it is
`PitchPlaybackStartProbe.aTapAfterVarispeedHoldsPlayBack`. *Remedy, not
built:* such a clip's sound played from a copy retimed offline (its
pitch changed with its speed), so no Varispeed runs; but a copy depends
on the clip's speed and range, so a speed change would write one before
the viewer could play it (seconds on a long clip), and the export would
use the copies too to sound the same. *Decided (the owner, 2026-12-02):*
left as it is, under half a second up to about 4×, where changing pitch
is mostly used; the copy is the remedy if it matters later. Not timed on
screen in the running app (the owner's page).

**F161 — *(open)* `AudioThreadAllocationTests` counted 4 allocations in
the taps' timing in one whole-suite run.** *Expected:* the taps' mixing
allocates nothing on the audio thread (F129). *Observed:* in the commit
hook's run for `69c87f90`'s change, a tests-only one
(`run-20261202-195918.log`), `theTapsMixingAllocatesNothing` counted 4
allocations and 4 frees, all at `AudioTapCounts.timed`+168, from the
`defer` in `AudioTapLifecycle.process`; the next whole-suite run and
three runs of the test alone passed, alone with only a unit's first
render and a thread's first checked access. +168 is the return from
`bounds.firstIndex(where:)`, which a debug build calls unspecialized,
through `Array<UInt64>`'s lazily made `Collection` witness table.
*Inferred, not shown:* making that witness table, once a process, is
what allocated, and since exports stopped running taps (F131) which
thread first gets there depends on the order the suite runs in. Once
a process, and specialized away in a release build, so severity 2.
*Left:* a reproduction (the stacks the log keeps are addresses), then
counting without generic calls (a loop over the bounds).

### Phase 7

*Background renders in export (2026-12-01), read and measured:* a
stale, partial or reduced-size render can't be exported, nor a viewer
copy. A render's key (`CompositionPlanning.renderKey`) hashes every
picture's file with its size and modification time, the file times read,
every resolved effect step on every frame (a package's look with its
version and `renderIdentity`, so a reload or new approval doesn't match),
transitions, inputs and nested groups, and the timeline's size, rate,
color space and margin. A render is written as `.partial.mov` and renamed
under its key only when finished (`RenderCache.finish`), and
`substituteCachedRanges` takes only a render under a frame short of its
stretch. Renders are drawn from the scheduler's own export build
(`RenderScheduler.exportComposition`) through the export's compositor
and ProRes 422 preset, at the timeline's size, whatever the viewer's
quality. The keys come from the viewer's build, but a viewer copy only
changes what is read into the track: `MediaDraw` keeps the original's URL
and source time, so the keys are export's; since D14 renders draw
from the copies too, and a key names the copies read
(`MediaDraw.copiesRead`). Only a ProRes 422 export
reuses renders (`reusesRenders`). What a reused render costs is F152.

*Caches (2026-12-01), read:* each of the plan's five is keyed by, or
emptied on, everything that changes its pixels, and no finding came of
it. `RenderCache`: its key, above. `ClipPictureCache` finds a picture by
its `Recipe`: the clip, file and file time, placement, scale (so the
preview's level), color space, playing or at export's quality, and the
stack and transitions resolved at that moment, so every value and
keyframe; expressions reach it as the keyframes they write
(`ExpressionResult`, fingerprinted). It holds no file stamp nor package
version: the compositor's own lives as long as one compositor (an item,
an export), and the viewer's is emptied when the item's `StructureKey`
changes (`PlaybackModel.prepare`), which a package's `renderIdentity` and
a file's accepted stamp both change. The second wasn't tested; now it is
(`anAcceptedChangeToAFileChangesTheKey`, fails without the stamp in
`CompositionKey`), the first is (`aChangedPackageChangesTheCompositionsKey`).
A file changed outside the app and not yet accepted keeps its stamp, so
pictures kept of it can show until the change is accepted, as the app
holds such files back anyway. `PictureCache` is a store: a
`TimelinePreview`'s is the preview's own, made again for each
`CompositionKey`; `FrameThumbnails` keys by file, time and height and is
emptied when a file is found changed or a replacement is applied
(`MediaReplacementController`). `ScrubCache` keeps frames by index and is
reset with a new item and on every change of values; a read under way
keeps nothing after a reset (its generation), and it reads at its own
size whatever the preview's level. `FlowFieldCache` lives as long as one
compositor and takes a field only when both frames' pixels match its
fingerprint. Edits, undo, a live reload and a replacement each reach one
of these: a value (in the recipe, the key, or a scrub reset), the
structure (a new item, a new preview), or an accepted stamp.

*Color (2026-12-01), read and measured:* every `CIContext` the compositor,
its caches, the redrawer, optical flow and the thumbnails use is made with
color management off, and pictures go in and out of them untagged. The one
color-managed context is `StillImages`', where a still's profile is
turned into the timeline's encoding, once per file version, color space
and size, as its comment says. A source's matrix and range are read from
its track: AVFoundation decodes each to RGB by its own tags (an SD clip
tagged BT.601 came back 0.909, 0.453, 0.113 for 0.9, 0.45, 0.1 stored,
8-bit H.264). Its primaries and transfer function aren't converted, by
AVFoundation or the app: a clip's own color space (`MediaClip.colorSpace`,
from its transfer function at import) is used nowhere in drawing, every
clip's stack taking the timeline's, and the video composition says no
colors of its own, so an export is tagged by its sources. Within one color
space that is right (Rec. 709 or PQ in its own timeline, drawn or passed
through, came back as stored, the export tagged as the timeline); across
two it isn't: F153 (`ColorConversionProbe`, `COLOR_PROBE=1`), since
fixed with F157. HLG and full-range sources not tried.

*Viewer against export (2026-12-01), measured (`ViewerAgainstExportProbe`,
`VIEWER_EXPORT=1`):* compared are the compositors' own output buffers,
Rec. 709 RGB as stored, opaque, as 8-bit values (the SDR viewer draws in
8-bit BGRA, export in half floats, rounded), the reference being the
export's build drawn by its compositor; the outlines movie at half opacity
over the gradient one (`ReviewFixtures`, H.264, 24 frames at 320×180). The
viewer at Full quality holds within its documented 8-bit decode: largest
difference 22, mean 1.0, 1.3% of values over 8, PSNR 42 dB, all at sharp
color edges, the same from ProRes 422 viewer copies; most of it is the
decoder's, the source alone decoded to 8-bit BGRA and to half floats
differing by up to 18 there (0.85% of values over 8), 4:2:0 color upsampled
differently for each. Not a frame early or late (a frame's shift makes
either far worse). But the export file doesn't always hold to its own
compositor: F154, since closed as the codec's own loss. HDR on an EDR display against the intent is the owner's
to look at.

*Precision (2026-12-01), read and measured (`PrecisionProbe`,
`PRECISION_PROBE=1`):* the compositor's Core Image context sets no
working format, so works in half floats on Metal, and its buffers, kept
pictures and stills are half floats; 8 bits is used only where it is
displayed or deliberate (the SDR viewer, Vision's input for optical flow,
the scrub stand-in, effect thumbnails, the blank frame, viewer copies of
8-bit footage). A ramp from 0.40 to 0.44 across 320 pixels, ProRes 4444
written from half floats, drawn at 99%: 163 levels along a row at 12-bit
resolution decoded, 161 from the export's compositor, 160 in a ProRes 4444
export and 157 in a 422 one, each step at most 2 of 4,095; the SDR viewer,
12 levels in steps of one 8-bit level, as documented. No banding added on
the way to an export.
On CI's virtual M1 (2026-12-25) the same ramp decodes to 142 levels, is
drawn in 140 and leaves a ProRes 4444 export with 113, exactly what
ProRes 4444 alone leaves of the drawn frame (mean error 0.39 of 4,095
either way): its codec's loss, not the app's. The kept test compares with
the codec on the Mac it runs on since.
*Preview quality (2026-12-01), read and measured (`PreviewScaleProbe`,
`PREVIEW_SCALE=1`):* each of the 38 effect packages with controls in
pixels takes the preview's `scale` with them, in its arguments, its
filters' parameters or its kernel (read; Cells, Fractal Noise, Grain and
Interference divide the coordinate by it). Drawn at Full and at Half, the
Full frame shrunk by 2×2 averages: no effect, mean 0.01 levels; Glow 1.5,
Gaussian Blur 2.1, Pixelate 5.1, Halftone 18, the last from where its dots
fall, not their size (57 crossings along a row at Full, 56 at Half, where
an unscaled pattern would make about twice as many). The built-in effects
in pixels (strokes, text, masks) not measured.

*Geometry and line art (2026-12-01), measured (`GeometryProbe`,
`GEOMETRY_PROBE=1`; `LineArtProbe`, `LINE_ART_PROBE=1`):* a grey movie with
a red block at its stored top left, exported as ProRes 4444. Turned a
quarter clockwise in its track, in a 180×320 timeline, the block lands at
the top right (108, 13), as the turn puts it; a 4:3 movie of square pixels
in a 16:9 timeline is pillarboxed and centred (40, 0, 240×180); an odd size
(321×181) in 320×180 fills it with nothing cut or shifted. Pixels that
aren't square aren't read at all: F155, since fixed. Line art, the outlines movie (black
lines one pixel wide on a flat orange) in the compositor's half floats:
scaled to 150% or 67%, nothing rises above the flat color, so resampling
doesn't ring; below black, values reach −13 to −40 levels, as unscaled,
from the decoder's color next to the lines, and an export clamps them to
the black they are. Sharpen and Unsharp Mask at their defaults put a light
edge on the orange beside each line, 7.8 and 10.4 levels high (about 4%),
one or two pixels wide: what sharpening does, and small. `ViewerMapping`,
handles against the compositor's pixels: read and measured 2026-12-12,
below.

*Effect packages (2026-12-01), read and checked against the docs:* all 77
that ship (blur 9, correction 13, keying 10, light 8, stylize 12, recolor 8,
noise 7, distortion 10) read without a problem and their kernels compile
(`theLooksThatShipArePackagesThatCompile`), each kernel's arguments counted
against its signature (`everyShippedPackageReadsAndItsParametersAreCounted`);
nothing holds the count itself, so a package's folder gone from the bundle
would go unnoticed. Every one is named in its category's doc. Where a doc's
table lists the controls (Blur & Sharpen, Light) they are the package's, in
order, Light adding the Amount every look has; where it doesn't
(Correction, Keying and Stylize name the kernel's kind there, Noise, Color
and Distortion describe the look), every control's name is in the doc but
Cosine Palette's Bias, Amplitude, Frequency and Phase, called a, b, c and d
there, now said in "Building it". The 24 defaults the docs state, as
"Width (2 px)", are the packages'. Noise, Color and Distortion's tables are
the design, and its "Building it" says where what was built differs (Neon
Edges a Sobel kernel, not `CIEdges`). `LookReferenceTests` holds 25 looks
to recorded pictures, all of Noise, Color and Distortion; the other 52 have
none, for phase 11: Blur & Sharpen (Gaussian Blur, Directional Blur, Zoom
Blur, Spin Blur, Lens Blur, Tilt-Shift, Surface Blur, Sharpen, Unsharp
Mask), Correction (13), Keying (10), Light (8) and Stylize (12).

*Effects that read other moments (2026-12-01, `MomentsProbe`,
`MOMENTS_PROBE=1`):* the outlines movie, which moves every frame, from a
second in, with Feedback, Slit-Scan or Flow Smear at their defaults,
Trails, or nothing; a Morph across a cut; and half speed with optical-flow
frame blending; each frame looked at drawn in playback order from the
start, alone after a seek, in a ProRes 4444 export and in a ProRes 422
export reusing a background render of every stretch. First, against the
same clip without the effect, Feedback, Slit-Scan and Flow Smear changed
nothing at all: identical frames, in the viewer, renders and exports
alike (F156, fixed). With the fix they change frame 6 by means of 68.9,
9.7 and 10.3 levels, and Flow Smear its first frame by 21.7. Then, in
every case, a frame drawn alone after a seek is the frame drawn in
order, to the level, so the composition (copies on tracks of their own,
not the last output frame) keeps random access as the design meant; the
clip's first frame included, where Feedback and Slit-Scan draw the plain
picture (no copy has started: footage before the in point isn't used,
so they come in over their delays) and Flow Smear already smears. The
4444 export is the compositor's within the codec (mean 0.5 to 0.8, as
without an effect, largest up to 43 where Feedback's copies multiply the
edges) but for a clip drawn over its trails and the Morph, whose colors
it shifts (F157); a render reused is within the 422's own loss, the same
in each case. Optical-flow blending at half speed and the Morph hold
throughout. And the exports with Feedback, Slit-Scan or Trails end with
8 or 12 black frames past the timeline (F158, since fixed: each copy
now ends with its clip). Not looked at: these
effects by eye. Since they never drew in a real build until now, their
defaults and the recipes built on them (Infinite Tunnel, Melting
Rainbow, Moiré Breathing) have never been seen; Feedback at its defaults
took the outlines movie's mean level from about 148 to 220, which may be
nearer white than "glows without burning out" means. For the owner, by
eye, with D7's footage.

*Transitions (2026-12-02, `TransitionsProbe`, `TRANSITIONS_PROBE=1`):*
each of the 25 picture kinds at its defaults in a real build, three
times on a 48-frame timeline of the outlines movie cut to the moving
disc: in from nothing at the start (frames 0–8), across a joined cut
(20–28) and out to nothing at the end (40–48). For every kind the frames
outside the transitions are the timeline's without them, to the level;
every frame in or beside a transition drawn alone after a seek is the
frame drawn in order; a second build draws the same; the SDR viewer at
Full is the direct read within its 8-bit decode (worst mean 1.3, the
kinds measured); and the export is the timeline's 48 frames. No kind
jumps where it starts or ends: the step from the frame beside a
transition to its first or last is at most 1.3 times the largest step
inside it. The 4444 export and a reused render are within the codec
but for Matte Wipe (worst mean 14.2), Glitch (5.4), Blinds (2.2) and
Channel Dissolve (2.1), and none of that is the export pass: it asks
for the same times (no time a quarter-frame either side draws closer),
is handed the same size, scale, formats, source frames and color tags
(logged in the compositor, temporarily), draws the same one frame at a
time as two, and the compositor's own frames written through ProRes 4444
alone lose as much at the same frames (15.3, 7.3, 4.4 and 6.7):
two-pixel noise, thin color fringes and narrow stripes are hard for the
codec at this size. Measured the same way, F154 is the codec's loss too
(closed), and F157's shift is the source's color tags (restated). Run
side by side, the kinds' reads of their exported files stalled for good
in AVFoundation (F159), so the probe runs them one at a time; whether the
app can stall the same way is open. Not looked at: the kinds by eye,
nor any setting but the defaults.

*Kept (2026-12-01, from a review of the checks):* the probes are gated,
so what held, held once. `RenderingChecksTests`, in the suite, now holds
it with room for the codec and the decoder: a shallow gradient's levels
through the compositor and a ProRes 4444 export; Gaussian Blur, Glow and
Pixelate at Half against Full, and Halftone's dots across the frame; a
turned movie and a pillarboxed one where they belong; no ring around
scaled line art; the SDR viewer against the export's compositor. F153,
F154 and F155 are known issues there, each expecting the right result, so
the test fails once the finding is fixed and is then turned into one that
holds the fix. Ten tests, 3.6 s. F152 is a decision, so it has none.
Since then it holds F156's fix (each moment effect changes the frame,
and a seek draws it as playback does) and F157 and F158 as known
issues: thirteen tests, 5.7 s.
After the transitions check, F154's known issue is a test holding the
export to what ProRes 4444 alone loses, and Matte Wipe, Push, Cube and
Glitch are held in a real build (outside frames and seeks): fourteen
tests, 24 s. With F158 fixed, its known issue is a test of seven cases
(Trails, Echo, Feedback, Slit-Scan, Flow Smear, a half-speed and a
backwards clip) holding the composition and the export to the
timeline's length: fourteen tests, 26 s, three known issues. With F155 fixed
too, its known issue is a test of three shapes (4:3-wide pixels, a
DVD's 32:27, and 4:3-wide turned in its track), beside one of a
viewer copy and Conform: fifteen tests, 26 s, two known issues. With
F153 and F157 fixed, theirs are tests too: F153 converted five ways,
passed through and drawn, and F157 over an untagged and a 601 source;
fifteen tests, 27 s, no known issues.





**F152 — A ProRes 422 export of a rendered stretch is encoded twice.**
*Expected (plan, "Background renders in export"):* a reduced-quality
segment is never exported. *Observed (measured, `RenderReuseQualityProbe`,
`REUSE_QUALITY=1`):* a stretch played from its render was encoded as
ProRes 422 once for the render and again by the export, where one
composited again is encoded once. The outlines movie at half opacity over
the gradient one (`ReviewFixtures`, 48 frames at 320×180), against a
ProRes 4444 export of it, read back as 8-bit BGRA: composited again,
largest difference 3, mean 0.10, PSNR 57.9 dB; from its render, largest
12, mean 0.53, PSNR 45.2 dB, the same against the one composited again.
`docs/rendering.md` says the second encoding "costs very little";
measured, it quadruples the largest error and quintuples the mean, on line
art over a gradient. 45 dB is still high quality, and the tests (`a422ExportReusesRendersAndA4444ExportDoesNot`)
check one pixel to within 8 levels, which both pass. Severity 3 as the
plan ranks an export that differs from what was built; the difference is
small. *Decision (the owner's):* keep the trade for speed, saying so with
the numbers in `rendering.md`; or keep renders in a format a second
encoding barely touches (ProRes 422 HQ or 4444, larger in
`Cache/Renders/`, to be measured the same way); or reuse renders only in a
faster draft export. Not yet tried: real footage (D7), and sizes above
320×180.

*Graphics (2026-12-11), measured:* shapes, free paths, text and nested
timelines stay as sharp scaled up as made at that size, in the viewer at
Full and Half and in a ProRes 4444 export. `GraphicsProbe`
(`GRAPHICS_PROBE=1`) draws each white on black in a 320×180 timeline,
made at its size and made 4× smaller then scaled 400% by a Transform,
and counts the middle row's part-covered pixels (5–95 %) against its
edges: a rectangle, a path and a nested timeline holding one have 2 for
2 edges every way, text ("IHI") 6 for 6. Two are soft at 400%, as
`effects.md` says they will be: a nested timeline holding a blur, even
at radius 0, isn't pushed into, so its picture is enlarged (14), and a
still is a picture (14, 8 at Half). Missing fonts stop export and are
already tested (`TextTests`); gradients and waveforms are drawn through
the same vector path as shapes. `graphic-layers.md` still said nested
timelines moved the drawn picture, from before the push; corrected.
Checking that SVG artwork stays as sharp found F167, and the fix,
importing it as shapes, is held to the same measure
(`SVGDrawingTests.aDrawingScaledUpIsAsSharpAsOneMadeThatBig`) and
checked against AppKit on 3,259 files by `SVGCorpusProbe`
(`graphic-layers.md`, "SVG drawings").

*Compositing order (2026-12-12), read and measured:* the stack's order,
the anchor point, nested timelines, adjustment layers with their reach,
and turned-off clips. Most of it was already held by tests
(`TransformStackTests`, `BlendingTests`, `AdjustmentDrawingTests`,
`NestedDrawingTests`, `DisabledClipTests`); read against `DrawTree`,
`StackFolding` and `LayeredCompositor`, two places broke the list's
order. An adjustment reaching down to a layer took a lower adjustment in
its reach whole, with the layers past it (F168). An Opacity was held to
the end of the stack past every look that doesn't read beside a pixel,
which is the same picture only for a look that scales with alpha; seven
of the shipped ones don't (F169, `CompositingOrderProbe`,
`COMPOSITING_ORDER=1`, which also found the Color step's controls safe to
let it wait). Added: a nested clip's scale and turn about an anchor off
its middle, pushed into layers turning about their own anchors in a
nested frame of another size, against the group drawn whole (edge pixels
only; a 6 px wrong anchor moves 541), and an adjustment inside a
pass-through timeline staying inside it. Layers had no way to be
hidden, so the plan's "hidden layers" had nothing to check; at the
owner's request a video layer can now be hidden (`78505a63`,
`timeline.md`, "Hiding a layer"), through the same path as clips turned
off (`withoutDisabledClips`), tested by `LayerHidingTests`.

*The viewer's handles against the drawn pixels (2026-12-12), read and
measured:* the picture (`FramedPicture`) and the handles (`ViewerCanvas`)
are laid out from one `ViewerMapping` in one well, so they agree on the
screen; what was left was whether the box `TransformHandles` puts round
a clip is where the compositor draws it. The two share the picture's
shown size (`MediaTrackCache.orientedSize`, pixel shape and turn applied
since F155), the fitting (`CGAffineTransform.fitting`) and the fold of
the Transforms (`StackFolding`); a still's kept size is rounded to whole
pixels, under half a frame pixel. `HandlesOverDrawnPictureTests` draws
real frames and checks every pixel clear of the box's edges: footage in
a square frame, footage turned in its track, a shape and a square nested
timeline, each moved, scaled unevenly and turned about an anchor off its
middle, all agree; the box moved 2 px fails each. The screen's side had
one gap: a Half or Quarter picture, its sides rounded to even pixels,
was fitted inside the box rather than filling it (F170).

### Phase 8

*Destinations (2026-12-12), read and tested:* every exporter writes
beside its destination and swaps the finished file in
(`ExportFile.finish`), so what an export can harm is whatever is at that
path. The project's media is refused there, compared by path with links
resolved and without case (`ExportDestinations.mediaFile`, F72), which
is the right test: an export to a hard link of the footage replaces the
link and leaves the footage, and one to a link to it is refused, which
is only stricter. The project package can't be picked for a movie or a
mix, since the save panel adds the file type to the name, and the
package's own files are in folders the panel doesn't open; a save
writes its own files and leaves others (`ProjectStore.save`). Another
export's file was guarded by path as spelled, which a linked folder got
past (F171); a stems export's files weren't among the places guarded
at all (F172, the gap `loose-ends.md` listed); and the media check ran
only when the job's turn came, for its own project only (F173). Fixed,
all three are checked at Export… (`ExportWindow.refusal`), and the
exporter still checks its project's files as it starts. Left: places
compared without case on a case-sensitive volume, kept by choice
(`loose-ends.md`); F175 below; and F174, closed by the owner's
decision that replacing is final.

*Stopping and failing (2026-12-12), tried on disk images:*
`ExportFaultProbe` (`EXPORT_FAULTS=1`) makes small HFS+ images in
`/Volumes`, hidden from the Finder, and exports a ProRes 422 movie of a
4K timeline and a WAV Mix to them: on a 4 MB disk, into a folder
without write permission, with the disk detached by force at 15%, and
stopped at 15%. Every one ended, the detached one at once rather than
waiting, and none left anything in the folder: each writes a hidden
partial beside its destination and deletes it on any error
(`ExportFile`). Stopping threw `CancellationError` within 20 ms. What
they said was the gap (F176). *Missing media and fonts:* the build
refuses both before writing, but a movie builds after its copies and
mattes (F177). *Editing while an export runs:* each job holds the
project as it was at Export… (`ExportWindow.Job.project`), keyframes
still coming are asked about first, and effect packages changed while
it waits are fitted as it starts, as `audio.md` says.

*The composition and each output (2026-12-12), exported and read
back:* `ExportOutputTests` exports a 128×72, 24 fps timeline of two
gray clips with blank stretches before, between and after them, an
empty layer, and a tone throughout, as ProRes 422 and 4444, and reads
it with AVFoundation and with ffprobe 9.0.2, which this Mac now has
(phase 5's sync test was read without it). All 48 frames are the ones
meant, black where nothing is placed; ffprobe reads 48 frames at 24/1,
128×72, bt709 primaries, transfer and matrix, video range, `apcn` and
`ap4h`, and both streams starting at 0 and lasting 2.000000 s. Hidden
layers, disabled clips, nested timelines, alignment offsets and the
instructions' tiling already had export tests of their own. The plan's
"4444 alpha straight or premultiplied as documented" had nothing
documented to hold, and measured, the export keeps no transparency
(F178).

**F178 — *(closed)* A ProRes 4444 export was written opaque.** *Observed
(measured 2026-12-12, read back with ffmpeg):* the file has an alpha
channel (`yuva444p12le`) but it is full throughout: what nothing covers
is opaque black, and a picture at half opacity is blended onto black
(gray 200 written as 100, alpha 255). The compositor draws every frame
over black or the timeline's background (`LayeredCompositor`), as the
viewer shows it. Nothing promised transparency (the Export window says
4444 "composites everything from the sources"; `rendering.md`, that it
is for color detail), so this is now documented and held by the test.
*Decided (the owner, 2026-12-12):* transparency is kept if and only
if the export is ProRes 4444 and transparency is enabled. *Fixed:* the
Export window has a **Keep transparency** checkbox (a preference, off
by default, shown for movies and enabled only for ProRes 4444), and
`CompositionExporter.keepsTransparency(preset:asked:)` holds the rule
for any caller. Kept, the frame is drawn over clear, with no
passthrough (a gap's blank frame would cover it), and unpremultiplied
before the encoder: measured first, kept alpha came out premultiplied
(gray 200 at half opacity stored as 101 at alpha 128), which other
apps, reading ProRes 4444's alpha as straight, would darken twice; the
encoder ignored `kCVImageBufferAlphaChannelModeKey`. Now 201 at 128,
margins and a whole gap at alpha 0, 4444 unasked and 422 asked both
opaque as before (`ExportOutputTests`, 4 cases, read back with ffmpeg).

*The sound (2026-12-12), measured through WAV exports
(`SoundOutputTests`):* a 5.1 file (L R C LFE Ls Rs, a tone of its own on
each) comes out as ITU-R BS.775's stereo downmix, L and R whole, C and
each surround at 0.707 (−3 dB), LFE left out, to three decimals;
AVFoundation does it, so the viewer hears the same, and `audio.md` now
says so (it said nothing). Two layers' stems add up to their mix as
mixed, at most 1.2e−7 apart (−138.5 dBFS, one 24-bit step), lengths
equal. Mastering is F179.

**F179 — *(closed)* A mastered mix's true peak could pass full scale.**
*Expected:* `audio.md` said sound between samples "can go a little
over" the −1 dBFS ceiling. *Observed:* on a worst case (2 ms bursts at
a quarter of the sample rate, each sample 45° from a crest, over a
−34 dBFS bed, mastered to −14 LUFS), the limiter held the samples at
−1.4 dBFS, and the true peak, read 4× oversampled as BS.1770 reads it,
was +1.6 dBTP: past full scale, which a decoder or a lossy encode can
clip, and 2.6 dB over the −1 dBTP streaming services ask for. The
same mix stayed at −19.5 LUFS for −14 (limiting 3.7 dB); the report
gives that result, without saying it fell short. A true-peak ceiling
was already listed as not done in `audio.md`. (The paragraph giving
these numbers, and the downmix rule above, were lost from `4f50c7b7`,
which committed only the test; restored in `d1c716cb` and with the
fix.) *Decided (the owner, 2026-12-12):* build it; the same file goes
to online platforms and to large speaker systems at events, so one
ceiling serves both. *Fixed:* mastering now limits with the app's own
`TruePeakLimiter` (`Export/TruePeak.swift`) in place of Apple's
`AUPeakLimiter`: 4× oversampled detection (a 24-tap windowed sinc per
quarter-sample point, by `vDSP_conv`), a 2 ms look-ahead whose least
needed gain is eased back over 0.3 s and averaged over the window, so
the gain is down by each peak with no step; the ceiling is −1 dBTP.
The same worst case now reads −1.05 dBTP by the test's own 64-tap
oversampler (was +1.6), at −21.3 LUFS for −14, and the report says it
is 7.3 LU under the target and why (`Report.shortfall`, told from 0.5
LU). Writing the limiter's test found a peak in its first 2 ms let
through (the averaging window began at no reduction), fixed by
priming it with silence judged like the rest; `TruePeakTests` holds
it. Before the change `aMasteredMixsTruePeakIsHeld` read +1.6 dBTP.
A minute of stereo takes 0.08 s through the limiter in a release build (2.0 s in debug): about 2 s for a 24-minute episode.
Real music's overshoot, and how much loudness the ceiling costs it,
are measured when D7's music comes.

**F180 — *(open)* The allocation test overflowed once.** In the commit
hook's run for the sound checks (`run-20261212-203800.log`),
`theTapsMixingAllocatesNothing` counted 2252 allocations on threads the
taps marked as mixing, past the 2049 stacks it keeps, and stopped
there; alone it passed three times, and the next whole run passed.
Neither new suite marks a thread (a WAV export mixes through
`AudioLevelTap.Offline`, which doesn't), so the allocations were those of
other suites' player taps running beside it, which the test's comment
already allows for (unlike F161's four, which were its own). Severity
1: a test that can fail on another suite's timing. Seen again on
2026-12-29 (`run-20261229-200110.log`, 4252), beside a game holding a
core; the run before it, of the same code, passed, as did three alone.
*Left:* count only the test's own taps (mark by tap context, not
thread), or gate the suite to run alone.

**F181 — *(open)* The allocation test counted a fade's curve.** In the
commit hook's run for the keyword list (`run-20261213-001037.log`),
`theTapsMixingAllocatesNothing` counted 1062 allocations and as many
frees over about 545 buffers on the threads its own taps mark as mixing,
every one at `TransitionCurve.segment(containingTime:)`+208, under
`TransitionCurve.value(at:)` and `AudioFade.gain(at:)`. The whole-suite
runs just before and after it on the same code passed, and the test
alone passed three times. Unlike F161's four (once a process) and F180's
overflow (other suites' taps), these are about two a buffer on its own
threads, so a fade's curve read on the audio thread allocated each time
for the length of that run. +208 is in `points.lastIndex { … }`, a
generic call a debug build doesn't specialize. *Inferred, not shown:*
what allocated was the unspecialized call's closure or witness, and only
in runs where that path is reached cold; not seen in a release build.
Severity 2: a sound fade could allocate on the audio thread. *Left:* a
reproduction, then finding the segment with a plain loop over `points`
(as F161 suggests for the bounds), and timing `TapTimingProbe` in a
release build. *Seen again* in the commit hook's run of 2026-12-18
(`run-20261218-083329.log`): 1126 allocations over about 548 buffers,
all at the same +208, and the test took 181 s where it takes under one
alone, so it ran starved; the next whole run passed. The segment is now
found with a plain loop over `points`. Not reproduced, so it can't be
shown fixed: it stays open until whole runs have gone on passing.
*The same elsewhere* in the commit hook's run of 2026-12-19
(`run-20261219-132600.log`): 1128 allocations over about 642 buffers, all
in `AudioLevelTap`'s `applyGains`, half at +1824 and half at +1856, in a
run where the test took 63 s; alone it passed five times. None was in a
fade's curve, so it isn't that code alone: any call a debug build leaves
generic may do it in a starved run. *Left:* what those two offsets are
(`first.max()` and `last.max()`, generic on SIMD, are the likeliest).

**F175 — A stems folder can be a project package.** *Observed (read,
not tried on screen):* the stems save panel sets no file type, so a
folder named as a project package beside it ("Cut.amv") is picked once
the panel's Replace is confirmed, and the stems are written inside the
package, where a save leaves them and Finder doesn't show them. Nothing
is lost. *Next:* try it in the panel; refuse a folder that is a package
(`URLResourceKey.isPackageKey`).

### Phase 9

*The Mac.* Phase 1's numbers are from an M4 Pro on macOS 26.7.3; these
are from a Mac Studio with an M2 Max (12 cores, 64 GB) on macOS 27.2.1,
plugged in. So the baseline commit (`4387fb11`) was built and run here
too, old and new in turn, twice, release builds; only those compare.

| Benchmark, M2 Max | Baseline | Now |
| --- | --- | --- |
| blur, 1 at once; export (fastest, fps) | 163; 200 | 164; 193 |
| motion, 1 at once; export (fastest, fps) | 53.8; 57.1 | 54.7; 57.3 |
| `effect(at:)`; `transitionFrame(at:)`; `key` (ns) | 10; 172; 397 | 10; 171; 397 |
| nudge-clip (median ms) | 42.8 | 48.5 |
| zoom | 20.0 | 16.5 |
| busy-zoom | 90.2 | 58.3 (about 100 before F185) |
| busy-zoomed-in-zoom | 133.5 | 107.8 (141 before F185) |
| busy-nudge-clip | 30.7 | 33.5 |
| dense edit, step-frame | 7.2 | 8.4 |
| dense edit, nudge-clip | 104.5 | 118.4 |

Rendering and transitions haven't slowed. (`key` is of the runs before
the fixes, which don't touch it.)

*The dense edit* (321 clips, 60 s, 1080p, `DenseProjectBenchmark`,
median): opening the package 18 ms, saving 5 ms, recording an edit for
undo 0.9 ms, undoing 0.1 ms, building the composition 17 ms, an exact
frame anywhere 17 ms (slowest 107), ProRes 422 in 0.82 s and 0.79 s with
its stretches rendered, ProRes 4444 in 1.08 s, with all 1,440 frames
counted in the file; 0.6 GB of memory at the peak. Its footage is small
and flat, so exports of real footage will be slower. Background renders
save little here, since few of its clips need them. Late on 2026-12-15
an exact frame took about 50 ms, not 17, with phase 9's last changes and
without them alike; Xcode had updated to 27.3 in between, and what slowed
it isn't known.

**F187 — A nudge rebuilds its whole row.** *Observed:* 118 ms a key
press on the dense edit (held, a key repeats about every 30 ms) and 34 ms
with 300 clips on 30 layers. Sampled, three quarters of it is SwiftUI
bringing its views up to date: a fifth making `ClipBlockView` values for
every clip of the layer (`LayerClipRow.body`), and about 8% letting go of
the handlers made for each (`ClipBlockHandlers`), though the blocks
themselves are compared and skipped. 4% is
`ViewerCopies.stretches`, run at each edit. The 5 to 15% since phase 1 is
spread over nearly every step and wasn't traced to one change. 
*Improved in `7f323f94`,* which makes a clip's handlers only when one is
used: 113 to 116 ms against 132 to 137 without it, medians of three
rounds in turn on the dense edit (2026-12-16, Xcode 27.3; every figure
was higher that night than in the runs above). Still far over a key's
repeat.
*Improved again in `c7b0ecbf`.* Over a song, the edit was followed by a
second one tying the clip to the music where it now sat, and the whole
editor drawn for each; both are one write now. In turn, three rounds on
2026-12-16: 72 ms from 104 on the dense edit, 33 from 51 in a project of
a few clips and a song, 33 as before without music. *Left:* 72, 50 and 33
ms with 320, 160 and 40 clips on the layer, so a held key keeps up with
about 40 clips drawn on it, and fewer are with the timeline zoomed in.
*Ruled out:* the browser (3 ms), the effects on the clips (5), finding
each clip's joint (the row's whole loop was 7%), and putting what places
each block inside its comparison (no difference). *Accepted* by the owner
(2026-12-16). What would help is each block watching its own clip, so a
row gives `ForEach` only its clips' IDs: a larger change to how rows and
drags work.

**F188 — A drag's first steps stall.** *Observed:* in a whole run of
`UIResponsivenessBenchmark` with the dense edit as `AMV_PROJECT`,
`saved-color-exposure` takes 125 ms at step 7 and 41 to 82 ms at every
other step to the 17th, then 3.3 ms; the baseline's slowest is 3.8 ms.
The same steps each time, but not when run alone or with six other
scenarios before it, so something an earlier scenario leaves counts.
*Found (2026-12-16):* it is what opening the project does late, not the
drag. Waiting 3 s after opening, it stalls (131 and 135 ms, 2 runs of 2);
waiting 10 s, it doesn't (6 and 7 ms, 2 of 2), same build. The time is in
the steps' `Task.yield()`, where other main-actor work runs, with
`ClipBlockView` bodies drawn again.
*Mostly fixed in `6fb76ed8`.* The first render plan redrew all 321 clip
blocks: a block made its clip's progress cell as it was first drawn, from
the whole plan, and so watched it. And what the analysis finds redrew the
whole editor. That step takes at most 39 ms now, from 131 and 135 (three
whole runs, release). *Left:* when a video's scenes are found, the
browser's Clips tab lists them in place of its one strip, once a video,
which takes 69 to 90 ms; with the browser on its Timelines tab nothing
passes 44. It is SwiftUI making and laying out the new strips. *Accepted* by
the owner (2026-12-16): one such pause a video, rather than hold the
list until a drag is let go.

**F125, first climb** (its finding is under "From the third review of the
ledger"). `LimitsProbe` draws a frame of several layers, each through a
stack of many-pass looks, at growing sizes, and stops past 10 GB or 20 s.
It met F186 at 2,048 pixels a side. With that fixed, 2 layers of 4 looks
take 0.6 s there, 4 of 8 take 1.9 s and 7 GB, and 8 of 16 take 7.4 s and
19 GB, where it stopped (debug build), far from the 16,384 a side a
project may have. Nothing refused or drew smaller.

**F125, what the owner chose (2026-12-15), done for a frame's memory in
`266f1b0b`.** The viewer draws smaller and says so; an export is refused
with why. `FrameMemory` works out about what a frame takes before any is
drawn (docs/rendering.md, "Frames too large for memory"). Each look's
picture also goes once the next is drawn (`8270b6e5`), which took 8
layers of 16 looks at 2,048 a side from 19 GB to 4.7. *Left:* the
estimate is fitted to one Mac with 64 GB. Core Image may draw in smaller
tiles on a Mac with less, and then an export that would have worked there
could be refused: by the estimate, four layers of Long Shadow at 4K need
more than 8 GB. To be tried on such a Mac before release.

**F125, opening and building at the limits (2026-12-18).**
`LoadLimitsProbe` saves larger and larger projects, opens them and builds
Main (release build, M2 Max). Three things ended the app or would have
used up the Mac's memory, the second and part of the third within reach
of ordinary editing:

- *Nested timelines*, each in the next: 48 deep ran out of stack while
  the viewer's composition was built, from a file of about 190 KB.
- *Adjustment layers over the same moment.* Each holds those it reaches,
  a level of recursion each: 64 ran out of stack drawing a frame.
- *Doubling.* Timelines that each use the next twice took 13 s and 1.3
  GB at 15 levels, twice that at each more. Adjustment layers that all
  stop at one layer drew what they reach twice at every level, 7.3 GB for
  a 1080p frame under ten; and `FrameMemory` didn't count what an
  adjustment layer holds at all, so neither the viewer nor an export held
  back.

*Fixed:* a build refuses past `NestingLimit` (docs/rendering.md, "Nesting
and adjustments past drawing") and says why where the picture would be;
the project still opens. Over nothing, an adjustment uses the drawing it
has instead of a second one, so layers stopping at one layer no longer
double: 12 take 0.66 GB, 32 take 2.1. Those stopping at different layers
still do (8.3 GB for eight), which the estimate now counts. It is 1.7
times too high there, and up to six times for stacks that take under 1
GB. 32 levels draw in a release build; a debug build runs out at about
21.

*Slow, now in proportion (`25350275`):* building 16,000 clips 18 s → 0.4,
opening with 16,000 files missing 38 s → 4, reading a script's message of
16 MB 15 s → 1.7. *Fine as they were:* 3,200 timelines, 640,000 beats (3
s), an `audio.bin` of 1 GB. *Left as they are:* 16,000 sounds on one
layer take 23 s to build, each looking for its neighbors among all (1,000
take 0.4); a message of 64 MiB, only from an approved script, takes 7 s
and 2.9 GB; a frame's time isn't bounded, only its memory and how often
its clips are drawn; and `project.json` is read whole, at about 7 times
its size in memory.

*Waveforms at an episode's size (2026-12-20, release, M2 Max).* Not
measured before: the `episode` scenarios' layers are too short to show
any, whatever their comment said. `episode-sound` is 1,200 sound clips
and a 24-minute song tall enough to, `episode-sound-bare` the same just
short of it. The waveforms add about 2 ms to a scroll or zoom step
zoomed in (19.5 from 17 to 18, 24 to 26 from 23), and 3 to 4 ms of
processor time, drawn off the main thread; zoomed out, and to a nudge (35
to 42 ms), nothing that stands out from the runs' spread. One sound of 24
minutes in the linked audio lane takes 1 to 8 ms a step. In the browser,
200 songs side by side scroll at 31 to 36 ms a step of 120 points, the
same for songs of 4 minutes and of 24, so it isn't reading the peaks that
costs; by the second, 7 to 9 ms.

**F222 — *(fixed)* The linked audio lane zoomed out.** *Observed:* with
600 clips in view, 131 to 143 ms a zoom step, and 8 to 9 zoomed in, where
few are. *Cause:* `LinkedAudioLane` gave every clip in view its own
label, menu, fill, rim and waveform, however narrow (here about 2
points), as the clips' row did before F205. *Fixed:* the blocks under 24
points wide, where a clip leaves out its name too, are drawn in one
canvas (`LinkedAudioSlivers`), waveforms included; a click and Detach
Audio go to the one under the pointer, and with VoiceOver on each keeps
its own block. A zoom step is now 3 to 4 ms (longest 25 to 46, waiting),
and 5 to 6 zoomed in; a scroll step zoomed out 5, from 24 to 42. *Left:*
steps that follow at once outrun the screen, and one then waits 200 to
300 ms for the canvas's earlier drawings (`RenderBox`'s `begin_frame`,
sampled). At 8 ms apart (`INTERFACE_SCALE_PACE=8`) that is gone but for
one wait of some 200 ms the first time in a process; the lane before this
had one of 90 to 99 in the same place, unpaced. Its cause isn't known.

**F223 — *(open)* Two threads a sound clip.** *Observed:* opening the
1,200 clips of `episode-sound` takes the process to about 2,450 threads,
and editing them takes it no higher. Nine such editors opened one after
another in one test process came to 16,384 threads, all but a few
AVFoundation's (`com.apple.coremedia.audioqueue.source`, `audiomentor`),
after which the main thread waited in `AVPlayerItem.currentTime` with
nothing left to run what it waited for. *Cause, in part:* a sound clip's
sound may have a composition track of its own, and the player keeps
threads for each track. *Not known:* why the closed editors' players
stayed, whether that is the benchmark's doing or the app's (F218, a
closed project's songs still open, may be the same), and how many tracks
these clips need. *Next:* count the threads before and after closing a
project in the app; then whether clips one after another, with nothing of
their own to mix, can share a track.

**F224 — *(fixed)* Wrong pictures on clips.** *Observed (owner):*
thumbnails on timeline clips are sometimes inaccurate. *Causes, each
reproduced:* (1) tiles are laid out from the footage's start, so a
trimmed clip's first tile starts before the clip, and showed the frame
there: the shot before. For a clip shorter than a tile that was its only
picture. (2) Times were rounded to a tenth of a second, up to three
frames off at 60 a second, which could cross a cut, and gave neighboring
tiles the same picture zoomed far in. (3) A read under way when a tile's
time changed ended all the same and replaced the newer picture, until the
next zoom. *Also, read and not reproduced:* a tile whose time had nothing
to read kept its last picture, and pictures on screen stayed after a file
was swapped under its path. *Fixed:* `ClipThumbnails.frameTime` asks for
one whole frame, held within the trim; a cancelled read is dropped, in
nested timelines' tiles and the motion designer's strip too; an empty
read shows black; a swap (`FrameThumbnails.generation`, now observed)
reads again. *Not the cause:* cancelling one read doesn't stop the others
that share its generator (tested). *Left:* files of a varying frame rate
go by their nominal one, so a tile may be a frame off.

**F204 — *(fixed)* Sound past a nested clip's end.**
`RetimedNestedTimelineTests.soundInsideItPlaysAtItsSpeed` failed now and
then (once in 14 runs on `6f677c1f`): after a nested timeline played at
twice its speed, sound was heard. Nesting has no part in it; a plain
clip does the same. Two things were behind it, told apart with a rising
tone, whose pitch says which moment is heard, and a log of the tap's
calls:

- *The time-pitch stage rings on.* A sped-up track is followed by
  silence that drains its stage, and silenced from its sound's end
  (`RetimedSoundFlush`, F145), except where the timeline goes on too
  briefly after it for that. There nothing silenced it, and Keep Pitch
  rang on for about 9 ms, in exports too. Every retimed track is now
  silenced from its sound's end; whether it was drained, which
  `MixReading` took from `soundEnd`, is `ComposedAudioTrack.isDrained`.
- *The reader gives sound from past the composition's end.* A read of
  the taps' mix sometimes ends in samples from up to 0.12 s before the
  end, at full level, after the last call to any tap, so a tap can't
  silence them; ending the reader's `timeRange` with the timeline
  doesn't stop it either. Of 1,500 reads each: 18 of the taps' mix and 5
  of one bounded so (Keep Pitch), and 679 as the scrubbers read past the
  end (Change Pitch), for up to 80 ms, which scrubbing near the end
  played. `MixReading` now drops what is past the timeline's end, as
  `TapFreeMix` always has: no export of 3,000 held any. In none of these
  reads was Keep Pitch's sound inside the timeline moved.

The test now has a second of picture after the clip, and hears silence
there. Whether the player itself gives such samples as it stops at a
timeline's end wasn't measured: nothing here hears its output.

### From a real project (2026-12-02)

Found auditing the owner's project *Brilliant2Gainax Remaster* through
`ProjectStore.load` and its 30 saved versions (autosaves and backups).
The project loads cleanly: no overlaps on a layer, every music
attachment in place. What it shows is frames with no picture amid
continuous cutting on Main, at 609, 1181, 1218, 1238, 1243 and 1288.

**F163 — *(open; the ripple and reopening fixed in `cf317a61`, PR #100)* Clips after a rippled edit
went between frames.** *Expected:* a head trim moves only the
clip's head; its tail stays put, on the frame grid, and so do the clips
after it. *Observed* (between the autosave of 23:20 and the backup of
23:29 on 2026-11-28): clip `2A7D8B01` (Daicon, 146.43 %) went from
frame 463 to 462 while its `trimStart` moved only 0.00195 s (184.43574
→ 184.43379, about the shot's first frame), 64/48000 s of timeline. Its
tail so moved 0.968 frame earlier, and every clip after it on the layer
was moved by exactly −323/8000 s, onto times between frames. A second
edit between 00:29 and 00:44 did the same to `CB3AE290` (start 1080.03
→ 1076, footage 0.071 s at 170 %). `05E3C23A` (609.032) and `E87F62F7`
(1288.032) were still off the grid on 2026-12-04, each leaving its
first frame to what is under it, and three more starts were frames in
nanoseconds. *Cause of the clips moving off the grid:* `applyRipple`
moved a clip that didn't meet the edited one by exactly as much as the
edited clip's end moved. Before F140, a retimed clip's end could be
most of a frame off its frame (`2A7D8B01` ended at 477.972, its
neighbour at 478, 1.17 ms on, past `abutmentTolerance`), so any edit
that rippled it (a speed, frame blending, a slip) moved every clip
after it by part of a frame. *Fixed:* a clip with pictures that sat on
the first frame at or after the old end still meets the new one, and
the rest move onto the nearest frame to where the shift takes them,
never back over the edited clip. Opening a project puts every start of
a clip with pictures that is between frames on the nearest one, never
back over the clip before it (`alignClipStartsToFrames`, before
`alignClipLengthsToFrames`), and logs it. A copy of that project,
opened, has all 70 of its clips with pictures on frames at both ends,
none overlapping. `RippleFrameGridTests` holds the ripple with
`2A7D8B01`'s saved values and the reopening with the two clips' starts.
`FrameIdentityTests` passes. *Not established:* the edit that moved
`2A7D8B01`'s and `CB3AE290`'s heads by whole frames and their footage
by a sliver. On today's code neither `resolvedTrimStart` (which sets the
trim from the frame it rounds to) nor a motion designer head trim held
by the scene and Done (tried with `2A7D8B01`'s values: it stays on 463)
does it. Their trims in nanoseconds point to the motion designer of
the time. *Next:* if it comes back, the autosaves either side of it.

## Decisions for the owner

- **D1. macOS 27 and later.** Decided by the owner on 2026-12-29, who runs
  the app on macOS 27; before that it was macOS 26 (`193d3e4c`). Findings
  and measurements from earlier keep the versions they were made on.
- **D2. Apple silicon only.** Decided by the owner; `build-app.sh`
  builds arm64 and checks it. The CPU fallback for a missing Metal
  device stays, unsupported, rather than crash a virtual machine.
The owner decided D3 to D8 on 2026-11-27. They are policies for the
review, not claims that the code meets them; each says what is done.

- **D3. The Python pin is committed.** Decided: yes. The release,
  artifact and SHA-256 are in the repository; release packaging fails
  without the pin or the bundled Python (Python-free development builds
  only through an explicit option); the pin changes in a reviewed commit
  of its own, with the helper's tests on the new Python and its license
  notices checked. *Done* (`96409e50`): `ALLOW_NO_PYTHON=1` is the
  option; the helper's suites (23) and Python tests (53) pass on the
  bundled 3.14.10. The notices of the libraries built into CPython
  are bundled since `fd234411`, and a pin that changes them fails the
  build until their lock is rewritten in its commit, and App > About
  shows them since `687c23cb` (F61, fixed).
- **D4. CI's actions pinned by commit.** Decided: yes, every external
  action by full SHA with its release in a comment, updates proposed by
  Dependabot. *Done* (`7b323e77`). A pinned commit fixes which revision
  runs; it doesn't establish that the revision is safe.
- **D5. Remembered script approval trusts reviewed content, not future
  changes.** Decided: a project's ID and path never authorize changed
  code. Approval is remembered locally for an exact snapshot (the
  executable content, its dependencies as far as they can be bounded,
  and file names) and asked again when that content changes, inside the
  app or outside it; opening a project never runs an unrestricted
  script, and remembered approval only spares the prompt when the person
  runs unchanged code; links and imports outside the snapshot are
  refused or accounted for; the approved snapshot is what runs, not files
  read again after approval. The option becomes "Remember approval for
  these scripts", and the prompt says plainly that unrestricted scripts
  can reach files and the network with the person's permissions, and,
  where dependencies can't be bounded, that not every line run was
  reviewed. *Done* (`5ab4864e`, F89).
- **D6. App Sandbox deferred for the first release.** Decided: defer,
  kept as a separate security project and not a prerequisite for this
  review. *Release gates in its place,* before any public distribution:
  Developer ID signing, the hardened runtime and notarization; helper
  confinement validated on the signed app; confined expressions failing
  closed where confinement is unavailable; the release-blocking parser,
  file-system, approval and helper-protocol findings closed; and the
  documentation saying approved unrestricted scripts run with the
  person's permissions. These are not equivalent to the App Sandbox.
  *Residual risk accepted by the owner:* media handed to system
  frameworks (AVFoundation, VideoToolbox, ImageIO) is parsed with the
  person's full access; package kernels are compiled and run on the GPU;
  the app's own file operations reach anything the person can; approved
  scripts run unconfined by design. *Revisit* before a Mac App Store
  release or a significant growth in plugins or executable content.
  *Gates already met:* confined expressions fail closed, as an
  expressions helper refuses to start without `sandbox-exec`
  (`PythonHelper.swift`, `HelperConnection.init`); the scripting doc
  says approved scripts run with the person's permissions. *Open:*
  Developer ID signing, hardened runtime and notarization (phase 12),
  and confinement validated on the signed app.
- **D7. Licensed footage before the qualitative checks.** Decided:
  synthetic fixtures now (checkpoint D, done), never blocking the
  persistence, timing or security review; representative footage and
  music, with suitable permissions, acquired before phase 7's visual
  check and phase 8's listening check, and reused for phase 9's
  measurements and phase 10's hands-on editing. Each item's provenance
  and permitted uses are recorded; permission to test with it isn't
  permission to put it in fixtures, screenshots or sample projects. It
  covers line art, held animation, flashes, gradients, subtitles,
  long-GOP decoding and representative music. The synthetic fixtures
  stay the correctness oracle; real footage supplements them.
- **D8. Third-party effect packages approved before a kernel runs.**
  Decided: yes. An external package is executable GPU code, not a
  preset. Before its first compilation or run the app shows its name,
  where it came from when known, and whether it is built in or
  external, and says a faulty or malicious kernel may stall graphics or
  destabilize the app. Approval is remembered for the package's exact
  executable content and asked again when that changes, for packages
  installed from Finder, embedded in projects, live-reloaded, or found
  in the library folder alike; unapproved packages are listed without
  being compiled for thumbnails or previews; a recovery launch turns
  external effects off. The warning supplements validation and resource
  limits, and no GPU time limit is promised that the code can't enforce
  (F53). *Done* (`4c7ab74c`, F90), but for a Settings button to forget
  approved packages (F121).
- **D9. How far one expression's code is kept from another's.**
  *Decided by the owner (2026-11-28): (a), a process per run.* *Done*
  (`14f8f554`, F55): measured at 47 ms to start against 2.3 ms for a
  run, so per run, with the next process started ahead, rather than per
  batch; the app keeps and sends the last run for incremental reruns.
  As proposed: F55: the confined helper serves every
  open project and every run, keeping state between runs on purpose (the
  last run's samples for each effect, `_last_runs`, so an edit reruns
  only the samples it changed; compiled code, `_compiled`). Code with
  real builtins can change any of it, or the builtins and modules, for
  the runs after. Options: **(a)** a new helper for each run, or for one
  approved batch of runs (an export's, one effect's reruns), reusing
  nothing else: clean, at the cost of starting Python in its sandbox
  each time (to be measured) and of the incremental reruns, unless the
  app keeps the last samples and sends them; **(b)** a helper per
  project, kept between runs: bounds it across projects, not between a
  project's own expressions, and says so; **(c)** as now, documented:
  approved expressions trust one another across every open project.
  *Recommended:* (a) per batch, if the start-up cost measures small
  against a rerun; otherwise (b), with the weaker boundary written in
  python-scripting.md's Safety and a test that one project's run can't
  see another's state.
- **D10. How far one script's run is kept from another's** (F124).
  *Decided by the owner (2026-11-29): (a), as recommended. Done*
  (`fbda1da3`): a process for each script run, each project's console
  a process of its own kept until the project closes, the user's
  site-packages kept and the approval question saying start-up code
  isn't checked. As proposed: D9 settled confined expressions; scripts and
  console lines share one unconfined process for the app's life, so an
  approved script or a console line can change what a later approved
  script runs (builtins, modules, threads), and the user's site-packages
  and `.pth` files run at start-up unreviewed. Options: **(a)** a new
  process for each script run (about 45 ms to start, small beside a
  script the person chose), with the console keeping a process of its
  own for each project, so names set on one line are there on the next
  as the console promises, and nothing of it reaches scripts; **(b)** as
  now, written down: approved scripts and console lines trust one
  another across open projects, and the Safety section and the prompt
  say so. Either way, whether the user's site-packages load (`-s` would
  stop them, and with them packages installed with `pip install
  --user`) is part of the decision. *Recommended:* (a), with the
  user's site-packages kept and the prompt saying start-up code outside
  the folder isn't checked; a test that a builtin one script sets is
  gone in the next.
- **D11. Whether confined code may read file metadata** (F60).
  *Decided by the owner (2026-11-29): restrict it, (b). Done*
  (`d6e4a026`): metadata only for `/` and the folders above what may
  be read; Python starts and runs as before on 3.13 and 3.14. As
  proposed: Confined expressions can't write through
  `cfprefsd` (tested), but can learn whether any path exists, with its
  size, dates and owner, and their results become keyframes in a
  project that may be shared. Options: **(a)** accept it, as metadata
  every app the person runs can read, and say so in python-scripting.md;
  **(b)** allow `file-read-metadata` only where reading is allowed (the
  interpreter and the helper's code), if Python starts and imports
  under it. *Recommended:* try (b) first, since an expression needs no
  metadata; (a) if Python can't run under it.
- **D12. What a backup promises where files can't be cloned** (F73).
  *Decided by the owner (2026-11-29): backups beside a project only on
  APFS, none of the options below, as the app's only user works on
  APFS. Done* (`a748def5`): elsewhere nothing is written and the
  header says why; the package's own autosaves go on. As proposed: Every backup beside a project is a whole copy
  that opens on its own, media included. On APFS unchanged files are
  clones and cost nothing; elsewhere (HFS+, ExFAT, most network
  shares) every backup copies all of `Media/` again, up to ten kept,
  and saves wait behind it: a save waited 1.7 s behind a backup of
  1 GB on the best case for such a disk (`BackupCostBenchmark`), longer
  on a real external disk. Options: **(a)** hard-link unchanged files
  to the previous backup where the volume has links but no clones
  (HFS+), which costs no space or time and keeps every backup whole,
  since backups are never written into after they are made; and for
  volumes with neither (ExFAT, FAT, many shares), (b) or (c); **(b)**
  there, back up the edit only (`project.json`, `Reference/`,
  `Scripts/`), marked as such in `backup.json` and in Open Backup…,
  which restores it only while the media it names are still where they
  were, and says so; **(c)** there, keep whole backups but fewer and
  less often (one an hour, three kept), and say why in Settings.
  Separately, whether a save may go ahead of a backup's copying, which
  needs the backup to copy only files a save never writes into in
  place. *Recommended:* (a) with (b) for volumes without links, since
  each keeps backups cheap without a backup silently becoming less
  than it says; a test on an HFS+ disk image that a second backup
  takes no space and restores whole.
- **D13. MP3 isn't imported** (F146, F147). *Decided by the owner
  (2026-11-30), done* (`2d0c39fa`): MP3s are refused at import, with an
  offer to convert them to AIFF, which the app does (into the project's
  `Media/` when it copies imports, otherwise beside the MP3); a movie
  whose sound is MP3, and an MP3 chosen as a replacement, are refused,
  saying to convert it. Projects already holding MP3 media still open.
  Asked whether F146's own-file drain was then still wanted, the owner
  kept it only if it served more than MP3: it does, AC-3, E-AC-3,
  MP1 and MP2 and AMR being read but not encodable, and measured on
  AC-3 it is needed, so it stays.
- **D14. Timelines draw footage from ProRes copies of whole clips.**
  *Decided by the owner (2026-12-04), done.* Supersedes the
  principle that export always reads the original file. When any part
  of a browser clip (a scene, or the whole file before it has scenes) is
  placed in a timeline, the whole clip is copied to ProRes, unless it is
  ProRes already; copying starts at once and pauses only while the
  timeline plays. The viewer, scrub cache, background renders and movie
  exports read the copy (an export makes any missing first), and effects
  and retiming are drawn on it. There is no setting. A whole-file copy
  over three minutes of a video with no detected scenes waits until the
  person agrees to it or detects the scenes (`LongVideoCopyPrompt`,
  added 2026-12-04). The browser's
  playback, analysis and sound still read the original. Design in
  `docs/rendering.md`, "ProRes clip copies"; tested in
  `ViewerCopiesTests`. Consequences for the review: render keys now
  name the copies read (phase 7's note on keys), and phase 6's check
  that a copy build stopped partway leaves no copy that looks finished
  now guards export, not only the viewer.
- **D15. Compressed sound plays from decoded copies.** *Decided by the
  owner (2026-12-12), done* (`48cc0574`, merged to main 2026-12-12). Asked
  whether sound should be copied as footage is (D14), the review
  measured the copy faster (a read starting in 1.7 ms against AAC's
  3.8 ms; a whole file decoded about 4 times faster) but judged the gain
  too small to need it; the owner chose to copy it all, keeping decoding
  time for effects and pictures, a sound copy being about 2% of its
  picture's ProRes copy. Every clip of compressed sound plays from a
  24-bit CAF of its file (`DecodedSoundCopies`): exports only from it,
  the viewer from it once made in the background, and sped-up sound
  waits for it as F147 had it. Design in `docs/audio.md`; tested in
  `DecodedSoundCopiesTests`. Consequences for the review: F146's
  fallback for codecs that can't be written is left to the viewer
  before a copy is made, and phase 8's sound checks read copies, not
  the files, wherever sound is compressed.

## Phase records

### Phase 1 baseline (historical, at `4387fb11`)

What phase 1 measured, as it was then. Since changed: the minimum is
26.0 and builds are arm64 only (D1, D2); F1 to F3 are fixed; the Mac's
load varied in later runs (F5).

| | |
| --- | --- |
| Mac | MacBook Pro (Mac16,8), Apple M4 Pro, 10 performance and 4 efficiency cores, 24 GB |
| macOS | 26.7.3 (25G342) |
| Xcode | 27.2 (27B52), as CI pins; macOS SDK 27.2 |
| Swift | 6.4.2 (swiftlang-6.4.2.1.9) |
| Python | Homebrew 3.15.2 for `AMV_PYTHON`; the system's 3.9.6 is older than the helper's 3.11 minimum |

At the baseline the plan's facts table held (then: macOS 15.0 minimum,
ad hoc signing without entitlements or hardened runtime, no network
APIs, 531 source and 295 test files), except that `Resources/Effects/`
holds 78 folders (77 looks and the hidden `.template.amveffect`) and
Swift has no `print` calls (the two matches are in Python strings).

| Build | Result | Time (wall) |
| --- | --- | --- |
| `swift build`, clean | Passed | 26 s |
| `swift build -c release`, clean | Passed | 2 min 23 s |
| `swift build -c release -Xswiftc -enable-testing --build-tests` | Passed | 6 min 6 s |
| `scripts/build-app.sh` (release) | Passed; 43 MB, arm64, ad hoc signature verifies | 2 min 21 s |

`Packaging/Info.plist` lints, and its three exported types match the
code's identifiers. Seven compiler warnings then (F3, F24, and two
harmless: capture warnings at `TimelineEditorSurface.swift:445`, a
`var` at `WaveformDrawing.swift:248`); ten unused results in
`KeyingTests` (harmless); ten CoreMedia low-timescale warnings per run
from `SceneReviewTests.swift:261`, on purpose.

**Tests then:** 2,716 tests in 404 suites passed three times as CI runs
them (41.5 to 43.4 s, 211 skipped in gated suites); `AMV_PYTHON` 20
passed, the helper's Python 52 passed on 3.15; `SNAPSHOT_DIR` 100 passed
(143 pictures, not yet looked at); `UI_EVENTS` failed (F1, F2), then
passed by filter (89 tests) and hung once whole (F4). The suite is now
2,724 tests and more.

**Benchmarks (release), not representative** without review projects:

| `RenderThroughputBenchmark` (16 s, 1080p, 24 fps) | Fastest s | fps |
| --- | --- | --- |
| blur, 1 at once | 2.27 | 169.0 |
| blur, export without cache | 1.95 | 196.8 |
| motion, 1 at once | 6.96 | 55.1 |
| motion, export without cache | 6.43 | 59.8 |

`EdgeTransitionsBenchmark`: `effect(at:)` 14.9 ns, `transitionFrame(at:)`
110.3 ns a frame, `TransitionFrame.key` 255.9 ns.

`UIResponsivenessBenchmark` (main thread, ms a step, median / max):
value drags 0.2 to 3.1 / under 7; step-frame 4.2 / 15.3; nudge-clip
46.7 / 57.3; zoom 15.9 / 19.4; busy-zoom 61.8 / 66.5; busy zoomed-in
zoom 100.8 / 153.1; busy zoomed-in step-frame 5.4 / 72.0 (a stall every
twelfth step). The zooms and nudges are phase 9's first suspects.

### Phase 5 (at `49447f74`)

Four read-only reviews side by side: the frame grid and seeking; edits
and transitions; retiming, keyframes and expressions; and scenes, beats
and sync. Probes were copies of the code's arithmetic and small
AVFoundation programs outside the repository. What held: frame rounding
in placement (`frameAligned`, exact at NTSC rates); Matroska timing
(B-frames, timestamp scales, AAC priming); the rough-then-exact seek
and viewer copies' frame times; beat maps computed from anchors, not
summed; song time to timeline time through retiming; Keyframing's
determinism and its refusal of hand edits; transitions' spare footage
for picture and sound alike; and scene detection's fixed defects
(`swift test --filter Scene`, 214 tests, and `BeatFittingGoldenTests`
at 0 samples' error on all four goldens). The end-to-end sync export
(`EndToEndSyncTests`, `9207e570`): numbered footage flashing white
every twelve frames and a WAV with a click on each flash's first
sample, placed at three whole-frame offsets on 24, 29.97 and 60 fps
timelines, exported as ProRes 422 and read back. Every white frame is
the numbered frame meant on the timeline frame meant, and the worst
click is 0.0 ms from its white frame at 24 and 60 fps and 0.0125 ms at
29.97 (the click's rounding to a sample), against a bound of half a
frame and 2 ms. Near the end of ten minutes (598 s, `REVIEW_SYNC_LONG=1`)
it is 0.0 ms. With the sound a frame late it fails 72 ways. Read back
with AVFoundation only: no independent prober (ffprobe) is installed on
the reviewing Mac. Run after F30, F91, F104, F106 and F110 were fixed.

### Phases 2 to 4

Phase 2 (at `ad3c3dc0`) and phase 3 (at `c23427a8`) each ran read-only
reviews side by side, one per group of the plan's items, and the fixes
were checked against the code before they were made. Phase 4 (at
`deec68d0`) ran three: saving, autosave, the lock and live reload;
identity, round trip and undo; and footage safety, with a table of every
write, move and delete in the sources, of which F71, F72, F79 and the
backup pruning (F66) were the unsafe ones. Privacy and dependency checks
in phase 3 found no network use and the logs holding error text and file
and package names, kept.

## Closed findings: for reference

Findings fixed, accepted or no longer actionable, moved here on
2026-12-01 so the ledger and the detail above hold only what is still
open. Their rows and detail are as they were when closed, grouped as
they were found; references to them elsewhere in this document still
hold.

### Closed ledger

| ID | Finding | Ph | Category | Sev | Confidence | Resolution | Fix · verification | Gate |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| F1 | Loop region's end edge couldn't be taken | 1 | usability | 5 | reproduced | fixed | `4d9e6481` · fails without | nonblocking |
| F2 | Event runs ended early and reported success | 1 | test harness | 2 | reproduced | fixed | `85a49bec` · fails without (lldb trace) | blocking |
| F3 | Convert to Path's refusal said "nil" | 1 | usability | 5 | code-verified | fixed | `98a9a862` · no test | nonblocking |
| F4 | Whole suite under `UI_EVENTS` can hang | 1 | test harness | 2 | reproduced | fixed (residual: the lost click is F5's) | `66a81c0c` · fails without (the trait's check; `EventHoldProbe` hung before, passed after); 6 whole-suite `UI_EVENTS` runs, none stalled | blocking |
| F5 | Tests that fail when the Mac is busy | 1 | test harness | 5 | reproduced | fixed (ten clean whole-suite `UI_EVENTS` runs, 2026-12-01 and 02; residual: `ViewerPipelineTests.settle`'s sleep, one shared wait) | `c23427a8`, `4bbc48cf` (deadline at the move) for `ScrubCacheTests` · fails without (gate); `4652436b` (click keys) · fails without; `9c25c4a3`, `52ed9847`, `7815ea1e`, `2839f613`, `3d0f869c`, `38781804` tests · each run under load 14; `bea594d0` hook refuses new sleeps; `87e6c04f` (a test click's press and release back to back) · fails without; 10 clean whole-suite `UI_EVENTS` runs since (PR #92); test sleeps replaced or marked real time (PR #93) | nonblocking |
| F6 | Binaries recorded SDK 15.0 | 1 | packaging | 5 | reproduced | fixed (residual F113) | `193d3e4c` (minimum 26.0) · `otool` | nonblocking |
| F7 | A clean checkout builds with no Python | 1 | packaging | 3 | reproduced | fixed | `96409e50` · tried both ways | blocking |
| F8 | A failed export lost the file it replaced | 2 | data safety | 1 | code-verified | fixed | `35d82288` · test | blocking |
| F9 | A take that couldn't be copied in was deleted | 2 | data safety | 1 | code-verified | fixed | `f2de65a3` · test | blocking |
| F10 | Outside edit marked seen under Motion Designer locks | 2 | data safety | 1 | code-verified | fixed | `d95d143a` · test | blocking |
| F11 | Stale background renders of effect inputs | 2 | export | 3 | reproduced | fixed | `7452ceb5` · fails without | blocking |
| F12 | Waveform and Audio Keys heard silenced clips | 2 | sound | 3 | code-verified | fixed | `b023f30b` · test | nonblocking |
| F13 | Beat match played a different sound track | 2 | timing | 3 | code-verified | fixed | `b8aa816e` · no test | nonblocking |
| F14 | Status lines behind the code | 2 | docs | 6 | code-verified | fixed | `14b20a60` | nonblocking |
| F15 | Logged names read as format strings | 3 | crash | 2 | reproduced | fixed | `e1d78893` · probe, no test | blocking |
| F16 | Matroska files that crash, hang or overrun | 3 | security | 2 | code-verified | fixed | `1fd07353` · tests and sweep | blocking |
| F17 | `audio.bin` start overflowed | 3 | crash | 2 | code-verified | fixed | `ca0cd751` · test | blocking |
| F18 | Edited viewer-copy index deleted any folder | 3 | data safety | 1 | reproduced | fixed | `221d4457` · fails without | blocking |
| F19 | Linked cache folder emptied | 3 | data safety | 1 | code-verified | fixed | `2305c751` · test | blocking |
| F20 | Allowed script imported code not allowed | 3 | security | 1 | code-verified | fixed (residual F124) | `d64fd738` · tests (`AMV_PYTHON` run) | blocking |
| F21 | Expressions could read terminals and home | 3 | security | 1 | reproduced | fixed | `ea881d27` · fails without (`AMV_PYTHON`) | blocking |
| F22 | Repeated IDs crashed the app | 3 | crash | 2 | code-verified | fixed | `17eb57a1` · test | blocking |
| F23 | Negative component; package repeats and delays | 3 | crash | 2 | code-verified | fixed | `1aaeaf0b`, `4a8566c8` · test, no test | blocking |
| F24 | macOS 26 deprecations; sync asset loads | 1 | structure | 6 | reproduced | fixed | `eec21854`, `4fd2294c`, `fd796561` · no test (the build has no warnings; the suite and `FrameIdentityTests` pass) | nonblocking |
| F25 | Beat Match Confirm writes over a changed map | 2 | data safety | 1 | code-verified | fixed | `30bb1a18` · test | blocking |
| F26 | Viewer handle drag puts back a stale clip | 2 | data safety | 1 | code-verified | fixed | `6361cdbd` · test (viewer event suites run) | blocking |
| F27 | No lock where `flock` is missing, only a log | 2 | data safety | 1 | code-verified | fixed | `f683cb3d` · no test (no lockless volume here) | blocking |
| F28 | Provenance rewritten after a failed read | 2 | data safety | 1 | code-verified | fixed | `eeb7eb61` · test | blocking |
| F29 | Backups ordered by name across a clock change | 2 | data safety | 1 | code-verified | fixed | `27f199a6` · test (rename case) | blocking |
| F30 | Keyframes drift on speed-ramped clips | 2 | timing | 3 | reproduced | fixed | `f42d3664` · fails without | blocking |
| F33 | Mono clip's pan dropped silently | 2 | export | 3 | reproduced | fixed | `85af3886` · fails without | blocking |
| F35 | Python console edits the wrong project | 2 | data safety | 1 | code-verified | fixed | `a1edb8c8` · fails without | blocking |
| F48 | Numbers no project has crashed on opening | 3 | crash | 2 | code-verified | fixed | `d7d4be2c` · test | blocking |
| F49 | Text runs past their words trapped | 3 | crash | 2 | code-verified | fixed | `d7d4be2c` · test | blocking |
| F50 | A timeline holding clips of itself | 3 | crash | 2 | code-verified | fixed | `d437134f` · test | blocking |
| F51 | Names made into paths without cleaning | 3 | data safety | 3 | code-verified | fixed | `c79dfff3` · test | blocking |
| F52 | Clips with a missing source dropped at load | 3 | data safety | 1 | code-verified | fixed | `361b2418` · test | blocking |
| F53 | A kernel that never ends stalls the GPU | 3 | security | 4 | code-verified | accepted risk (D8) | `4c7ab74c` · approval and recovery launch | nonblocking |
| F55 | One expressions helper for every project | 3 | security | 3 | reproduced | fixed (D9) | `6eb772dd` (calls between runs), `14f8f554` (a process per run) · fails without (`AMV_PYTHON`) | blocking |
| F56 | Non-finite expression samples | 3 | data safety | 3 | code-verified | fixed | `5996cf1a` · test | blocking |
| F57 | Helper messages buffered without limit | 3 | security | 2 | code-verified | fixed | `2d03725a`, `ee6beea1` (per run, in bytes) · test (`AMV_PYTHON` run) | blocking |
| F58 | A script's rational time has no bound | 3 | crash | 3 | code-verified | fixed | `958abd9b` · test | nonblocking |
| F60 | Confined code can stat any path | 3 | security | 5 | reproduced | fixed (D11) | `ab33f3e3` (writes), `d6e4a026` (reads) · fails without (`AMV_PYTHON`) | nonblocking |
| F61 | Python's licenses not shipped | 3 | release | 1 | code-verified | fixed | `96409e50` · CPython's own license required; `fd234411` · library notices bundled and locked, each failure made to happen; `687c23cb` · shown in the About window, test and snapshots | blocking |
| F63 | A save wrote over an outside edit not yet seen | 4 | data safety | 1 | code-verified | fixed | `667aaad6` · test | blocking |
| F64 | Saves and reloads not kept in order | 4 | data safety | 1 | code-verified | fixed | `667aaad6` · test | blocking |
| F65 | Unreadable reload marked seen, then saved over | 4 | data safety | 1 | code-verified | fixed | `667aaad6` · test | blocking |
| F66 | A renamed project's new backups deleted | 4 | data safety | 1 | code-verified | fixed | `27f199a6` · test | blocking |
| F67 | Moving the open package splits the project | 4 | data safety | 3 | reproduced | fixed (residual F123) | `d2999cb8` · test; the split shown on the code before | blocking |
| F68 | A failed Restore says nothing | 4 | data safety | 3 | code-verified | fixed | `82160372` · no test (modal alert) | blocking |
| F71 | A failed import deletes a file in the package | 4 | data safety | 1 | reproduced | fixed | `76e74035` · fails without | blocking |
| F72 | An export can replace a source media file | 4 | data safety | 1 | reproduced | fixed | `2142ee55` · test; `cb9bea9d` (stems) · fails without | blocking |
| F73 | Backups copy all media off APFS | 4 | performance | 2 | reproduced | fixed (D12) | `9cd7129e` measured; `a748def5` · test | blocking |
| F74 | Opening a folder marks and locks it first | 4 | data safety | 1 | code-verified | fixed | `82160372` · test | blocking |
| F77 | Sound-found offsets not snapped to frames | 4 | timing | 3 | reproduced | fixed | `d049d6d2` · fails without | blocking |
| F79 | Replacing a package deletes it first | 4 | data safety | 1 | code-verified | fixed | `f31e5d6b` · test | blocking |
| F80 | A take moved to a name already taken | 4 | data safety | 1 | reproduced | fixed | `77cbb811` · fails without | blocking |
| F81 | Undo past arrived analysis drops redo and loops | 4 | data safety | 1 | reproduced | fixed | `bed9243e` · fails without | blocking |
| F89 | Remembered script approval trusts a project's ID and path | D5 | security | 1 | code-verified | fixed (residual F124) | `5ab4864e` · test (`AMV_PYTHON` run) | blocking |
| F90 | External effect kernels compile without the person's approval | D8 | security | 1 | code-verified | fixed (residual F121) | `4c7ab74c` · test, snapshot | blocking |
| F91 | Rounded frame stamps show frames twice and skip others | 5 | timing | 3 | reproduced | fixed (residual F119) | `620c1ad1` · fails without | blocking |
| F92 | Tape scrub rests a tick before its frame | 5 | timing | 3 | reproduced | fixed | `909eb1d6` · fails without | blocking |
| F93 | Whole rates of 10 fps and under taken for NTSC | 5 | timing | 3 | reproduced | fixed | `59ba4470` · test | nonblocking |
| F94 | Pasted keyframes can land a tick before their frame | 5 | timing | 3 | reproduced | fixed | `fac2eb3f` · fails without | nonblocking |
| F95 | A script's split at a fraction is off the frames | 5 | timing | 3 | reproduced | fixed | `416ab9d4` · fails without | nonblocking |
| F96 | A viewer copy can be made again and again | 5 | performance | 4 | reproduced | fixed | `6c66b2ad` · test (old form shown short) | nonblocking |
| F97 | Fast scrub shows the next frame at a typed 23.976 | 5 | rendering | 5 | reproduced | fixed | `cc3c6a42` · fails without | nonblocking |
| F98 | Sound-only clips never join, so crossfades dip | 5 | sound | 3 | reproduced | fixed (residual F118) | `9a23eccb` · fails without | nonblocking |
| F99 | Detach Audio drops the fades under transitions | 5 | sound | 3 | reproduced | fixed (residual F114) | `6fc17175` · fails without | nonblocking |
| F100 | Scene-following splits land between frames | 5 | timing | 3 | reproduced | fixed | `49fe216a` · fails without | blocking |
| F101 | Two joints can overlap inside a short clip | 5 | rendering | 3 | reproduced | fixed | `61f0cf09` · fails without | nonblocking |
| F102 | A joint slip can leave a transition without footage | 5 | rendering | 3 | reproduced | fixed | `8b6ab67d` · fails without | nonblocking |
| F103 | A joint drawn beside a disabled clip | 5 | usability | 5 | reproduced | fixed | `5d8e870a` · fails without | nonblocking |
| F104 | Ramped clips' times cut down a tick | 5 | timing | 3 | reproduced | fixed | `50e32741` · fails without | blocking |
| F105 | Blend on slowed clips mixes in the next scene | 5 | rendering | 3 | reproduced | fixed | `769adb5e` · fails without | nonblocking |
| F106 | Reversed clips begin on the next shot's frame | 5 | timing | 3 | reproduced | fixed (residuals F115, F119) | `f5d438cd` · fails without | blocking |
| F107 | Export doesn't wait for running expressions | 5 | export | 3 | code-verified | fixed (residual F120) | `a7a486de` · test (the check; the alert by hand) | blocking |
| F108 | Beat Keys rewritten flat before beats load | 5 | correctness | 3 | reproduced | fixed | `ea7b1981` · fails without | nonblocking |
| F109 | Speeds outside the time-pitch range untried | 5 | export | 3 | reproduced | fixed | `51523f38` · fails without | blocking |
| F110 | Detected beats about 10 ms early | 5 | timing | 3 | reproduced | fixed (residual F116) | `8d7f131a`, `10bba6bd` · fails without | blocking |
| F111 | Beat Keys pulses late or missing between frames | 5 | timing | 3 | reproduced | fixed | `41f74dc5` · fails without | blocking |
| F112 | Held drawings and two-frame flashes cut | 5 | correctness | 3 | reproduced | fixed (residual F117) | `73a71e57` · fails without | nonblocking |
| F117 | Rescored scenes move saved projects' scene-bounded trims | 5 | correctness | 3 | reported | not actionable (owner's standing rule, 2026-12-01: no backwards compatibility, saved projects may change) | | nonblocking |
| F118 | Saved projects' cuts between sound clips now crossfade | 5 | sound | 3 | reported | not actionable (owner's standing rule, 2026-12-01: no backwards compatibility, saved projects may change) | | nonblocking |
| F119 | No frame-identity check over rates, VFR, ramps and reverse | 5 | test harness | 3 | reproduced | fixed (check built; gaps listed) | `85a061fe` · found F135–F137 | blocking |
| F123 | Writes in the moments after a move land at the old place | 4 | data safety | 3 | reproduced | fixed | `8a7cb332` · fails without | blocking |
| F124 | Scripts and the console share one interpreter for the app's life | 3 | security | 3 | code-verified | fixed (D10) | `fbda1da3` · fails without (`AMV_PYTHON`) | blocking |
| F126 | A beat timing test failed now and then | 1 | test harness | 5 | reproduced | fixed (its material made fixed) | `a6f8bae0` · 200 separate runs on seed 1 pass, 280 in all | nonblocking |
| F127 | A backup cut off leaves a hidden copy of the media | 4 | performance | 4 | reproduced | fixed | `34b7fcab` · fails without | nonblocking |
| F128 | Sound read before a file swap kept after it | 6 | correctness | 3 | code-verified | fixed | `e4806d20`, `33226c20` (thumbnails) · fails without (the guard) | nonblocking |
| F129 | The mix's render path allocates on the audio thread | 6 | performance | 4 | reproduced (`AudioThreadAllocationTests`: about 34 allocations a buffer in a release build) | fixed (residual: short unfair locks for the curves and the meter) | `e603454a` · fails without (`AudioThreadAllocationTests`) | nonblocking |
| F130 | Graph panels' key monitor and click observers never removed | 6 | performance | 5 | reproduced | fixed | `07d1d8dc` · fails without (the monitor) | nonblocking |
| F132 | A closed project's analysis and renders run on, unlocked | 6 | data safety | 3 | reproduced | fixed | `7075fa0a` · fails without (analysis); test (renders' mechanism) | blocking |
| F133 | A take recording when its project closes or the app quits is left in the temporary folder | 6 | data safety | 1 | code-verified | fixed | `8e6e1f1d` · test (the registry), not tried on screen | blocking |
| F135 | Backwards clips export frames out of order the viewer doesn't show | 5 | export | 3 | reproduced | fixed | `38fb27c1` · fails without (`FrameIdentityTests`) | blocking |
| F136 | A speed ramp's picture strays a frame from its time map | 5 | timing | 3 | reproduced | fixed | `51016f12` · fails without (`FrameIdentityTests`) | blocking |
| F137 | Footage stamped on whole ticks is read up to a quarter frame late | 5 | timing | 3 | reproduced | fixed | `2aa9beea` · fails without (`FrameIdentityTests`), test | blocking |
| F138 | Composition reads stall for good beside the whole suite | 1 | export | 2 | reproduced | fixed (residual: check still alone; the extra frame is F140) | `4a3055fa`, `15ee9156` · fail without (`BackwardsPieceTests`); probe 0 of 360 reads stall, 26 before | blocking |
| F140 | An export of a retimed clip whose length ends past its last frame writes a frame more | 5 | export | 3 | reproduced | fixed (trade-off: sound past an out-point by under half a frame) | `96044fc9`, `71a86ba4` · fail without (`RetimedLengthTests`), ffprobe; guards `ee3c054b`, `e2a326fc` | blocking |
| F134 | A microphone take in a rebuilt app gets no sound and says only "Nothing was recorded" | 10 | usability | 3 | reproduced | fixed (residual: signing, D6) | `e4bfc9ba` · test (stand-in capture), snapshot | blocking |
| F141 | An offline read whose tap runs late completes silent, and the export saved it | 6 | sound | 2 | reproduced (without the app) | fixed, then superseded: exports read no taps since `db1807aa` (F131), and the check was removed (`1fda2b4a`) | `905eed2e`, `b41ba745`, `a99378ce` · fails without (`TapFaultExportTests`, mix and movie; `AudioMixFaultsTests`, retimed) | nonblocking |
| F142 | A slowed clip's last tenths of a second export silent | 6 | sound | 3 | reproduced (without the app) | fixed (trade-off: sound cut up to 0.1 s to make room at the composition's end) | `1007d207` · fails without (`ExportReachTests`, mix and movie), `RetimedSoundFlushTests`; `d9b92506` (PR #56) ring-down cut at the clip's end, tail varied with load · fails without, alone | nonblocking |
| F143 | An export of a sped-up clip changing its pitch can stall for good | 6 | sound | 2 | reproduced | fixed | `1007d207` · `ExportReachTests` (changing pitch, mix and movie) | blocking |
| F144 | A designer's Done undoes an edit made elsewhere with its own | 4 | correctness | 4 | reproduced (test, Done's two steps in one undo group) | fixed (tried by hand in the app) | `82004e19` · fails without (`DesignerDoneHistoryTests`, `KeyframeDesignerCardTests`; `KeyframeDesignerInteractionTests` under `UI_EVENTS`, ⌘Return as a real event) | nonblocking |
| F145 | A read of the mix ending inside sped-up sound can stall for good | 6 | sound | 2 | reproduced (without the app: `RetimedRangeStallProbe`) | fixed (residual: the Apple report and a check on screen, the owner's) | `19faf4f9` · fails without (`MixReadingTests`: hung in `copyNextSampleBuffer` on the old read); the probe ends for every mapped range; `c3c38b0d` reads on where the cut can't be made · fails without | nonblocking |
| F146 | A slowed clip whose silence can't be written ends its read early | 6 | sound | 3 | reproduced | fixed | `07e1d142` · fails without (`RetimedSoundFlushTests`; `ExportReachTests`' slowed MP3 cases, one run) | nonblocking |
| F147 | Sped-up sound from a compressed file stalls the read and export, from a speed falling with its sample rate (5.5× at 8 kHz) | 6 | sound | 2 | reproduced (without the app: `scripts/retimed-stall-repro.swift`) | fixed (trade-off: a decoded copy of the whole file, made on first use) | `15254e41` · fails without (`ExportReachTests`, 3,200% from AAC, movie; `SpedUpPlaybackTests`, silent in the viewer), `DecodedSoundCopiesTests` | blocking |
| F148 | A test run that hangs before any test has finished is never stopped | 6 | test harness | 3 | reproduced | fixed | `bd8547a1` · fails without (`RunnerHangProbe`: the old runner still going at 90 s, no test in its log) | nonblocking |
| F150 | A commit goes through untested when the commit hook's run ends without a verdict | 6 | test harness | 3 | reproduced (once) | fixed (residual: a sleep past the hook's timeout, F151) | `9ad8a96b`, `576b084e`, `2748845e` · tried by hand (`RunnerHangProbe` past a 60 s deadline, TERM and KILL to the hook, a normal pass) | nonblocking |
| F151 | A commit can still go through untested when the Mac sleeps past the commit hook's timeout | 6 | test harness | 3 | suspected (from F150's power log) | not actionable (the owner, 2026-12-01: no longer an issue; the runner keeps the Mac awake and restarts a run it slept through) | runner's `caffeinate` and restart · tried with a stand-in sleep mark | nonblocking |
| F153 | A clip in another color space than its timeline's was drawn and exported wrong | 7 | rendering | 3 | reproduced (`ColorConversionProbe`) | fixed | `da021c13` · fails without (`RenderingChecksTests.f153AClipIsConvertedToItsTimelinesColors`) | blocking |
| F154 | With some package effects, an export differs from what its own compositor draws and the viewer shows | 7 | rendering | 3 | reproduced (`ViewerAgainstExportProbe`) | not a defect (the codec's loss) | `RenderingChecksTests.anExportWithChromaticAberrationLosesOnlyWhatProResDoes` holds the export to ProRes alone | nonblocking |
| F155 | Footage with pixels that aren't square was drawn as if they were | 7 | rendering | 3 | reproduced (`GeometryProbe`) | fixed | `23c06be2` · fails without (`RenderingChecksTests.f155NonSquarePixelsAreDrawnAtTheirShape`, `.nonSquarePixelsKeepTheirShapeInACopyAndConformToTheirShownSize`) | blocking |
| F156 | Feedback, Slit-Scan and Flow Smear drew nothing in a real build | 7 | rendering | 2 | reproduced (`MomentsProbe`) | fixed | `9dc566b2` · fails without (`RenderingChecksTests.anEffectReadingOtherMomentsChangesTheFrameAndASeekDrawsItTheSame`) | blocking |
| F157 | Frames an export drew came out shifted when the source was tagged otherwise than the timeline | 7 | rendering | 3 | reproduced (`MomentsProbe`, `TransitionsProbe`) | fixed | `da021c13`, with F153 · fails without (`RenderingChecksTests.f157AnExportOfAClipWithTrailsIsWhatItsCompositorDraws`) | nonblocking |
| F158 | Copies of a clip at earlier moments made the export longer than its timeline, ending in black | 7 | rendering | 3 | reproduced (`MomentsProbe`) | fixed | `1f1cf701` · fails without (`RenderingChecksTests.f158AnExportWithCopiesFromOtherMomentsIsAsLongAsItsTimeline`) | blocking |
| F159 | Reads of video files stalled for good together | 7 | hang | — | reproduced (`ConcurrentReadStallProbe`) | not a defect in the app (only with the cooperative pool held full, which the app's reads can't reach) | `9526e742` (the probe) | nonblocking |
| F160 | Tests read video on the cooperative pool, so parallel tests could fill it and stall a run on a Mac with 8 cores | 7 | test infrastructure | 4 | inferred (F159's measurement, the run's width of 8) | fixed | `1581677e` · fails without (`OffPoolTests`, `POOL_HOLD=1`, run alone) | nonblocking |
| F162 | A Matroska file's open-GOP keyframes were full sync samples, so reads starting after one failed: renders of that stretch failed and the viewer went black or stalled after a seek | 7 | rendering | 2 | reproduced (a real 10-bit H.264 MKV) | fixed, then again for F214 | `0c795944` (PR #96) · fails without (`OpenKeyframeMovieTests.everyFrameOfAnOpenGOPMatroskaFileIsReached`) | blocking |
| F166 | Scrub reads of retimed sound stalled for good again, F145's fix with them, and with other reads or decoding beside them even reads it didn't cover; every `MixReadingTests` run hung | 6 | sound | 2 | reproduced (`19faf4f9` itself stalled; `RetimedRangeStallProbe`, `MixReadingTests`) | fixed (residual: the cause on this Mac unknown, the Apple report) | `b52372d1`, `82410f7a`, `c5a81684` (PR #95) · fails without (`MixReadingTests` hung every run; `RetimedScrubSoundTests`) | blocking |
| F164 | Retimed clips with trims in nanoseconds end nanoseconds off a frame, so a clip dropped on that frame pushes the rest one on, or a frame shows no picture | 5 | timing | 3 | reproduced in a real project (`ProjectStore.load`, frames with no picture; a drop pushed a frame) | fixed (edits too, since: `RetimedEdgesMeetTests`) | `1463eadd`, `66b92430` (PR #100) · fails without (`NanosecondTrimLengthTests`) | nonblocking |
| F165 | A transition can't join a retimed clip | 5 | editing | 5 | code-verified (`isJoinable`, by design) | fixed | `7a0036ac` · fails without (`RetimedJointTests`, `RetimedJointCompositionTests`) | nonblocking |
| F167 | The Import panel offered SVG files, which failed as unreadable | 7 | import | 4 | reproduced (ImageIO finds no image in an SVG) | fixed | `aadf8a0c` · `SVGReaderTests`, `SVGDrawingTests` | nonblocking |
| F168 | An adjustment reaching part of the way down adjusted the layers a lower adjustment in its reach held past it | 7 | rendering | 3 | reproduced (`AdjustmentDrawingTests.anAdjustmentReachingPastAnotherStopsAtItsOwnLayer`) | fixed | `37ef1fd9` · fails without (that test) | nonblocking |
| F169 | An Opacity above a look was applied after it, so looks that don't scale with alpha drew a different picture | 7 | rendering | 3 | reproduced (`CompositingOrderProbe`: 7 shipped looks, up to 0.6) | fixed | `9baed786` · fails without (`CompositingOrderTests`) | nonblocking |
| F182 | ProRes copies and background renders ran the disk to its last byte, and saves of the project on it failed | 9 | data safety | 1 | reproduced (`CacheSpaceProbe`, on a disk image) | fixed | `99633ae1` · test (`aCopyTheDiskHasNoRoomForWaitsUntilItHas`, `aDiskAlmostFullIsLeftItsReserve`); the probe fails without | blocking |
| F185 | Clip rims shaded on the CPU, a third of a zoom with 300 clips | 9 | performance | 4 | reproduced (sampled; `UIResponsivenessBenchmark`) | fixed | `8e12f731` · measured, no test | nonblocking |
| F186 | Repeated looks in a row multiplied their work: 10.8 s a frame at 4K, 20 GB at the peak | 9 | performance | 2 | reproduced (`LimitsProbe`) | fixed | `78b14381` · fails without (`RepeatedLooksTests`) | nonblocking |
| F183 | A warning that memory is low didn't reach the largest picture caches | 9 | performance | 4 | reported (read) | fixed | `379f90f3` · test (`MemoryWatchTests`) | nonblocking |
| F184 | Decoded copies of sound were never deleted | 9 | performance | 4 | reported (read) | fixed | `c4828bd3` · test (`SoundCopyStoreTests`) | nonblocking |
| F189 | Stepping frames zoomed in stalled up to 90 ms as the timeline scrolled, as at phase 1 | 9 | performance | 4 | reproduced (`busy-zoomed-in-step-frame`, every run) | fixed | `74f9e864` · `TimelineRowCullingTests`, `ClipBlockEqualityTests` | nonblocking |
| F190 | Looks drawn from a picture exactly 16,384 pixels a side, as an 8K frame's is with its margins, took 74 to 140 GB a frame | 9 | performance | 2 | reproduced (`LimitsProbe`, one case a process) | fixed | `8270b6e5` · measured; test of the size kept (`RepeatedLooksTests`) | nonblocking |
| F192 | The first press after the first zoom or scroll was mapped as before it: a pen point landed 170 and 60 pixels from the click | 9 | correctness | 3 | reproduced (`PenInteractionTests`, every run; also on `main` at `45968b19`) | fixed | `5cfaecdb` · fails without (`whatMapsAtFitHearsOfTheFirstChange`, `aScrollAndAZoomBetweenPointsLeaveBothOnThePicture`) | nonblocking |
| F193 | Paused, a frame that took over a quarter of a second to draw never showed: the viewer stayed on the one before | 9 | correctness | 2 | reproduced (`PlaybackBenchmark`, 4K with heavy looks; traced) | fixed | `3ce5ab35` · fails without (`PausedPicturePrerollTests`) | nonblocking |
| F194 | Core Image drew heavy looks in tiles: 1.3 s a 4K frame with three looks, and nothing within 5 s with three such layers | 9 | performance | 2 | reproduced (`PlaybackBenchmark`) | fixed up to 5K (residual: 6K and 8K frames are still drawn in tiles, up to 25 s each) | `9fb65d2b` · measured; `FrameContextTests` for what it falls back on | nonblocking |
| F195 | A clip 640 pixels wide or less was drawn with parts repeated and others missing over a heavy look in a large frame, in exports too | 9 | correctness | 1 | reproduced (3200 wide and up with Light Rays, 8K with Glow and Surface Blur) | fixed | `060f019c` · fails without (`aSmallSourceIsWholeInAFrameDrawnInTiles`) | blocking |
| F196 | Opened for the first time, a project of 400 files took 5 to 6 s to show its first frame, behind a backdrop read for every clip waiting for its copy | 9 | performance | 2 | reproduced (`OpeningBenchmark`; sampled) | fixed | `ba7e3bff` · fails without (`onlyTheClipCoveredHasItsBackdropRead`); measured | nonblocking |
| F197 | The clip the viewer was covered for was copied in its turn, after every one before it in the project | 9 | performance | 3 | reproduced (the order copies were made in, in the editor) | fixed | `0cfa1204` · fails without (`theClipShownIsCopiedFirst`) | nonblocking |
| F198 | Opening read media files one at a time, and went through the whole project for each file's saved analysis | 9 | performance | 4 | reproduced (`OpeningBenchmark`) | fixed (residual: 0.5 to 0.7 s of the main thread making 320 to 400 clips' views) | `eb1a9e88` · measured; `SeveralAtOnceTests` | nonblocking |
| F199 | Finding the cuts of a 24-minute episode took 88 s, waiting for the asset reader to shrink one frame at a time | 9 | performance | 3 | reproduced (`EpisodeBenchmark`) | fixed (35 to 48 s) | `d3f48a57` · measured; the same scores (`FrameShrinkingTests`) | nonblocking |
| F200 | Waveforms, beats and the envelopes that align a replacement ran late over a long video: by its end, up to a quarter of a second | 9 | correctness | 2 | reproduced (`EpisodeBenchmark`; clicks every 10 s) | fixed (residual: beats and envelopes already saved) | `abc527f7` · fails without for waveforms and envelopes (`aVideosSoundKeepsTime`); beats measured | nonblocking |
| F201 | The sound a Waveform effect heard was kept whole for as long as the app ran, unbounded, through memory warnings and replacements: 1.7 GB after a session trying songs | 9 | performance | 3 | reproduced (`LongSessionProbe`) | fixed | `221af60e` · fails without (`WaveformAudioMemoryTests`); measured | nonblocking |
| F202 | Playing cancelled the viewer copy under way, which started over after: a take longer to copy than the pauses between plays was never copied | 9 | performance | 3 | reproduced (`BackgroundYieldProbe`) | fixed | `d980d3fa` · fails without (`ViewerCopiesTests.playingHoldsTheCopyUnderWay`); measured | nonblocking |
| F203 | A song that measures over full scale once mixed to one channel ended the app on being added, and again each time its project was opened | 9 | crash | 5 | reproduced (the owner's project; a loud stereo file) | fixed | `976f229d` · crashes without (`AudioEnvelopeTests.aSongLouderThanFullScaleIsMeasured`) | blocking |
| F205 | With a whole episode in view, 1,200 clips, a zoom step took over a second and a nudge a quarter; a click on a clip a few points wide picked the one beside it, and the blade missed it | 9 | performance | 3 | reproduced (`UIResponsivenessBenchmark`, its `episode` scenarios) | fixed | this entry's commit · fails without (`ClipSliversEventTests`) | nonblocking |
| F206 | A parameter keyed at every frame of an episode stalled the keyframe graph: 148 ms a scroll step, 173 an edit | 9 | performance | 4 | reproduced (`InterfaceScaleBenchmark`, 34,560 keyframes) | fixed | this entry's commit · test (`KeyframeGraphCullingTests.thinningKeepsEachColumnsReach`) | nonblocking |
| F207 | Each row of a long clip's filmstrip searched the whole strip for its part of every use: 25 ms a trim step with 600 uses; in the grid of scenes, 43, and 31 to 36 a scroll step | 9 | performance | 5 | reproduced (`InterfaceScaleBenchmark`) | fixed | this entry's commit · test (`FilmstripLayoutTests.aRowsPartOfAStretchIsTheStripsInThatRow`; the grid, `ClipsTabModelTests.scenesFindTheirUsesAmongMany`, `aRowIsDrawnAgainOnlyForWhatItShows`) | nonblocking |
| F208 | Every edit asked the file system about a video once for each clip of it, and searched the whole layer for the clip before each: a quarter and an eighth of a nudge among 1,200 clips | 9 | performance | 4 | reproduced (`UIResponsivenessBenchmark`, `episode-nudge-clip`, sampled) | fixed | this entry's commit · `TransitionSceneTests.aWayOutAloneAtACutIsRemovedToo` guards the shortcut | nonblocking |
| F191 | `playGoesOnThroughTheScenesAfterIt` could miss a scene of 0.4 s on a busy Mac | 9 | tests | 6 | seen once (`run-20261215-235902.log`), not reproduced alone (5 runs) | fixed | this entry's commit · `BrowserSkimTests.theTargetIsTheScenePlayIsIn` fails with the scenes' starts taken wrongly | nonblocking |
| F209 | A new item was prerolled while the frame it was sent to was still being decoded, and the paused viewer could keep that frame half decoded, parts of others in it | 6 | correctness | 2 | reproduced (`CancellationStress`; 3 of 240 frames of an H.264 file Apple's encoder wrote, in a bare `AVPlayer` too) | fixed | this entry's commit · fails without (`NewItemPrerollTests`) | nonblocking |
| F211 | An edit landing as the playhead moved left the viewer on the frame before the move, and put the playhead back there | 6 | correctness | 2 | reproduced (`CancellationStress`, now and then; every time in a test) | fixed | this entry's commit · fails without (`MovesDuringSwapTests`) | nonblocking |
| F212 | Now and then a seek never finished, and every move after waited behind it: the viewer stood still until an edit swapped its item | 6 | correctness | 2 | reproduced (7 of 900 seeks in a bare `AVPlayer` prerolled between them, none of 900 without) | fixed | this entry's commit · fails without (`UnfinishedSeekTests`) | nonblocking |
| F213 | An edit of values during a seek drew the frame being left again, and kept it for the next edit to draw from | 6 | correctness | 3 | reproduced (`CancellationStress`, once in 1,124 rounds; every time in a test) | fixed | this entry's commit · fails without (`UnfinishedSeekTests`) | nonblocking |
| F210 | In an MP4 or QuickTime file whose H.264 is open GOP as ffmpeg writes it, most frames after an open keyframe couldn't be sought to, rendered or read: no picture there, or a wrong one | 6 | correctness | 2 | reproduced (113 of 240 frames of a made file, by the player, the image generator and the reader alike) | fixed | this entry's commit · fails without (`OpenKeyframeMovieTests`) | nonblocking |
| F214 | In a Matroska file whose H.264 is open GOP, frames after open keyframes were still lost since F162 | 7 | rendering | 2 | reproduced (129 of 237 frames tried of a made file) | fixed | this entry's commit · fails without (`OpenKeyframeMovieTests.everyFrameOfAnOpenGOPMatroskaFileIsReached`) | nonblocking |
| F34 | A Matroska file that changed was read through its old reference movie when a new one couldn't be made | 2 | export | 3 | reproduced | fixed | this entry's commit · fails without (`MissingFileTests.aChangedMatroskaFileIsNeverReadThroughItsOldMovie`) | nonblocking |
| F75 | A file that went while the project was open played no gap in the viewer, and an export ended without naming it | 4 | export | 3 | reproduced | fixed | this entry's commit · fails without (`MissingFileTests`) | nonblocking |
| F76 | A Matroska file offline at opening stayed unreadable once back, which stopped the viewer's whole build | 4 | export | 3 | reproduced | fixed | this entry's commit · fails without (`MissingFileTests.aMatroskaFileOfflineAtOpeningPlaysOnceItIsBack`) | nonblocking |
| F216 | An offline file played at another speed, or by an effect's input, stopped the viewer's whole build instead of leaving a gap | 4 | rendering | 3 | reproduced | fixed | this entry's commit · fails without (`MissingFileTests`) | nonblocking |
| F78 | A replacement file was checked against the clips as they were before its analysis, and not for the footage past cuts that transitions play | 4 | correctness | 3 | reproduced | fixed | this entry's commit · fails without (`ReplacementRangesTests`) | nonblocking |
| F215 | After a replacement that starts earlier or later, the footage was taken to end where the new file's length says, off by the offset: for trims, transitions' spare footage, whole clips placed and effects' inputs | 4 | timing | 3 | reproduced | fixed | this entry's commit · fails without (`ReplacementRangesTests.aShiftedReplacementEndsWhereItsFootageDoes`) | nonblocking |
| F217 | A window closed while its project loaded kept the project locked until the app quit, so it was "already open" with no window to show for it | 4 | usability | 2 | reproduced (the owner's app, 2026-12-19) | fixed | this entry's commit · fails without (`OpeningProjectTests.closingWhileAProjectLoadsLetsItGo`) | nonblocking |
| F219 | The app couldn't be quit with the start sheet up, which stays until a project is chosen: only Force Quit was left | 4 | usability | 2 | reproduced (the owner's app, 2026-12-19: AppKit logged "App termination blocked by modal sheet") | fixed | this entry's commit · fails without (`OpeningProjectTests.theAppCanQuitFromTheStartSheet`) | nonblocking |
| F221 | A project asked for again while it was opening was said to be already open, naming the app itself, and then opened; the start sheet showed no sign that it was loading | 4 | usability | 3 | reproduced (`OpeningProjectTests.askedForAgainWhileItOpensAProjectOpensOnce`; seen by the owner, 2026-12-19) | fixed | this entry's commit · fails without | nonblocking |
| F82 | A copied clip's Keyframing effects were taken for edited by hand, so a change to what they read asked whether to keep the edits rather than making the keyframes again | 4 | correctness | 3 | reproduced (`KeyframingTests.aCopysKeyframesAreItsOwn`) | fixed | this entry's commit · fails without | nonblocking |
| F83 | A duplicated timeline's effects went on following the original's layers and clips: their beats, their sound and what expressions read | 4 | correctness | 3 | reproduced (`TimelineTreeTests.aDuplicatedTimelinesEffectsFollowItsOwnLayers`) | fixed | this entry's commit · fails without | nonblocking |
| F84 | A video used only as a matte wipe's matte wasn't counted as used: removing it wasn't asked about, Find All was disabled, and a clip pasted into another project came without it | 4 | correctness | 3 | reproduced (`ItemUsesTests.aMatteWipesVideoIsUsed`) | fixed | this entry's commit · fails without | nonblocking |
| F85 | A script whose changes the project refused at the end was reported as having made them, and its name went to the next edit's undo step | 4 | data safety | 3 | reproduced (`ScriptRunnerTests.aRunRefusedAtTheEndSaysSoAndNamesNothing`) | fixed | this entry's commit · fails without | nonblocking |
| F220 | A matte wipe whose video was missing, or couldn't be read, exported as noise, unannounced | 4 | correctness | 3 | reproduced (`MatteMapsTests.aMissingMapStopsAnExportByName`) | fixed | this entry's commit · fails without | nonblocking |
| F171 | Two exports to one file, one spelled through a linked folder, weren't told apart, and the second replaced the first's file | 8 | data safety | 3 | reproduced (`ExportDestinationsTests.theSamePlaceThroughALinkedFolderConflicts`) | fixed | `fe5ce8e7` · fails without | nonblocking |
| F172 | A WAV Mix saved in a waiting stems export's folder under a stem's name was let in, and stems over a waiting mix too | 8 | data safety | 3 | reproduced (`ExportWindowTests.aMixAndAStemOfTheSameNameAreRefusedEitherWay`) | fixed | `e1b3daef` · fails without | nonblocking |
| F174 | An export could be saved over an earlier file of a replaced media item, which the project kept to point back at | 8 | data safety | 5 | code-verified (`refuseMediaFile` reads `url`, not `previousPaths`) | fixed (the owner's decision, 2026-12-12: replacing is final) | `33f9615d` · `ProjectHistoryTests.undoKeepsAReplacedFile` fails without | nonblocking |
| F176 | An export failing on a full disk, a folder without permission or a disk taken away said nothing to act on ("Disk Full", Core Audio's -40 and -54, "The operation could not be completed") | 8 | usability | 3 | reproduced (`ExportFaultProbe`, on disk images) | fixed | `ff5b1d86` · the probe fails without; `ExportFileTests` | nonblocking |
| F177 | A missing font or media file was found only after a movie's clip copies and mattes were made, and a job queued with one was accepted | 8 | usability | 4 | reproduced (`ExportWindowTests.aMissingFileIsSaidAtExport`, `aFileGoneWhileWaitingEndsTheJobBeforeItsExport`) | fixed | `759aa46f` · fails without | nonblocking |
| F178 | A ProRes 4444 export was written opaque, transparency blended onto black, which nothing documented | 8 | export | 4 | measured (`ExportOutputTests`, read back with ffmpeg) | fixed: kept if and only if ProRes 4444 and Keep transparency, alpha straight | `da4721b9` · `ExportOutputTests.aProRes4444KeepsTransparencyWhenAsked` | nonblocking |
| F179 | A mastered mix's true peak could pass full scale: samples were held at −1 dBFS, and a worst case reached +1.6 dBTP between them | 8 | sound | 3 | measured (`SoundOutputTests`, 4× oversampled) | fixed: true-peak limiter at −1 dBTP, report tells a shortfall | `3e6b5f38` · `SoundOutputTests.aMasteredMixsTruePeakIsHeld`, `TruePeakTests` | nonblocking |
| F173 | A destination that is a media file was refused only when the job's turn came, and a media file of another export's project not at all | 8 | data safety | 3 | reproduced (`ExportWindowTests.aMediaFileOfTheProjectIsRefusedBeforeItIsQueued`, `aMediaFileAnotherExportReadsIsRefused`) | fixed | `e1b3daef` · fails without | nonblocking |
| F170 | At Half and Quarter the viewer's picture was fitted inside the box the handles are drawn round, narrower or shorter for frame sizes the even rounding bends | 7 | viewer | 4 | code-verified (the layer's `.resizeAspect` against `reducedSize`: 320×181 at Quarter is 80×46, 1.6% narrower) | fixed | `e62abe39` · `ViewerDisplayGravityTests` | nonblocking |
| F237 | Whole builds of a timeline drew other frames than they should, in one CI run of several | 7 | timing | 2 | single frames reproduced on the development Mac under load: AVFoundation loses a decoded frame; CI's whole builds seen once | accepted risk (the owner, 2026-12-25): macOS's own fault, and clips are read from ProRes copies, which weren't seen to lose any | `FrameShiftProbe`, with `FRAME_SHIFT_WORKERS=12` | nonblocking |

### Phase 1
**F4 — The whole suite under `UI_EVENTS` can hang.** *(fixed in
`66a81c0c`, PR #65)* *Expected:* every
run ends with a summary. *Observed:* one of two full runs after F2's
fix stopped finishing tests about 31 s in and was still stuck 15 minutes
later: five event tests waited on the event lock (one held it), and
`WaveformTests.theSpectrogramShadesItsCellsAndIsEmptyInSilence` never
finished; two `RenderCacheTests` timed out alongside. Event suites by
filter, and the suite without `UI_EVENTS`, never hung. *Lead, not
diagnosis:* the spectrogram reads sound through `WaveformAudio`, whose
synchronous asset loads are deprecated (F24). *Read against the code
(2026-11-29), weakening that lead:* the spectrogram test never reaches
AVFoundation: its fixture hands `WaveformAudio` the samples (`store`)
under a `/dev/null/…` URL of its own, so `decode` and its synchronous
loads don't run for it, and F24's move to `load(_:)` can't be said to
fix this test. Nor were the waiters holding threads: `EventTestLock` is
an actor whose waiters suspend on continuations, so the five queued
event tests cost the cooperative pool nothing. And the pool was still
running work, since the two `RenderCacheTests` reached `waitUntil`'s
120 s limit, which takes a free thread to notice. What did not reach a
limit is the holder: an event test is on the main actor and its waits
end after 120 s too, so one still holding the lock 15 minutes on points
at the main thread, blocked or never coming back to it, which a sample
of the main thread would show. The spectrogram test is synchronous and
not on the main actor, and draws nothing with AppKit (`WaveformDrawing`
builds `CGPath`s, with no context, text or hop to the main thread), so
it can't be in a lock order with the main thread's event handling; a
sample shows its thread wherever it is stuck. The runner now adds to
the unfinished tests the lock's holder (`EventTestLock` logs each test
that takes and lets go of it), whether the main actor still answered
(`MainActorWatch`, on only under the runner, says when it hasn't for
3 s, 6 s, 12 s and so on) and the front app. Look first at the main
thread in the sample: a tracking loop under `mouseDown:` waiting for a
mouse-up that went elsewhere, a modal session or a semaphore. Recurrence
runs go under `caffeinate -d -u` with the Mac left alone, so a stolen
focus is told from a hang of the suite's own. *Since:* two whole-suite
`UI_EVENTS` runs through `scripts/run-tests.sh` at `ccdb6ea7` passed
(2,749 tests, 81 s each), so the hang is intermittent or was disturbed
by fixes since (F5's pacing among them). Nor did 28 more at
`c98b3d93` (2026-11-29, an hour, load not recorded), run without the
holder, watch and front app above, which weren't on `main` yet; four
failed, on suites the event lock didn't keep out (F5). Nor did ten at
`9c66dc51` with all three, where `MainActorWatch` never reported the
main actor silent for 3 s. *Next:* run whole-suite event
runs through the runner (`STALL_SECONDS=60`) until it recurs; its
samples and unfinished list are the diagnosis to take before any change
to `WaveformAudio`. Until then run event suites by filter, as AGENTS.md
now says. *Not a gate on other work:* phase 6 and F24's move to `load(_:)`
go ahead. Runs are bounded and recorded: each batch of whole-suite
`UI_EVENTS` runs names its commit, its count of runs, the Mac's load
during them (`uptime` before and after) and keeps `build/test-logs`.
The ten runs at `9c66dc51` didn't keep theirs: they ran in a worktree,
whose `build/test-logs` went when the worktree was removed. What is
known of them is what is written here and in F5 and F126 (counts,
failures with their lines, the beat errors); the 28 at `c98b3d93` are
kept. A batch run in a worktree has its logs copied into the main
checkout's `build/test-logs` before the worktree is removed.
Before F24 changes `WaveformAudio`, a checkout of the commit before it
is kept to try for the hang; F24's change isn't to be said to fix F4
without a capture showing why.
*Captured and fixed (2026-12-01, `66a81c0c`, PR #65).* Recurrence
runs went through `scripts/run-tests.sh` one at a time, each started
only once the Mac had been idle five minutes with no other test run
going, and each recorded with its commit, load, idle time after and
front app (`build/test-logs/f4-batch-20261201.tsv`, every run's logs
beside it). At `37ca470d` the third run stalled on an untouched Mac
(load 4.1, idle 787 s after a 122 s run; `hang-20261201-113435-*`):
`aClickSelectsWithTheArrowAndCutsWithTheBlade` held the event lock,
twelve more event tests had started and queued behind it, and nothing
had finished for 60 s. The main thread was idle in its run loop (2,264
of 2,375 samples in `mach_msg`, the rest a leftover viewer's display
timer) and `MainActorWatch` never reported it silent: no tracking
loop, modal session or semaphore. That capture couldn't tell a hang
from a long wait, since its `STALL_SECONDS=60`, as *Next* above asked,
is under `Waiting.limit` (120 s). At `STALL_SECONDS=300` the third run
(`run-20261201-114400`) showed it: the same test lost its first click
(`ClipBlockInteractionTests.swift:115`, "the click to be heard") and
failed at its 120 s limit, the run then finishing (246 s against
145 s), and three event tests queued behind it failed their one-minute
`.timeLimit` without having run. The stall, as distinct from the lost
click: `EventsOneAtATime` waited for `EventTestLock` inside a started
test, and a started test holds one of the run's eight parallel places,
so with seven queued nothing else ran until the holder ended. A scratch
Swift Testing package at width 2 showed a test waiting on such a lock
keeping its place (20 unrelated tests waited out a 6 s holder), and a
`.serialized` parent suite not doing so. The first capture fits: one
holder, five waiters and two `RenderCacheTests` make eight. Every event
suite is now declared inside `@Suite(.serialized) enum EventSuites`,
and the trait fails an event test declared outside it (fails without:
all six `EscapableDragTests` on the old layout). `EventHoldProbe`
(`EVENT_HOLD_PROBE=90`, whole-suite `UI_EVENTS`, `STALL_SECONDS=60`)
was stopped as hung on the old layout (36 tests unfinished,
`hang-20261201-115052-*`) and passed with the fix (3,017 tests, 202 s).
Six whole-suite `UI_EVENTS` runs at the fix (`STALL_SECONDS=180`, load
4.6 to 5.9, input during runs 3 to 6) had no stall; in one the click
was lost again and 251 other tests finished during its wait. Closed by
the owner on that evidence, short of the 20 runs planned (two of the
six runs before the fix had stalled). Not explained: the first
capture's 15 minutes, longer than any one wait; event tests each
losing a click and waiting out their limit in turn would do it, but
none was seen. A hang outlasting every wait is still sampled by the
runner. The lost first click is F5's. Left: `STALL_SECONDS` defaults
to `Waiting.limit`, so a wait running out when nothing else is left to
finish can be stopped as a hang rather than fail; recurrence runs want
it above 120 s. The checkout kept from before F24's change to
`WaveformAudio` is no longer needed for this.

**F5 — Tests that fail when the Mac is busy.** *(closed 2026-12-02, PRs #56, #67, #92 and #93)* *Expected:* results
independent of load. *Observed:* `ScrubCacheTests`' fast drag failed in
every full run at load 6 (fixed, `c23427a8`: pacing on a clock the test
drives); still open: `ViewerFramingRedrawTests.thePictureFollowsAScrollAtOnce`
(66), `ClipBlockInteractionTests.aClickSelectsWithTheArrowAndCutsWithTheBlade`
(99, 107) once under `UI_EVENTS`, and three `PlaybackSkimTests` that
pace on real time. In phase 5's full runs at load 8 to 14, once each and
passing on the rerun: `AssetAnalysisTests.aReadThatFailsIsTriedAgainRatherThanAnalyzedOver`
(a 50 ms sleep) and `TapeScrubTests.theTapeRunsAtTheSpeedAskedAndComesToRest`
(a real audio engine against sleeps). *Next:* the same clock for
skimming's preroll waits, and for these two.
*Seen again (2026-11-30, the pre-commit hook's whole-suite runs, load
average 5 to 8, each passing alone at once after):* `ScrubCacheTests`'
fast drag timed out waiting for the player to land twice
(`ScrubCacheTests.swift:35`), though paced on its own clock since
`c23427a8`, so its landing still waits on real time somewhere; and,
once each, an `ExportReachTests` movie at twice speed (F142) and a
`BackwardsPieceTests` case (F138), both recorded at their findings.
*Lead (read, not yet tried, 2026-11-30):* not real time but a race with
the test's clock. Each move's `PlaybackModel.show` makes a landing
`Task` that sleeps `ScrubPacing.rest` on the pace clock, and the
`ManualClock`'s `sleep(for:)` sets its deadline when that task body
first runs, not when the move is made. The test advances the clock by
`rest` after its last move with one `Task.yield()` between, so a
landing task the main actor reaches only after that advance sleeps
until 100 ms past a clock that never moves again: the wait runs to its
120 s limit, as both failures did (125 s), rather than landing late.
`restingPreroll` sleeps the same way. *Next:* a clock that holds back a
sleeper's registration, to make the failure happen every time; then
take the deadline at the move (`sleep(until:)` from `show`), which
would also keep a slow task start out of a real landing, or have the
test wait for a registered sleeper before advancing, or both. Put to an
outside model with the code in the remedies brief's F5 page.
*Confirmed and fixed (2026-11-30), with the outside model's review:*
the deadline was taken late not on the main actor but after the pace
clock's nonisolated sleep hopped to the cooperative pool, which load
saturates, so no `Task.yield()` could order it. `PaceClock` now only
sleeps until a deadline, an exact `Duration` (a `Double` 0.23 + 0.1
misses 330 ms), that `show` and `drainSeeks` take when they ask
(`4bbc48cf`); `ViewerPipeline`'s debounce likewise (`a0d063f5`). The
fast drag now holds every sleep at a gate until the rest has passed: on
the old code it timed out every time (120.45 s), and passes with the
fix. No wait for registered sleepers was added; `ManualClock` already
drops a cancelled one. The rest of the review, each test run beside 14
busy processes unless said: `PlaybackSkimTests`' three drags step a
`ManualClock`, the preroll's wait moving it on as it polls, and play
after a fast drag checks only that the player reached the drag's end
(6 of 6, `9c25c4a3`); the failed-read test sets a clock its automatic
retry never reaches, after a 1.2 s pause standing in for load failed it
every time without one (`52ed9847`); the framing tests wait for the
picture to be drawn zoomed, then moved 40 points, rather than 0.3 s (5
of 5, `2839f613`; likely cause, a reading taken mid-zoom, not
confirmed); the Escape tests count listeners from where each began
(`7815ea1e`). The tape's speed (`38781804`): its position is the render
thread's, read with the clock, so a late reading didn't skew it, but a
500 ms sleep from 3 s stretched past 1.5 s ran the tape into the start,
where it stops, and read slow (likely, the message wasn't kept); it
now runs from 5.5 s for a second of the timeline, not a time (6 of 6
under load), with no need for the engine's render time the review
suggested. A lint against every `Task.sleep` in tests still has many
legitimate users to sort first; the
commit hook now refuses new ones instead (`bea594d0`) and runs the
suite through `scripts/run-tests.sh`, keeping its log. The second
review asked whether counting Escape's listeners from a test's start
closes the race; it does for these tests: each is synchronous on the
main actor and sends no events, and every change to the count is the
main actor's, so a drag in flight at a check was in flight at the
start. The rules the review proposed, followed above: a deadline is taken by the
caller, in the isolation that owns the pacing; `Task.yield()` never
orders work across an executor hop; tests wait on conditions, not time;
a negative is checked after the positive event that bounds it; a test
reading process-wide state counts from where it began or runs alone
with what writes it.
*Merged (2026-11-30, PR #56), after three rounds of outside review:*
every test in F5's list is fixed (the tape scrub's too, `38781804`),
with a click bug users could hit (keys read after the click,
`4652436b`), and F142's export tail, which varied with load, cut at the
clip's end (`d9b92506`). The commit hook now runs the suite through the
runner and keeps its log. *Next:* whole-suite runs through the hook and
`UI_EVENTS` batches as they come; F5 closes when ten whole-suite runs
under ordinary load show none of these, and any new one gets the same
treatment (a condition, a manual clock with the deadline at the call,
or a count from the test's start).
*Not load, three of them (2026-11-29):* 28 whole-suite `UI_EVENTS`
runs at `c98b3d93` (an hour, load not recorded; none hung, F4) failed
four times: `aClickSelectsWithTheArrowAndCutsWithTheBlade` twice (99
and 107, then 106), `EscapableDragTests.theButtonComingUpStopsEscapeBeingTheDrags`
once (64) and `thePictureFollowsAScrollAtOnce` once (66). Each of the
first three had a suite in flight that the event lock didn't keep out:
`TimelineSkimmingTests` (a key window held across its waits, clicks
and pointer moves through `NSApp.sendEvent`) beside both clip-block
failures, and `LoopBar`'s drag beside the Escape one, which reads
`DragEscape.isActive`, a count the whole process shares. Those suites,
`TimelineReleaseTests` (a key window for a second at a time) and the
responsiveness benchmark now take `.eventsOneAtATime`, which says
which suites need it. That they were the cause rests on what was in
flight, not on a run that failed and then didn't: the same batch of
runs is what tells. `thePictureFollowsAScrollAtOnce`'s window is
borderless and only ordered front, so it takes no key status; it stays
here as load.
*The next batch (ten runs at `9c66dc51`, none hung, the main actor
never silent for 3 s) took back the clip-block one:* it failed again
(99 and 107) with `TimelineSkimmingTests` kept out, and
`EventHarness` sends its mouse events to its own window, which takes
them key or not, so a key window elsewhere couldn't have lost them.
What it did show: the click's tap is heard after its events, and
reads `SelectClick.current` from the keys held on the Mac
(`NSEvent.modifierFlags`) and the app's current event, so Shift or
Command held then makes it a range or a toggle and no select, as at
99 and 107; the blade's miss at 106 reads no keys. Its failures now
print every count and the keys held.
*Fixed (2026-11-30, `4652436b`):* a click is read by the keys its own
press carried, noted by a local monitor (`ClickKeys`) while the button
is down and for 2 s after, not by the keys held when its tap is heard
nor the app's current event, which the harness's events, sent straight
to the app, never become. A Shift-click let go before its tap is heard
fails with the old reading and passes. A key queued to the app before a
plain click, to make the stale current event happen, ended the test
process early with status 0 and wasn't kept (any posted event does, F2);
`SelectClick` no longer reads the current event, so it would guard
nothing. The blade's miss: the test
switched the same block to the blade and clicked 60 ms later; it now
waits for the block to be drawn with the blade, then for the cut
(`3d0f869c`). A late draw is a guess, not seen; if it misses again its
message says which tool the block was drawn with. The Escape one didn't recur in
ten, too few to say. Two others failed once each:
`ViewerCanvasInteractionTests.playingHidesTheHandlesAndTakesNoPresses`
(164: the press moved the box), which presses 200 ms after starting
playback without checking it had started, and now checks; and
`BeatDetectorTests`' half hop (F126).
*Seen again (2026-12-01, F4's runs on an idle Mac, load 4 to 6):*
`aClickSelectsWithTheArrowAndCutsWithTheBlade` lost its first click in
one of six whole-suite `UI_EVENTS` runs at `37ca470d`, timing out at
`ClipBlockInteractionTests.swift:115` (in another the runner stopped it
at 60 s inside the test, at a wait not known), and in one of six at
`66a81c0c` (116). With the misses at 99 on 2026-11-29, that makes it the arrow's
click on a new window, not the blade's that `3d0f869c` waits to be
drawn: `Block.body` notes `drawn` during the harness's own layout, so
it says nothing of whether the first click can land. The event test
before it differed each time. Once each, beside them:
`FieldTextSelectionTests.renamingALayerWithItsDefaultNameSelectsThatName`
(255, `editor(harness)`) and `thePictureFollowsAScrollAtOnce` (36, 60).
*Cause found and fixed (2026-12-01, `87e6c04f`):* SwiftUI doesn't
take a press held about a second for a tap, and the harness held its
clicks for as long as the main actor was busy. On fresh clip blocks
ten clicks of ten were heard with the release at once or 60 ms after
the press, none of ten at a second (`clickHeldProbe`,
`CLICK_HOLD_PROBE`); the hold is timed by the clock, since stamping
the release 60 ms after the press changed nothing. `EventHarness.click`
sent the press, waited 60 ms on the main actor, then the release, so
in a whole-suite run other tests' main-actor work in that wait counted
as holding the button, while a real click on a busy app has both
events queued and is taken in one go. Run alone it was never lost, nor
beside fourteen CPU burners (40 of 40), which load the Mac but not the
test process's main actor. Both events reached the window every time,
the window never key (the test process is never active), which made
no difference. `click` and `doubleClick`'s second click now send press
and release back to back, and so do the two clicks made by hand (the
clip block's Shift-click and the motion lanes' Command-click, whose
check that nothing was picked a lost tap passed).
`aClickIsHeardThoughTheMainActorIsBusyAroundIt` queues 1.2 s of
main-actor work before a click: on the old harness the release came
1,210 ms after the press and it timed out (fails without); it passes
with the fix, as does every event suite by filter (88 tests). Six
whole-suite `UI_EVENTS` runs at the fix (load 2 to 5.5) passed with
none of F5's failures. Why the first click rather than the blade's
wasn't shown: it is the first thing the test does after making its
window, early in the run. The first click's wait now names what
reached the window and how long after the press the release came.
*Left:* `MainActorWatch` reports silences from 3 s, so the second-long
stalls that did this went unreported; the other held-button waits in
the event suites (drags pressed with `press`, then released after a
wait) aren't taps and weren't seen to fail.
*Ten clean runs (2026-12-02):* four more whole-suite `UI_EVENTS=1
STALL_SECONDS=180` runs at `8b21ddc5` (3,048 tests; load 5.3 to 5.6)
passed with none of F5's failures (`run-20261202-185357.log`,
`-185728`, `-190030`, `-192624`), with the six at `87e6c04f`, ten in
all (`build/test-logs/f4-batch-20261201.tsv`, label `f5`). A fifth,
`run-20261202-190301.log`, hung: the Mac, left alone as asked, went
idle a minute in, its display slept and the screen locked
(`loginwindow` in front), and the event test holding the event lock
(`clickingInTheTracksMovesThePlayheadThere`) waited for a window it
couldn't have. The runner held `caffeinate -i -s`, which keeps the
system awake but not the display; it and the commit hook now hold
`-d` too (`PreventUserIdleDisplaySleep`, seen held during the tenth
run, which passed). Also unfinished in that run, and not explained:
`DecodedAudioTests.anAACSongHasTheSameBeatsAsItsPCM`, whose decoded
copy's read (`DecodedSoundCopies.write`, off the cooperative pool,
which held two threads) waited in `copyNextSampleBuffer` behind the
shared `makedataready` queue, itself in `FigReadSchedulerExpediteRequest`'s
group wait, with no thread reading: F159's shape without its full pool.
Seen once, with the screen locked; if it comes again unlocked it is a
finding of its own (sample `hang-20261202-190301-14698.sample.txt`).
*Closed* on the owner's word (2026-12-02). Left then, as step 3 of its brief: 83 `Task.sleep`
lines in tests not marked real time.
*Step 3 (2026-12-02):* 82 of the 83 are done. 32 now wait on a
condition; each suite changed was run five times, and mutants check
the waits:
- 20 of `AssetAnalysisTests`' 21 wait for `AssetAnalysis.tasksRunning`, its
  count of the tasks it started, to reach 0 (`quiet`), as does
  `ClosingStopsWorkTests`. `aJobIsCountedRunningUntilItEnds` holds
  the count to each task's whole run.
- `PackageCoordinatorTests` waits for `PackageCoordinator.queued(on:)`
  to count its operation as held. Five of its six tests fail when
  operations don't wait for earlier ones.
- `ExportWindowTests` waits for a stand-in export's poll that began
  after the stop, or, for a late progress hop, for a main-actor task
  queued after it.
- `PythonHelperTests` waits for the loop's own print;
  `AudioDevicesTests` waits for the click player's `isSwitching`.

The other 50 are marked `// real time:` with the reason: polls, the
waits' own intervals, probes and benchmarks, fixture retries, stand-in
renders, timers on the wall clock, AVPlayer's ticks, checks that
something stays still over time, and SwiftUI's turns.
*Left:* `ViewerPipelineTests.settle`, whose 40 ms after the events are
handled serves 26 callers waiting for different things (a build
started, a swap, the observer's hop).

**F7 — A clean checkout builds with no Python.** *(fixed in
`96409e50`)* The pin is committed (D3) and `build-app.sh` fails unless
the app has the pinned Python and its license; tried without the pin
(fails, exit 1), with `ALLOW_NO_PYTHON=1` (builds, warns) and with it
(bundles 3.14.10).

**F24 — Deprecations.** *(fixed in `eec21854`, `4fd2294c` and
`fd796561`, 2026-12-05)* Nine `AVMutableVideoComposition` warnings since
the minimum became 26 (`ComposedTimeline`, `CompositionPlanning`,
`PlayheadPrerenderer`), synchronous `tracks(withMediaType:)` and
`formatDescriptions` in `WaveformAudio.swift:80–81`, and
`BrowserPanel.swift:118`'s drop result now unused. *Next:* move to
`AVVideoComposition.Configuration` and `load(_:)`, the latter without
waiting on F4, whose capture showed it wasn't `WaveformAudio`'s.
*Fixed:* video compositions are built from an
`AVVideoComposition.Configuration`, changed copies through
`changing(_:)`; the synchronous loads, which run off the cooperative
pool, wait for `load(_:)` through `SampleReading.waiting(for:)`; the
rest of the build's warnings went with them, and it builds with none.

**F126 — *(fixed in `a6f8bae0`: its material made fixed)* A beat timing
test failed now and then.**
`BeatDetectorTests.beatsAreReportedOnTheirHitsNotBeforeThem` failed in
the pre-commit hook's whole-suite run (2026-11-28, load average about
11, the test taking 19.6 s against its usual second): a beat outside
half a hop (`BeatDetectorTests.swift:122`). It passed in a whole-suite
run through `run-tests.sh` three minutes before, on the same code,
three times alone after, and in the next hook run. The test is
arithmetic on a generated click track, and nothing in `Analysis/Beats/`
reads the clock or chooses at random, so timing shouldn't change its
result; why it did is not known, and the hook's summary kept only the
failure's line, not the range of errors it printed. *Next:* run it
repeatedly beside a loaded suite, keeping the message, and look for
state shared with other suites, before calling it one of F5's
load-sensitive tests.
*Since (2026-11-29):* it failed once in ten whole-suite `UI_EVENTS`
runs (one beat 6.4 ms early, the test at 3.1 s, its fastest of the
ten) and once in 40 runs of it alone (6.0 ms late, 0.5 s), against a
half hop of 5.8 ms: not load. The test was arithmetic on random
material, though: `clickTrack` and `clicks` drew each click's noise
from the system generator, so every run measured a different track.
Its random material didn't account for it in one process: 300 runs of
the test's tracks on the system generator in one process, and 200 on
seeds 1 to 200, put no beat past half a hop (worst 5.3 ms and 5.6 ms),
against two failures in about 50 separate runs; nor did 80 separate
runs on seed 1. Neither the noise's tail nor something set once a
process is shown. Nothing in `Analysis/Beats/` holds state between
runs, reads the clock or chooses at random; `BeatTracker`'s
`vDSP_dotpr` and `vDSP_meanv` sums start at offsets into the curve,
whose rounding could follow its alignment, which is a lead, not
tried. The click helpers now draw from `SeededGenerator`
(`Support/`, moved from `BeatConfidenceTests`), so a failure from
here on is on the same material every run, which tells the two
apart: one that recurs on seed 1 is the process, not the noise.
*Closed (2026-12-02):* 200 more separate runs on seed 1, one process
each, one after another on an idle Mac, all passed (`build/f126/`): 280
in all with the 80 before, where the earlier rate of about one in 40
would leave 200 clean runs in a row about 0.6% of the time. On the same
material nothing differs from one process to the next. The alignment
lead is closed too: `vDSP_dotpr`, `vDSP_meanv`, `vDSP_measqv` and
`vDSP_sve`, run on the same 5,000 values at 32 alignments (and three
offsets and lengths each), gave bit-identical results. So the failures
came with the random noise, though which tracks failed isn't known: the
earlier sweeps of 500 random tracks in one process found none past half
a hop (worst 5.6 ms of 5.8). The test now measures one track, the same
in every run; whether beat detection's timing holds on other noise is
the corpus' to say (F116), not this test's.

### Phase 2
**F25 — *(fixed in `30bb1a18`)* Beat Match's Confirm writes over a beat map changed
meanwhile.** *Expected:* Confirm asks, or merges, when the song's map
changed since the panel opened. *Observed (reported):* it writes the
draft without comparing (`BeatMatchController.swift:85–93`); a script,
a reload or another timeline window can change the map in between.
*Next (A):* session test, then compare with the map the panel opened on.

**F26 — *(fixed in `6361cdbd`)* A viewer handle drag puts back the clip as it was at its
start.** *Observed (reported):* `ViewerHandlesOverlay.swift:839` commits
the whole clip from drag start; a script finishing during the held drag
(`ScriptRunner.swift:159` sees no `editCount` change while writes are
held) has its change to that clip undone on release. *Next (A):* a
`ProjectState` test of hold, outside write, release; commit only the
fields the drag changed.

**F27 — *(fixed in `f683cb3d`)* No lock where `flock` is missing.** *Observed (reported):*
`ProjectLock.swift:42` opens without a lock and only logs it; two Macs
on a share can both save one project, and `trashPackage(checkingLock:)`
can trash one open elsewhere. *Next (A):* tell the person on opening,
and refuse trashing without a lock.

**F28 — *(fixed in `eeb7eb61`)* Provenance rewritten from nothing after a failed read.**
*Observed (reported):* `readProvenance` returns `[:]` on any failure
(`ProjectStore+Provenance.swift:18–46`) and the next record writes only
the new kind, dropping `.originalScores` for good. *Next (A):* refuse
to write when the file exists but can't be read.

**F30 — *(fixed in `f42d3664`)* Volume and effect keyframes drift on speed-ramped clips.**
*Observed (code-verified):* `CompositionFlattening.swift:76–83` gives a
clip's mix stage the speed at its in point, so on a ramp keyframes are
heard late in playback and export alike, while the volume line shows
them in place. *Fixed:* a ramped clip's mix stage carries the
root-to-source map of the pieces its sound is placed in (`MixTimeMap`),
searched without allocating on the tap thread; a volume step keyed at
source 2 s on a 50%→200% ramp was never heard (it fell past the clip's
end) and now is, at 2.44 s.

**F33 — *(fixed in `85af3886`)* A mono clip's pan is dropped silently** when its stereo copy
can't be made (`CompositionExporter.swift:150–156`,
`StereoProxies.swift:126`). *Next:* fail the export with the reason.
*Fixed:* the viewer still plays it centered; an export stops, naming
the file, as it does when the copy can't even be named. *Tested:* a
folder put where the copy goes makes it fail; without the change a WAV
Mix was written centered and nothing thrown.

**F35 — *(fixed in `a1edb8c8`)* The Python console edits the wrong project** with a Timeline
window in front (`ScriptConsole.swift:67–72`). *Read again (third
review):* `frontSession()` takes the session whose editor window is the
main window, and otherwise the first open project, so with a Timeline
window or another project's Timeline in front a line runs on whichever
project opened first. The console doesn't name the project it ran on.
The edit is an undo step in that project, which the person isn't
looking at, and autosave and the next save write it; closing the
project ends the undo history. *Severity 1, not 3:* nothing tells the
person to undo, and the plan doesn't count an undo stack that autosave
and closing outlast as safe. *Next:* route by the session of the
window in front, Timeline windows included (with F122's keying), refuse
when there is none rather than take the first, and name the project in
the console's title; an event test with two projects and a Timeline
window in front. *Fixed:* a session records its timeline windows, and
the line runs on the project that owns the main window, its own or a
timeline window (`ProjectWindows.frontProject`); with one project open,
that one; with several and none of theirs in front, the line is refused
and stays in the input. The title names the project, and a line on a
different one from the last is preceded by a note. Each timeline
window keeps its own timeline, selection and playhead for scripts, so
"the selected clips" are the ones selected where the line was typed;
before, a run read the project window's (a side reading of this fix),
and menu scripts get the same. *Tested:* `FrontProjectTests`; three of
its checks fail with the old rule put back. Chosen from given windows,
not with real windows made main (no event test): `NSApp.mainWindow` is
read as before.

### Phase 3
**F50 — *(fixed in `d437134f`)* A timeline holding clips of itself** loads; rendering refuses
it, but the Waveform's walk (`WaveformEffect.swift:548`) has no visited
set and makes N^8 calls. *Next (B):* refuse cycles at load, through
effect inputs that take a timeline too.

**F51 — *(fixed in `c79dfff3`)* Names made into paths without cleaning:** Duplicate of a package
named `../../Desktop/x`, Make Package, backups named for the project
(`EffectPackageStore.swift:386–425`, `ProjectBackups.swift:105–209`).
Each only creates and never overwrites, so far as read. *Next (A):*
clean every name used as a path with one function, as
`PresetStore.freeID` does.

**F52 — *(fixed in `361b2418`)* Clips whose source can't be resolved are dropped at load**
(`ProjectStore+Load.swift:85`, `compactMap`), and the next save loses
them. A missing *file* doesn't lead here (it loads offline); a missing
*asset entry* or nested timeline does. *Next (A):* refuse the file
naming the clip, rather than drop it.

**F53 — A kernel that never ends** stalls the GPU until the watchdog,
every frame; a Swift cancellation doesn't stop submitted work. *Accepted
under D8:* no time limit is promised; an outside package runs only once
approved for its content (F90), and a recovery launch leaves such
packages out.

**F55 — *(fixed in `6eb772dd`, `14f8f554`)* One expressions helper serves every project,** with real
builtins: approved code in one can patch the helper's caches, its
builtins and modules, or leave a thread answering later runs
(`expressions.py:311,340`). *Reproduced:* a thread a run left, holding
the bridge's connection, called the app after that run ended, and the
next run answered it with its own project's name; the helper tags calls
with the run under way and the app answered any. *Part fixed in
`6eb772dd`:* a call or output tagged with another run, or none, ends the
helper. *Left:* a left thread calling during a later run is tagged with
that run and can't be told apart; a changed builtin, module or cache
leaves no thread at all. Restarting after a run that leaves threads,
the earlier next action, can't see those, and code with real builtins
can hide a thread from the count. A helper per project bounds it across
projects, not between unrelated runs of one. *Next:* the owner decides
D9; until then the boundary is the helper process, shared. *Fixed in
`14f8f554`, as decided (D9, option a):* each confined run has a process
no code has run in, ended when the run ends; the next is started at once,
its modules imported, so it is ready when the next run comes. The helper
keeps nothing between runs: the app keeps each run's tables
(`ExpressionResult.input`) and, for a run of the same code, key, count,
width and tables whose reads haven't changed, sends them and the last
samples after the new tables, and the helper compares the two as it
compared against its own memory. A confined test shows a builtin one run
sets is gone in the next, which has another process ID; without the
change it was still there. *Measured* (Homebrew's Python 3.13, M4 Pro,
240 samples): 2.3 ms a run on a helper kept running, 3.4 ms on the one
started ahead, 45 to 48 ms for a run straight after another, which waits
for Python to start. *Left:* runs back to back (several queued effects,
a fast drag an expression follows) come at about 20 a second; a pool of
spares, about 12 MB each, would hide it if a drag shows the need.

**F56 — *(fixed in `5996cf1a`)* Non-finite expression samples** are counted, not checked, in the
app (`PythonHelper.swift:167–176`); NaN keyframes would fail saving.
*Next (B):* refuse non-finite samples.

**F57 — *(fixed in `2d03725a`, `ee6beea1`)* Helper messages are buffered without limit:** payload sizes up
to 9×10^15 (`ScriptMessages.swift:53–57`), frames queued while no run
reads, the buffer copied per frame (`PythonHelper.swift:352`). *Next
(B):* budgets: payload at most what the request asked for, frames
dropped outside a run, a read offset instead of copies. *First fix
(`2d03725a`):* per frame only, a payload of at most 1 GiB, a header of
64 MiB and 10,000 unread frames, which together let a helper make the
app hold terabytes, and a 1 GiB payload was held twice; the plan's
"what the request asked for" wasn't met. *Fixed (`ee6beea1`):* a
payload only on an expression's result, of its count times its width
in float64s exactly (`HelperRequest.largestResult`), set on the reader
for the run and 0 outside it; a header claiming more is refused when it
is read, before its payload is waited for. Frames not yet read, with
the one still arriving, have a byte budget besides the count
(`HelperLimits`): 8 MiB and 1 MiB headers for the confined expressions
helper, 256 MiB and 64 MiB for scripts, which are approved code whose
calls can carry many edits. Past either the frames held are let go of
and the helper ended. A header waiting for its payload is decoded once.
Tested: an unsolicited payload refused from its header alone, a result
a byte over refused, repeated longest headers ending the stream by
bytes before count, a header nested 100,000 deep refused (JSONDecoder
stops at 512) and the scripting suites with a real Python. *Left:* a
script's 64 MiB header can decode to several times its size; scripts
run unconfined with the person's permissions anyway.

**F58 — *(fixed in `958abd9b`)* A script's time as `[n, d]` has no bound**
(`ProjectBridge.swift:506–515`), unlike one in seconds. *Next (B):* the
same bound as `TimeEntry`.

**F60 — *(fixed in `ab33f3e3`, `d6e4a026`, D11)* Confined code can stat any path** (`file-read-metadata`), and
whether `cfprefsd` refuses it a write was untested. Two questions, kept
apart. *Writes, tested (`ab33f3e3`):* confined, `CFPreferencesSetAppValue`
and a synchronize through `ctypes` fail and no value or plist appears;
the profile allows no Mach lookup. The same calls unconfined wrote (by
hand, then removed). *Reads, proposed as accepted risk:* an expression
can learn whether any path exists, its size, dates and owner. Numbers
are enough to carry that out: its results become keyframes in the
project, which is saved and may be shared, so metadata can leave in
them. What is accepted, if the owner agrees, is that metadata (not
contents) of the person's files is visible to approved expression code,
as it is to every app they run. Until the owner does, it is a
decision (D11), not an accepted risk. *Fixed (D11, `d6e4a026`):* metadata only for `/` and each folder above what may be read; a file in a new temporary folder and `~/Library` can no longer be looked up (the test failed before), and Python starts and imports as before on 3.13 and the bundled 3.14.

**F61 — Python's licenses aren't shipped:** *(fixed in `96409e50`,
`fd234411` and `687c23cb`)* the CPython license
(`lib/python3.14/LICENSE.txt`) is required in the bundle, and since
`fd234411` so are the notices of what the build links in (OpenSSL,
SQLite, libffi, zstd and the rest), which the `install_only` archive
lacks: they come byte for byte from the `pgo+lto-full` archive of the
same release, pinned by its own SHA-256, into
`Contents/Resources/Licenses/Python/` with an `INDEX.txt`
(`docs/python-scripting.md`, "Its notices"). Which extensions ship is
read from the trimmed interpreter, since this build has most of them
built into libpython while PYTHON.json says `in_core: false`; a check
on `in_core` and `lib-dynload` alone would have shipped none and
passed. The build fails on a copyleft license, a static link with no
license, Tk left in, or notices that differ from the committed
`scripts/python-notices.lock`; each of those was made to happen and
failed the check. Since `687c23cb` App > About lists them, with each
license's text (`AboutView`, reading them with `PythonNotices`); read
from the built app's folder, all fourteen came out named and whole.

### Phase 4
**F67 — *(fixed in `d2999cb8`)* Moving or renaming the open package splits the project.**
Nothing notices the move; the next save's `preparePackage` recreates a
package at the old path with `Media/` paths into nothing, unlocked
(`ProjectStore.swift:101–108`, `ProjectSession.swift:305,387`). *Next:*
refuse to save where the package was moved from, or follow it.
*Reproduced* before the fix: renamed, then saved, a package was back at
the old path. Autosave, backups and the view state wrote there too.
*Fixed:* the window finds where the package is from its `.lock`, held
open, which moves with it (`ProjectLock.currentPackageURL`, by
`F_GETPATH`, checked against the descriptor's file so a file put in its
place isn't taken for it). Before every save, autosave and backup, and
at the two-second outside-change check, a moved package is followed as
Save As follows a new place: window, lock (kept: taking another would be
refused by the descriptor already held), file watch with its baseline,
analysis, renders, view state, recent list, and the paths of media
inside the package in the project, its undo history and the saved copy.
Into a package in the Trash, or deleted, nothing is written: a save
says why, and Save As stays possible, from the Trash with its media.
Tested: renamed and saved, nothing is at the old path, the media path
follows in the file and on screen, and the lock still holds; deleted,
saves, autosaves, backups and the check write nothing. *What is
closed:* a save, autosave or backup made after a move is noticed writes
to the package where it is now. *Left, with its own IDs:* writes before
the move is noticed, and a move during a save (F123); timeline windows
(F122). The Trash case is tested by reading only, not by putting a
package in the Trash.

**F68 — *(fixed in `82160372`)* A failed Restore says nothing** (`ProjectSession.swift:223`,
`try?`): the saved version opens, and the first save makes the autosave
look older, so it is never offered again. *Next:* say so and keep
offering it.

**F71 — *(fixed in `76e74035`)* A failed import deletes a file already in the package.**
*Observed (reported):* `copyIntoPackage` returns the source itself when
it is inside the package, and the import's `catch` removes that "copy"
(`MediaImportFlow.swift:66–69,85`, `ProjectStore+MediaConsolidation.swift:79`):
a file in a subfolder of `Media/`, one already used, or one through a
linked folder is deleted for good on any import error. *Next (A):*
verify with a test, then delete only a file the import made.

**F72 — *(fixed in `2142ee55`, `cb9bea9d`)* An export can replace a source media file.** Only other
exports' destinations are checked (`ExportDestinations.conflict`), so
exporting over `clip.mov` that the timeline plays reads it while
rendering and then replaces it; stems overwrite same-named files in a
chosen folder unasked. *Next (A):* refuse a destination any clip, effect
input or matte uses, and ask before replacing stems. *Stems fixed
(`cb9bea9d`):* Export… works out the stems' files
(`AudioExport.stemFiles`) and, when any are in the folder already,
names them and asks, Cancel queuing nothing; the job carries the files
agreed to, and the exporter replaces those and no others, refusing
before it renders and again before it puts the stems in place, since a
job waits in the queue and files can arrive while it renders. Layers
named alike but for case get a number, as they shared a file on a
volume that ignores case. *Tested:* the exporter's test fails three
ways with the check off (the person's file replaced); queue tests for
the question, Cancel and Replace. *Left, in loose-ends.md:* a WAV Mix
saved into a stems folder under a stem's name while the stems export
runs or waits ahead of it is still written over by the mix.

**F73 — *(fixed in `a748def5`, D12)* Backups copy all of `Media/` off APFS** every 15 minutes, up to
ten kept, holding saves behind them (`ProjectBackups.swift:145–166`).
*Next:* first say what a backup promises. Today every backup is a
self-contained copy of the project, media included, and restoring one
needs nothing else. Leaving media out off APFS would make it a backup of
the edit only, restorable while the media it names are still in the
package. Either both kinds exist and say which they are (in
`backup.json` and in Restore), or off APFS backups stay whole and are
made less often; not media left out silently. *Measured (`9cd7129e`,
`BackupCostBenchmark`, 1 GB of generated media):* on an HFS+ disk image
on the internal SSD, the first backup took 0.84 s, a second with
nothing changed 1.71 s (it copies everything again), and a save asked
for during a backup 1.65 s, all of it waiting; on APFS each was under
10 ms. The image is the best case for a volume without clones; an
external hard disk or a share is slower, not measured here. *Quitting,
read:* with nothing unsaved the app quits at once
(`ProjectWindows.shouldTerminate`), cutting a backup off; that left a
hidden copy of the media (F127, fixed). With unsaved edits, quitting
saves, and that save waits behind the backup's copy with nothing on
screen to say so. *Next:* the owner decides D12. *Fixed (D12, `a748def5`):* backups beside a project are made only where the disk clones files; elsewhere nothing is written, and the header's "Not backed up" says why.

**F74 — *(fixed in `82160372`)* Opening any folder with a `project.json` marks it a package and
writes `.lock` into it before the format is checked**
(`ProjectSession.swift:214–217`). *Next (A):* mark and lock after the
load succeeds.

**F77 — *(fixed in `d049d6d2`)* Offsets found from sound aren't snapped to frames:** in
hundredths of a second, a one-frame shift at 24 fps (41.7 ms) comes back
as 40 ms, and every cut then shows the frame before
(`MediaAlignment.swift:79–81`, `MediaReplacer.swift:146`). Worse, the
in-sync check allowed a whole frame, so that file was taken for aligned
at no offset and replaced without asking. *Fixed:* the suggestion goes
to the new file's nearest frame, and in sync means within half a frame
(an envelope step for sound alone).

**F79 — *(fixed in `f31e5d6b`)* Replacing an installed effect package deletes the old one before
copying the new** (`EffectPackageStore.swift:482–484`), losing a
package the person wrote if the copy fails. *Next (A):* copy beside,
then swap in.

**F80 — *(fixed in `77cbb811`)* A take is moved to a fixed name** (`AudioRecorder.swift:138`);
two in one second throw and leave it in `/tmp` without saying.
*Next:* a unique name. *Reclassified:* severity 1 and blocking, as F9: a
take left in the temporary folder is a lost recording. Names are local
time to the second, so the hour that repeats when clocks go back does
it too, for an unsaved project's Recordings folder. *Fixed:* both moves
number a taken name (`ProjectStore.uniqueDestination`); without it the
test's second move fails.

**F81 — *(fixed in `bed9243e`)* An undo past newly arrived analysis records a new step, drops
the redo stack and can't go further back.** *Observed (suspected,
strong):* arriving beats update only the history's baseline
(`EditorView.swift:322–356`); after an undo, `refreshKeyframing(after:)`
regenerates keyframes from the stale snapshot, which registers as a new
step. *Next (A):* reproduce with a session test and a real
`UndoManager`; refresh inside the restore, or guard it as `followMusic`
is.

### Phase 5

Fixed this pass, each with a test that fails without it: **F91** (rounded
frame stamps: footage is read a tick of its track's timescale late, at
most a quarter frame; at 90 kHz a 23.976 file had shown every fourth
frame twice; a stamp rounded by more than the quarter frame isn't
covered, F119), **F92** (the tape scrubber rests on its frame's exact
start), **F93** (8 and 10 fps had NTSC frame lengths; test only),
**F100** (scene-following splits on the timeline's frames, as the blade
does, and joins what it split), **F104** (ramp times rounded to the
nearest tick, the trim itself when no time has passed), **F111** (Beat
Keys pulses on the beat's nearest frame, at full height, and a decay
under a frame over by the next one), **F94** (pasted keyframes on the
nearest frame), **F95** (a script's split on the nearest frame for a clip
with pictures), **F96** (viewer copy records keep their ends exactly; an
older index reads by seconds and is remade once), **F97** (the scrub
cache counts frames in the exact frame duration), **F107** (Export…
asks, Wait or Export Anyway, while expressions or Keyframing effects are
still being written; never refuses, since an expression can wait for
good without Python), **F110** (detected beats refined between frames
and moved by a measured 180-sample lead; saved beats detected again),
**F98** (sound clips join one another at a cut and crossfade over their
spare sound), **F99** (detached sound takes the fades it had under the
picture's transitions: copies of joined clips join, others fade over the
same span, lengthened into a joint that stays), **F101** (a joint is
fitted clear of the outgoing clip's way in and of the joint after the
incoming clip), **F102** (a slip stops where a joint at either end would
lose footage it plays), **F103** (a disabled clip joins nothing, so the
timeline draws the transition at an open end as the export plays it),
**F105** (Blend and Optical Flow mix in no frame past the trim; the
render format version goes to 5, retiring renders made before F91, F104
and F105), **F108** (Beat Keys waits while a layer's beats aren't in
yet), **F109** (sound outside 3.125% to 3,200% is left out and silent;
tried first: such sound came back empty, and a WAV Mix of only a 2%
clip was written with no frames and reported done), **F106** (one mapping for a backwards clip's picture and evaluation,
as decided; it now begins on its last included frame), **F112** (the usual
change is taken over frames that change, so drawings held on twos and
threes aren't cuts; the scorer records the change across two frames, so
a two-frame flash isn't either).

**F94 — *(fixed in `fac2eb3f`)* Pasted keyframes can land a tick before their frame.**
`KeyframeCopying.swift:13,73` keeps offsets as `Double` and `:107` makes
them with truncating `CMTime(seconds:)`; at 23.976, 234 of 995 offsets
came out 1/240000 s early, and later edits at that frame, matched by
exact time (`AnimatedValue.swift:191`), add a second keyframe beside it.
*Next:* keep offsets as `CMTime`, snapped to the frame; a paste test at
23.976.

**F95 — *(fixed in `416ab9d4`)* A script's split at a `Fraction` leaves a picture clip off the
frames** (`ProjectBridge.swift:518–519`, `EditingProject.swift:284`).
*Next:* round through `placementTime(.nearest, frameLocked:)`.

**F96 — *(fixed in `6c66b2ad`)* A viewer copy can be made again and again.** Its record's range
is rebuilt from `Double` seconds (`ViewerCopies.swift:161–165`), and with
edges whose timescales' common multiple overflows 32 bits it comes back
a little smaller, so `missing` (`:266–270`) never finds it covered and
the copy is made again (reported: arithmetic reproduced, loop not run).
*Next:* store value and timescale; a round-trip test with mixed
timescales.

**F97 — *(fixed in `cc3c6a42`)* Fast scrubbing shows the next frame at a typed 23.976**
(`ScrubCache.swift:66–68`, `floor(t·rate)`); the exact landing corrects
it. *Next:* index by the exact frame duration, as F92.

**F98 — *(fixed in `9a23eccb`)* Sound-only clips never join** (`ClipTransition.swift:516–519`
needs `playsVideo`), so a Crossfade dropped between two sound clips
fades one out to silence and cuts the next in, against
transitions.md:162–165. *Next:* joinable sound clips; a loudness test at
the cut. *Left:* projects saved before keep such a transition as the
first clip's way out, and a way out at a cut now also fades the next
clip in under it, from before its in point where its file has spare
sound: what was a dip at those cuts becomes a crossfade, with no saved
setting changed. That is the documented behavior, but it changes how
existing edits sound: F118.

**F99 — *(fixed in `6fc17175`)* Detach Audio drops the fades under picture transitions**
(`LinkedAudio.swift:100–101`), against its own comment that the sound
plays as before. *Next:* give the sound the matching Audio transition,
after F98. *Left:* at an open end a picture transition's sound follows
its curve, which an Audio transition hasn't; the copy fades at equal
power over the same span, the same fade only where the curve was linear.
So "plays as before" holds only for linear curves: F114.

**F101 — *(fixed in `61f0cf09`)* Two joints can overlap inside a short middle clip:**
`fittedJoint` (`ClipTransition.swift:575–577`) subtracts only the clip's
own way out, not the next joint's lead. *Next:* subtract both
neighbors' shares; a widening test.

**F102 — *(fixed in `8b6ab67d`)* A joint slip can leave the transition without footage**
(`ClipTransition.swift:649`, `slipClip` bounded only by the file).
*Next:* refit after the slip, as `rollCut` does.

**F103 — *(fixed in `5d8e870a`)* A joint is drawn beside a disabled clip** that export plays as
a gap (`LayerClipRow.swift:293,402`). *Next:* leave disabled clips out
of the drawn joint.

**F105 — *(fixed in `769adb5e`)* Blend and Optical Flow on slowed clips mix in the frame after
the trim** (`CompositionFlattening.swift:263–264`,
`LayeredCompositor.swift:759–781`): at 50% the last frame is half the
next shot's first. *Next:* no blend past the trim's last frame; a
colored next-frame test.

**F106 — *(fixed in `f5d438cd`)* Reversed clips show the frame before the one their source time
names:** a reversed piece reads from `sourceTime(b)`, effects are
evaluated at `sourceTime(a)` (`CompositionFlattening.swift:503–510`,
`ClipStack.swift:95–96`), so keyframes sit a frame off after Reverse and
Blend steps back and forth. No rule is written for which timeline frame
a repeated source frame maps back to; forward clips give the first.
*Next:* decide and document one convention, evaluate at the frame shown;
scene-following splits of reversed clips (F100) follow it. *Decided by
the owner:* one timeline-to-source mapping per frame selects the picture
and evaluates source-relative keyframes, expressions and Blend; controls
in timeline time keep their behavior; source ranges are end-exclusive
and reverse playback begins on the last included frame. *Found when
tried:* the review had it the wrong way round. The picture, not the
evaluation, was off: each reversed piece played from its edge time, so
a clip trimmed to frames 24–71 began on frame 72 (its exclusive out
point, the next shot's first) and never showed 24; keyframes read the
same edge time, so they agreed with that picture. *Fixed:*
`TimelineClip.shownSourceTime` is the mapping (forwards the edge time;
backwards the lower end of the span a frame plays,
`sourceTime(atTimelineTime: time + frame)`, through the clip's own time
map, so ramps and holds included; `T − (e + f)·s` is that map at a
constant speed only), and
the picture, keyframing samples, the compositor's evaluation, Blend, the
scrub stand-in, thumbnails, the effects panel, inspector shapes, viewer
handles, pen, keyframe paste and the script bridge take it; trims,
splits, sound, speed keyframes and the music attachment keep the edge
mapping, consistently both ways. Scene following now splits backwards
clips by the same rule as forwards ones (F100's reverse-only split at
the cut is gone). Render format version 6. *Left:* the filmstrip, which
has no timeline frame, holds a backwards clip's tiles a footage frame
under the out point, exact where the rates match; the UI's keyframe
markers and handles on backwards clips haven't been looked at on
screen (F115). Its tests and F91's check chosen frames, not a sequence
of source frames over every kind of mapping (F119).

**F107 — *(fixed in `a7a486de`)* Export doesn't wait for running expressions** or Audio Keys
still reading: nothing in `Export/` checks `waitingExpressions()` or
`keyframingFreshness`, so an export started at once has the old values.
*Next:* wait, or refuse with a note. *Fixed:* Export… asks, Wait or
Export Anyway. *The rule under it, read again:* an export is of one
copy of the project (`ExportWindow.Job.project`, a value taken when it
is asked for), and expression results are written into the project's
keyframes, so results landing during an export change no frame of it,
early or late. Wait exports nothing, and the next Export… takes the
project as it is then. Export Anyway exports the values the project
holds at that moment, which are the last ones written, or none for an
expression that never ran or failed. *Left:* effect approvals are read
as each frame draws, so they aren't part of that copy (F120); and an
export made with Export Anyway isn't marked as such anywhere but the
alert.

**F108 — *(fixed in `ea7b1981`)* Beat Keys is rewritten flat before beats load**
(`Keyframing.swift:465–470,610,637`; Audio Keys has the guard,
`:621–631`), into the undo step and the autosave (suspected). With F37,
which open project's detected beats win is arbitrary. *Next:* treat
beats not yet loaded as Audio Keys treats sound not yet read.

**F109 — *(fixed in `51523f38`)* Speeds below 3.125% or above 3200%** are outside the documented
time-pitch range (1/32 to 32) and untried in playback and export
(`CompositionFlattening.swift:244`). *Next:* try 1%, 2%, 5000% and
10,000%; mute or clamp outside, and document it.

**F110 — *(fixed in `8d7f131a`, `10bba6bd`)* Detected beats are about 10 ms early:** reported at the
analysis window's center (`BeatDetection.swift:201–202`,
`OnsetAnalyzer.swift:14–16`) while spectral flux peaks before the hit;
on a copy of the analyzer, clicks came 3.4 to 14.2 ms early (median
10.3). Rounded to frames, about a quarter of beats land a frame early at
24 fps and over half at 60. `BeatFitting` already corrects its own lead
(`onsetLead`); `BeatDetectorTests` allows 50 ms. *Next:* measure the lead
at hop 256 as `onsetLead` was, correct it, and test a click file to
under 3 ms. *Fixed:* measured on the detector itself first (median
9.0 ms early, 3 to 14.7); each beat is now the onset curve's peak by
parabola between frames, moved 180 samples later, which leaves click
tracks at 100, 120 and 150 BPM within ±2 ms (the lead was set on the 120
BPM ones). The tracker's tempo, from whole frames, is unchanged. The
beat analysis's algorithm version is 6, so saved beats are detected
again; confirmed beat maps aren't touched. *Left:* the lead was measured
on sharp synthetic clicks only, and every project's saved beats are
detected again with it. Softer attacks (pads, bass, vocals) may peak
later relative to the hit, so on real songs some beats could now land
slightly late rather than on time. That is F116.

**F112 — *(fixed in `73a71e57`)* Held drawings and two-frame flashes give false cuts**
(`SceneDetection.swift:261–271,280–290`): on twos the background median
is half a drawing's change, so each drawing is a peak, a cut every 0.42 s
from a change of 60; a two-frame white flash cuts, since `isFlash`
covers one frame. Shown on the detector's algorithm with made scores,
not on episodes. *Next:* `SceneReviewTests` cases from
`ReviewFixtures`' held and flash pictures; a background over non-zero
scores, and flashes up to three frames. *Fixed:* a background over the
frames that change when at least two nearby do (one, at either end of
the track), and long skip scores (format version 4, scores' algorithm
4), so a two-frame flash is told as a one-frame one is. *Left:* tested on
made-up scores and generated footage, not episodes (D7); a flash of
three frames or more still cuts; current files are scored again, so a
project's automatic scenes can change (its timeline doesn't: only the
person's scene edits split or join clips, though scene-bounded trims
follow the new scenes); original scores made before keep working,
without the two-frame case. The change to saved projects is F117.

### From the owner's decisions

**F89 — Remembered script approval trusts a project's ID and path**
(D5). *Expected:* remembered approval covers an exact snapshot of the
code that runs and is asked again when it changes. *Observed:* "Always
Run This Project's Scripts" stores the project's ID and package path
(`CodeApproval.allowedProjects`), and every script later at that path
runs without asking, a `git pull` or synced change included; projects
made on this Mac are allowed that way at creation
(`ProjectSession.swift:170`). The helper imports the script's siblings
from the folder itself after approval, so a file changed between the
check and the import runs unreviewed, and links in the folder are
hashed through to their targets. *Fixed in `5ab4864e`:* approval is of
a `ScriptSnapshot` (the script and every file of its folder, read once;
links and folders over 2,000 files or 64 MB refused; `__pycache__` left
out), whose files are copied to a private folder the helper imports
from; the project allowance is gone; "Remember approval for these
scripts" is a checkbox; the prompt says what scripts can reach and that
modules from outside the folder aren't checked. Tested in Swift and in
the helper's Python tests (the approved copy is imported, not the
changed folder). *Cost, as decided:* the person's own scripts ask again
after every edit. *Left:* F124 (the interpreter's start-up and user
site-packages, and what one run leaves in the shared helper for the
next).

**F90 — External effect kernels compile without the person's approval**
(D8). *Expected:* an external package's kernels are compiled or run only
after the person approved its exact content. *Observed:* every package
in the library folder, installed from the Finder or changed there, is
compiled in the background as soon as it is found (at launch, on
install, on each live reload: `EffectPackageStatus.compile`), whether or
not a project uses it. Projects don't embed packages today; D8's rule
covers them if they come to. *Fixed in `4c7ab74c`:* `EffectApproval`
keeps the SHA-256 of each approved package's effect.json and kernel;
`PackageKernels` compiles and draws only built-in and approved ones, one
gate for launch, install, reload and render; render keys carry the
approval; the library lists waiting packages with Approve…; opening
from the Finder and adding a waiting effect ask; Shift at launch (or
`disableExternalEffects`) leaves every outside package out. Shown by
a test that a broken kernel reports nothing until approved (it was
never compiled) and something after. *Left:* no Settings button yet to
forget approved packages, as Forget Allowed Code does for Python (F121).

### From the second review of the ledger
**F117 — Rescored scenes move saved projects' scene-bounded trims**
(from F112). Files are scored again (scores' algorithm 4), so a saved
project's automatic scenes can change; clips don't, but trims
bounded by a scene follow the new bounds. *Next:* say so in
scene-cuts.md, and check whether an open project's trims change without
the person doing anything, or only at their next trim.
*Closed (2026-12-01):* not actionable under the owner's standing rule that the project format and its behavior may change freely, with no compatibility kept for projects saved before.

**F118 — Saved projects' cuts between sound clips now crossfade**
(from F98). A transition saved as the first clip's way out at a cut now
also fades the next clip in, from its spare sound: a dip becomes a
crossfade with no saved setting changed. *Next:* a note in audio.md and
transitions.md that projects made before sound differently there, and a
listening test of such a project, saved before `9a23eccb`, opened after.
*Closed (2026-12-01):* not actionable under the owner's standing rule that the project format and its behavior may change freely, with no compatibility kept for projects saved before.

**F119 — No frame-identity check over every kind of mapping** (from
F91 and F106). *Expected:* each timeline frame shows the source frame
its presentation time names, never the next one. *Observed:* the tests
check chosen frames. F91 reads footage one track tick late, at most a
quarter frame; a file whose stamps are rounded by more than that (a
timescale that doesn't divide the rate, such as 30 for 23.976, rounds by
up to 16.7 ms against a 10.4 ms cap) isn't covered (suspected). F106's
mapping goes through the time map, but no test walks ramps and holds
backwards. *Next:* from `ReviewFixtures`' numbered movies, the expected
sequence of source frame numbers worked out from their presentation
times alone, compared with what export and the viewer show, for: equal
and differing rates; forwards and backwards; fractional speeds, ramps
and holds; VFR with short and long frames; a coarse timescale; split
and joined again; and Blend's and temporal effects' samples. Gate:
blocking, as F91 and F106 were. *Two questions, two oracles (third
review):* (1) presentation: does the app show the frame presented at
the source time asked for, from the stamps as written, VFR included?
(2) fitting: where a constant-rate file's stamps are coarser than its
grid, does a written-down policy recover the frame the fixture meant? A
blanket offset that mends (2) at one boundary can cross a real VFR
boundary under (1). Each gets its policy written in timeline.md before
its test: ties (a time exactly on a stamp), gaps, ends exclusive, and
rounding. The expected frame numbers are worked out by the test from
the fixture's own record of what it wrote, not by the app's mapping
code, and compared for the viewer, an export with background renders
and one without.
*Fixed (check built, `85a061fe`):* timeline.md states the policy ("Which
source frame a timeline frame shows": the source moment, the frame
presented then by its stamp and a nudge, ties and ends, coarse stamps),
and `FrameIdentityTests` checks it over 43 cases: five rates onto 24,
29.97 and 60 fps, backwards, speeds of 50, 200 and 37.5% both ways, a
50% to 200% ramp both ways, a variable rate, timescales of 1/1000,
1/90000 and 1/30, and a split, each timeline frame read from the
viewer's composition at its time and from the export's in order. The
expected frames come from a closed form of the clip's speed and from
the fixture's frames decoded with their presented times; the app's
time map agreed with the closed form to 2 µs. It found three defects,
each fixed with the check failing without the fix: F135 (backwards
clips out of order in export only), F136 (a ramp's picture a frame off
its time map) and F137 (whole-tick stamps nudged a quarter frame).
Question (2) is answered by rule 4: a file stamped by more than a
quarter frame off its grid is shown as stamped. *Gaps, not covered:*
an export with background renders (the export's composition is read
without a render cache); Blend's and temporal effects' samples; "joined
again"; holds (speed can't be zero; a hold keyframe's step is a piece
edge, untested here). It runs alone (`FRAME_IDENTITY=1`), F138.

### From the third review of the ledger
**F123 — *(fixed in `8a7cb332`)* Writes in the moments after a move land at the old place**
(from F67). *Expected:* once the package has moved, nothing is written
where it was. *Observed (read, not tried):* only saves, autosaves,
backups and the two-second check follow a move
(`followPackageIfMoved`, `ProjectSession.swift:420,569,619,666`).
Imports (`ProjectStore.copyIntoPackage`,
`ProjectStore+MediaConsolidation.swift:81`), takes
(`AudioRecorder.keep`, by the same copy), analysis files (`ProjectStore+ReferenceData.swift`,
`ProjectStore+Provenance.swift`) and renders (`RenderCache.partialURL`)
write to the package's URL as it was, making its folders again with
intermediate directories. An import in that window copies the media to
`<old>/Media/` and the clip names it there; the next check follows the
move and maps the path to `<new>/Media/`, where the file isn't, so the
clip goes offline and its media is left outside the package. A save
checks and then writes, partly off the main thread (backups' copying),
so a move between the two still makes a folder at the old path.
Viewer copies and Matroska reference movies weren't followed.
*Severity 3:* nothing is deleted, and the media can be found at the old
place and relinked, but the project saved names files it doesn't have.
*Next:* one way for every package write to get its folder, which
follows a move first; for writes off the main thread, the package found
from the lock's descriptor when the write is made, not when it was
queued. Tests: an import during a move, and a move made between a
save's check and its write (a hook in the store), each leaving nothing
at the old path and every clip's media in the package. *Fixed:* rather
than find the package at every write, no write into an open package
makes the package itself. `ProjectStore.makeFolder` makes the folders
below it one level at a time, so a write whose package has gone fails
with `PackageNotFound`, however late the move comes; reference data,
provenance, imports, takes, autosaves, renders, viewer copies and
Matroska reference movies use it, and a save into the package already
open prepares it without creating it (`preparePackage(creating:)`).
Imports and takes, told the package's place by their views, first ask
`ProjectSession.packageNow`, which follows the move, so their files go
into the package where it is. A failed analysis write is kept and
written again once the move is followed (`writeHeldResults` on
following); renders clear their failures when the package changes; a
viewer copy that failed is tried again only once the project's use of
its footage changes. *Tested* (`MovedPackageTests`): with the package
renamed, an import, a change-score write, an autosave and a render's
partial file each make nothing at the old path; a save into the old
path fails and makes nothing there, while Save As elsewhere still makes
its package; an import handed the old path copies into the renamed
package and the existing media follow. With intermediate directories
put back the first two fail (the package made again); without the
follow the import is refused. *Not covered:* a move between a save's
check and the store's write is shown by calling the store with the old
path after the move, not by a hook inside the session's save; and
outside backups, which go beside the package, still go beside where it
was until the move is followed, outside the package, as a backup of
its own.

**F124 — *(fixed in `fbda1da3`, D10)* Scripts and the console share one interpreter for the app's
life** (from F20 and F89; F20's residual pointed at F55, which is fixed
and covered only confined expressions). *Expected (D5):* the approved
snapshot is what runs. *Observed (read):* `PythonHelpers.scripts` is
one process for every script and console line of every open project,
kept until the app quits (`PythonHelper.swift:30–37`). A script's own
modules from its folder are forgotten when it ends
(`runner.py`, `_forget_modules_from`); anything else it changes stays
(builtins, `amv`, the standard library's modules, `sys.path`, threads,
the console's names), so a later approved script runs in an
interpreter an earlier one shaped, of the same project or another. A
thread an earlier run left that calls during a later run is tagged with
that run and answered on its project, as F55 found for expressions. The
interpreter starts with `-E -P -B` (`PythonRuntime.helperArguments`)
but not `-s`, so the user's site-packages and their `.pth` files run at
start-up, before any approval; the prompt says modules outside the
folder aren't checked, not that start-up code runs. *What it doesn't
add:* an approved script can already change any file the person can,
Python's own included, so the shared process gives approved code no
power it lacked. *What it breaks:* remembered approval no longer
describes everything that later runs. Severity 3 for that reason; the
gate is blocking as F89's was, unless the owner accepts it. *Next:*
the owner decides D10; python-scripting.md's Safety now says how it is. *Fixed (D10, `fbda1da3`):* each script run has a process of its own and each project's console one kept until it closes; a builtin one script sets is gone in the next, and a console's names reach neither scripts nor another project (tests with `AMV_PYTHON`; the console test fails with one shared helper put back). The user's site-packages still load, and the question says so.

### From checkpoint A's fixes

**F127 — *(fixed in `34b7fcab`)* A backup cut off leaves a hidden copy
of the media** (found measuring F73). *Expected:* a backup that doesn't
finish leaves nothing behind. *Observed (read, then shown by a test):*
a backup is written into `.<UUID>.partial` beside the package and
renamed once whole (`ProjectBackups.write`); quitting with nothing
unsaved doesn't wait for it, nor does a crash or a power cut, and
nothing lists or deletes the partial folder afterwards. Off APFS it
holds a real copy of the media, so each one cut off could leave
gigabytes, hidden. Severity 4: disk space, not the person's work,
though a full disk then fails saves. *Fixed:* the next backup of the
project deletes the partial folders in its backups folder first; the
folder is that project's alone, and its backups are written one at a
time, so none of them is under way. *Tested:* a partial folder left
beside a backup is gone after the next, and the whole backups stay;
it fails without the deletion. Quitting still doesn't wait for a
backup, which off APFS would hold the app open for the whole copy
(D12).

### Phase 6
**F128 — *(fixed in `e4806d20`, `33226c20`)* A sound read before a file
swap is kept after it.** *Expected (plan, "Stale results"):* an
asynchronous result is checked against what it was made for before it
is kept. *Observed (read):* `WaveformCache`, `SpectrogramStore` and
`FrameThumbnails` are kept by path and emptied (`invalidateAll`,
`invalidate`) when a file is replaced or changes under its path
(`MediaReplacementController.swift:178,465`); a read already under way
was of the old file, stored when it arrived, and kept for the session,
its URL marked loading meanwhile so the asks in between didn't read
the new file. The spectrogram feeds Audio Keys (`Keyframing.swift:393`),
whose keyframes go into the project and so into exports: severity 3.
*Fixed:* each counts its invalidations, a read is kept only if the
count hasn't moved, and invalidating forgets what was loading; the
spectrogram store still posts its change notice, so a waiting Audio
Keys effect asks again. *Tested:* the guard, not the race: with it off,
a result read before an invalidation is kept. Thumbnails untested (a
static enum over `AVAssetImageGenerator`).

**F130 — *(fixed in `07d1d8dc`)* The graph panels' key monitor and the
click player's observers are never removed.** *Observed (read, then a
test):* `KeyframeGraphHUDs`, one per timeline editor, installed a key
monitor when its first panel opened and never removed it, so every
editor that had shown a graph left one that ran on each key press for
the session; `BeatClickPlayer` added three block observers, one for
every player item's time jumps, and never removed them. *Fixed:* the
monitor goes with the last panel and comes back with the next (since
2026-11-30 the Keyframe Designer's card, which replaced its panel, keeps
it too, `theDesignersCardIsOneAtATimeAndGoesWithItsClip`); the
observers are removed in an isolated deinit, and its timer
invalidated. *Tested:* the monitor's test fails with the removal off;
the observers' removal isn't testable from outside. The other monitors
without a removal are app-wide and installed once on purpose
(`TextEditEnding`, `FieldTextSelection`, `DragPress`,
`WindowInputBlock.blockUnderSheets`).

**F141 — An offline read whose tap runs late completes silent, and the
export saved it.** *Expected:* an export holds all of the mix, or
fails and says so. *Observed (reproduced, F131's holds):*
when a tap's `process` is held for 200 ms or more, `AVAssetReader`
unprepares the tap, stops calling it, and reports `completed` with no
error, the rest of its output silence; in the app, `exportMix` then
saved a file silent after its first 100 ms and returned as finished
(as mixed, 200 and 300 ms, before and after the source audio). Held
after the tap has its audio, nothing in the tap fails: the next source
audio it is handed is stamped hundreds of seconds past its track's end
(628 s and 750 s, for a 2 s track). Mastered, the mix is measured
first, so a silent measurement would set its level. Severity 2: a file
the person takes for their export, without its sound. *Fixed in
`905eed2e`:* an export reads through a mix that keeps an
`AudioMixFaults`, which its taps tell of any buffer they couldn't mix
(source audio failed, no epoch, callbacks overlapping) and of how far
each was handed its track's sound, a stamp past the track's end
counting as a fault; measuring, mastering, the mix, stems and the movie
export check it once read, and fail with "Some of the sound couldn't be
mixed" rather than save, the partial file removed. *Narrowed in
`b41ba745`, so valid exports pass:* a track's span is from its first to
its last segment that isn't empty; the check is against the export's
own range, and a track with no sound in it isn't asked to get anywhere;
buffers without a time are neither progress nor fault. Measured: a
track at its own speed is stamped and handed frames to its end
exactly, from the composition's start, gaps and all; a retimed one
isn't (stamps short or past the end by 0.03 s to 1 s with the speed;
85% to 97% of its frames handed), so a retimed track is judged by its
frames alone, against half its length, where the reads that stop early
stop at a tenth or less. *Tested:*
`TapFaultExportTests` (run alone, `TAP_FAULTS=1`; holds are
process-wide, and with two tapped tracks they crash AudioToolbox):
held 200 and 300 ms, before and after, the as-mixed export fails and
leaves no file, and held 300 ms the mastered one fails at measuring;
unheld or held 100 ms, all the tone is kept. With the check off, the
four held as-mixed exports saved silence: fails without. The whole
suite's exports pass through the same check. Under the Thread
Sanitizer, whose slowdown holds taps unasked, a stems export failed
with this error instead of saving. The movie export, through
`AVAssetExportSession`, held 200 and 300 ms before and after the source
audio, fails, publishes no file and leaves no partial; unheld, it keeps
all its sound; with its check off, the four held saved silence after
0.1 s. A clip whose volume is down to silence, its taps made to go
without their epoch for 30 buffers, stays silent (0.0), exactly 30
buffers counted silenced, and its export fails; with those buffers
passed through instead, it was heard at 0.25. `AudioMixFaultsTests`
cover the check's rules, and `ExportReachTests`, in the ordinary suite,
export as a movie and as the mix a clip a second in, trimmed at both
ends, at 25%, 50%, 200%, 400% and 1,000%, ending in its own silence,
of a length no buffer ends on, and two clips with a gap, and find the
sound where the timeline has it and silence where it hasn't (F142's
tails, known then, fixed since). *Left:* a reader the app makes for the scrubbers
keeps no record, by design; why AVFoundation stops silent rather than
failing is Apple's, reported with F131.
*Retimed tracks (fixed 2026-11-30, `a99378ce`):* a retimed track was
judged only by whether it was handed half its length's frames, from a
measurement made before F142's drain, so a read that stopped 50% to 85%
of the way was saved, and one read from past half its end failed,
counted against its whole length. Measured again
(`RetimedReachProbe`, 12.5% to 3,200%, both algorithms, whole, trimmed,
late, cut to make room and partial reads, mix and movie): every track
is handed frames from the read's first to its sound's end and past it,
a retimed one through its drain, the least margin over 120 whole reads
+0.000 s at its own speed and +0.012 s retimed; no buffer came flagged
as the end of its stream. Retimed stamps run past the sound's end with
the speed: 0.25 s slowed, 0.38 s at 4 times, 1.33 s at 10, 4.5 s at 20
and 11.2 s at 32. A read ending inside a retimed stretch is handed
short by what the stage holds back, up to 0.107 s of source keeping
pitch (0.67 s of the timeline at 12.5%), about 2 ms changing it. So
every track is now judged by frames covering its sound from the read's
start, within 50 ms, a read ending inside a stretch allowed 0.12 s of
its source; at its own speed also by its stamps, as before; retimed,
a stamp more than 1 s plus half its fastest speed past its end is the
hold's fault. Without a drain the rule fails slowed clips' exports
that lose sound (F146, fixed first). A hold of 300 ms after 120, 140 or
160 buffers stops a slowed clip's read 65%, 75% and 86% of the way,
but its tap is also unprepared while held, a fault the lifecycle
counts, so those exports failed under the old rule too
(`TapFaultExportTests.aSlowedClipHeldPartwayKeepsItsSoundOrFails`);
`AudioMixFaultsTests`' cases for the hole, a read starting partway, a
read ending in a stretch and the stamps' margins fail under the old
rule. The whole suite's exports pass under the new one. Found while
measuring: F145, F146, F147.
*Superseded (2026-12-02):* exports no longer read through taps
(`TapFreeMix`, `db1807aa`, F131), so a late tap can't touch them, and
`AudioMixFaults` with `AudioMixFaultsTests` and `RetimedReachProbe` was
removed (`1fda2b4a`); `TapFreeMix` checks each track reaches its sound's
end instead, and `TapFaultExportTests` now requires held taps to leave
exports whole.

**F142 — *(fixed in `1007d207`, trade-off at the composition's end)* A
slowed clip's last tenths of a second export silent.**
*Expected:* a clip's sound is heard to its end at any speed it plays.
*Observed (reproduced, 2026-11-29, `ExportReachTests`):* a 1 s tone at
50% (2 s on the timeline) exports silent (0.0) over its last 0.1 to
0.3 s, as a movie or as the mix or both, in every run (5 of 5 here,
and 3 of 3 at `fe5376f6`, before the taps' changes, so not theirs), and
a 0.5 s tone at 25% over its last 0.3 s in about half (3 of 5 here, 1
of 3 there); at 200% and above the sound is heard to its end. Retimed tracks are also handed 85% to
97% of their length's frames through their taps (F141's measurement),
which may be the same thing: the time-pitch algorithm's tail not
flushed. Severity 3: the end of slowed sound is lost, sometimes.
*Diagnosed (2026-11-30, with programs of AVFoundation alone, no app
code and no tap):* a composition read (`AVAssetReader`, and so
`AVAssetExportSession`) feeds a scaled stretch's time-pitch stage only
to the stretch's end, and where nothing follows on the track the stage
is never drained. A 200–4000 Hz chirp and 10 ms bursts show the sound
in place (burst centroids within 0.2 ms) but its source's last 40 to
60 ms never heard with `.spectral` (end frequency 3775 Hz, last bursts
at 1% of their energy): 0.12 s of the timeline at 50%, 0.20 s at 25%,
0.42 s at 10%, the same with the clip mid-file. Most reads lose that
much and some 2 ms, by the same rates (the intermittence), and not in
pieces: a speed ramp's contiguous pieces lose nothing between them.
`.timeDomain` loses about the same and plays 15–25 ms of source early;
`.varispeed` loses 1 to 2 ms. Following the stretch with an empty one
doesn't help, nor does media past the end of the range read; any media
after it on the track, silence included, does, in step, the stage
ringing on 0 to 26 ms into it. Playback (`AVPlayer` through a tap like
the app's) loses nothing, with or without. Not the taps: the bare read
loses the same. The silence must be in the format of the track's own
file: with a tap, a track whose segments change format (bit depth,
rate, channels or codec) has its tap prepared again and its read stalls
or goes silent from there, which is why `padSound`'s 16-bit silence,
tried first, stopped the app's reads of retimed tracks at about half a
second, caught by F141's check. Silence written in the source's own
settings works from float, 16-bit, 44.1 kHz mono and AAC files alike.
Drained in every read measured, `.spectral` needs 100 ms of it and
`.varispeed` 20 ms. *Fixed:* each retimed clip's track (its own) goes on
with up to 0.25 s of silence in its file's format, never past the
composition's end (`RetimedSoundFlush`), and its tap's reach ends with
its sound, not the silence. *Trade-off:* where the room before the end
is shorter than that, the sound is cut to make it: 40 ms changing pitch
(else F143), and keeping it a tenth of a second, only where the stage
would lose more (slowed to about half speed or less); sped up keeping
its pitch it is left, losing its last 60 ms or so. A codec AVFoundation
can't encode gets no silence and its tail as before (far more than its
tail, it turned out: F146, drained with its own file since). *Tested:*
`ExportReachTests`, as a movie and as the mix, now hear sound from and
to within 30 ms of where it should be and none 30 to 100 ms after, at
12.5% to 1,000%, changing pitch at 50% to 400%, from 16-bit mono
44.1 kHz and AAC files, and cut at the end (5 runs of 5); without the
silence its slowed cases fail. `RetimedSoundFlushTests` cover the
format, the length kept and the cuts.
*Seen since (2026-11-30, once, a whole-suite run at load 5 to 8):*
`aMovieExportPassesAndHoldsItsSound` "at twice its speed" failed
`runOn == nil` (`ExportReachTests.swift:246`), sound heard on past
where it should stop; it passed alone at once, and in the next two
whole-suite runs. Not reproduced; if it recurs, keep the run's log and
read whether the tail was cut (this fix) or the read ran late (F141).
*Again (2026-11-30, once, the pre-commit hook's whole-suite run of
`4bbc48cf`, load 7 to 9):* `aMixExportPassesAndHoldsItsSound` "at
twice its speed", the same `runOn == nil` at `ExportReachTests.swift:246`,
this time the mix; the next whole-suite run passed. The hook keeps no
log, so none was kept: a run through `scripts/run-tests.sh` would.
*And with a log (2026-11-30, the hook's first run through the runner,
`build/test-logs/run-20261130-141755`, kept from the
`worktree-f5-deadline-at-move` checkout):* the movie "at twice its
speed", heard at 1.03002 s after its range ending at 1.0, against a
tolerance ending at 1.03: 0.02 ms, one sample, past it.
*Not at the edge, but timing-dependent (2026-11-30, a review's
question):* exported ten times alone, the movie and the mix of that
case each end their sound (above -60 dB) on frame 48,883, 1.0184 s,
every time, well inside the tolerance. Beside 14 busy processes there
are two outcomes: the mix ends on frame 49,559 (1.0325 s, 676 frames
on, past the tolerance) in 21 of 23 exports, the movie in 3 of 23; the
extra is faint (7 more samples above -20 dB). The same timeline, read
offline, shouldn't depend on how busy the Mac is, so something in the
export's sound path depends on timing: likely how retimed sound is cut
into slices as it is pulled, which the time-pitch stage's output
depends on (F141's taps saw retimed tracks handed 85 to 97% of their
frames). Severity stays low for what is heard, but an export that
differs run to run is a product fault, and the test's tolerance is
kept, not widened, so it keeps showing. `ExportTailRepeatTests`
(`EXPORT_TAIL_RUNS=<n>`) repeats the export and expects one end frame:
it passes alone and fails under load. *Next:* find what sets the
slices (the tap's `maxFrames`, the reader's output slice, the mix
reader's request size), make them fixed, and run that test under load.
*Fixed (2026-11-30, `d9b92506`), by the length rather than the slices,
as a review suggested:* the 18.4 ms tail alone and the 32.5 ms one
under load are the same thing, the stage ringing into its drain, so
each retimed track's tap silences every frame from the end of its last
segment before the drain, ahead of the track's effects. The slicing,
which the export can't fix from outside, no longer decides anything.
`ExportReachTests` now allows 8 frames past each clip's end instead of
30 ms: the old tap fails it every run alone (each keep-pitch retimed
case, movie and mix); with the cut every case ends within 5 frames (5
from the 44.1 kHz file, likely conversion after the tap, the rest 0 to
4), and 16 exports beside 14 busy processes ended on one frame. The
opt-in repeat test was dropped for it. Playback composes the same drain
and so cuts the same way.

**F143 — *(fixed in `1007d207`)* An export of a sped-up clip changing its
pitch can stall for good.** *Expected:* an export finishes or fails.
*Observed (reproduced, 2026-11-30):* reading a composition whose scaled
stretch plays faster than its source through `.varispeed` (Change
Pitch), with nothing after it on its track, stalls in
`copyNextSampleBuffer` and never returns: 15 of 18 bare reads at 2×, 4×
and 10×, none slowed. In the app, a 2 s clip at 200% changing pitch and
ending with the timeline stalled its movie export: the export session's
offline mixer waiting and nothing running, for over ten minutes, three
times. No test had a clip changing pitch, so it went unseen; every such
clip sped up had nothing after it on its track. It stalls every time,
unlike F138's composition reads, which stall only beside the whole
suite; whether they share a cause in AVFoundation isn't known. Severity
2: the export never ends and says nothing. *Fixed:* F142's silence after
the clip drains it (20 ms was enough in every read), and at the
composition's end its last 40 ms are cut to make room. *Tested:*
`ExportReachTests`' clips changing pitch at 200% and 400% and ending
with the timeline, as a movie and as the mix, finish and hold their
sound. *Since (2026-11-30):* the same stall where a read's range ends
inside the stretch, which the silence after it can't reach: F145.

**F132 — *(fixed in `7075fa0a`)* A closed project's analysis and
renders run on, unlocked.** *Expected (plan, "Cancellation"):* closing
a project stops its long work. *Observed (reproduced):*
`ProjectSession.close` released the lock and stopped the file watch
only. The analysis worker loops `while let self`, and the render
scheduler's `await self?.work()`, each holding its owner for the whole
loop, so every asset still queued was analyzed, and every pending
stretch rendered, after the window had gone, each written into a
package no longer locked. Severity 3: the results are the same data,
written through the package coordinator, but another window or Mac can
open the package meanwhile, and the work can go on for as long as a
season of episodes takes to analyze. *Fixed:* `close` resets the
analysis before releasing the lock; the editor lets go of its
renderer's package as it disappears, which stops renders and viewer
copies. *Tested:* a session closed with one asset's scoring held and
another queued scores and writes nothing more (it failed before); the
scheduler stops a render under way when its package is let go. The
view's call isn't tested. *Not covered, recorded:* a script run is the
app-wide `ScriptRunner.shared`'s and goes on after its project closes,
its edits landing on a closed session (nothing lost; scripts are
unconfined by design); and F133.

**F133 — *(fixed in `8e6e1f1d`)* A take recording when its project closes or the app quits is
left in the temporary folder.** *Expected:* a take is never lost
(F9, F80). *Observed (read, not tried):* the recorder is `TimelineView`
state (`TimelineView.swift:40`) writing to `Recording-<UUID>.caf` in
the temporary folder (`AudioRecorder.swift:38`) until Stop moves it
into the project (`AudioRecorder.keep`). Nothing on the close or quit
paths looks at it: `ProjectWindows.shouldTerminate` asks about
exports, draft panels (now draft cards, `DraftCard.confirmQuitting`) and
unsaved edits only, and the timeline's
`onDisappear` doesn't stop it. So a take under way when the window
closes or the app quits stays in the temporary folder, unplaced and
unmentioned. Severity 1, as F80. *Next:* try it in the running app;
then ask before closing or quitting while a take records, as exports
are asked about (`ExportWindow.confirmStopping`), and on going ahead
stop and keep the take where `AudioRecorder.keep` puts it. Not fixed
blind: stopping the take whenever the timeline view disappears could
cut off takes meant to go on across timeline switches
(`recordingTimelineID`). *Fixed (`8e6e1f1d`), as the owner asked:* takes register while they record (`TakesUnderWay`); closing a timeline window or project, or quitting, asks (Keep Recording, or Stop and Keep Take) and on going ahead stops each take and waits until it is on its timeline, before the save question. Tested: the registry, the answer and the wait; the flows themselves aren't driven by a test, and none of it has been tried on screen.

**F134 — *(fixed in `e4bfc9ba`, residual under D6)* A microphone take
in a rebuilt app gets no sound and says only "Nothing was recorded."**
*Observed (reproduced by the owner, on screen):* from the MacBook's
microphone, with the timeline playing and not, Record turned to Stop,
the length stayed at 0:00, and Stop said "Nothing was recorded"; the
pointer went on skimming the timeline meanwhile. *Diagnosed:* the
same `InputCapture` and `AudioRecorder`, run in a test process allowed
the microphone, recorded 1.5 s of sound in 1.5 s, paused and playing
(`InputCaptureProbe`, `RECORDING_PROBE=1`). The app's permission check
read authorized, so no error was raised, yet nothing arrived: each
build `build-app.sh` signs ad hoc is a new copy to macOS, which can
hold the permission for an earlier one. Not confirmed by resetting the
permission yet. *Fixed:* a take with no sound at all 1.5 s in says so
while it records, with what to do, and "Nothing was recorded" says the
same; skimming is held while a take records (it moved the viewer and
played grains into the microphone). *Tested:* stand-in captures, one
silent and one sounding; a skim held and let go; a snapshot of the
warning. *Left:* the cause is the signing, phase 12's gate under D6; a
stable development identity in `build-app.sh` would spare each rebuild
the reset. F59 (another app's sound with permission refused) is
untouched: a process tap gives silent buffers, which count, so this
warning doesn't catch it. *Since (2026-11-30):* on the owner's Mac,
Cortex XDR stops any app signed with the Apple Development certificate
at launch ("Launchd job spawn failed", error 163) and removes it, while
the same app signed ad hoc opens; shown with a minimal app signed both
ways, the certificate itself valid. There `build-app.sh` signs ad hoc
unless `SIGN_IDENTITY` is set, which brings this finding's cause back,
so it also turns recording from inputs off in that build
(`AMVMicrophoneOff`, `MicrophoneAvailability`): the popover says why
and Record stays off for an input, and the recorder refuses one before
asking for the permission. Apps' sound isn't turned off, though its
permission may go the same way after a rebuild (not tried). Tested:
the key read, an input refused and an app recorded with a stand-in
capture, a snapshot, and two builds on that Mac (ad hoc with the key;
with `SIGN_IDENTITY`, the certificate and no key).

**F138 — Composition reads stall for good beside the whole suite.**
*Observed (reproduced three times of three, 2026-11-29):* with
`FrameIdentityTests` in the whole suite, `run-tests.sh` stopped the run
for no test finishing in 120 s, each time inside that suite, on a plain
forward clip: twice an `AVAssetExportSession` waiting on its progress,
once an `AVAssetReaderVideoCompositionOutput`'s `copyNextSampleBuffer`,
reading the same composition with no export session. The samples
(`build/test-logs/hang-20261129-*`) show no thread in the app's
compositor and the main thread idle in its run loop: AVFoundation
waited for frames it never asked the compositor for, or never took
back. Alone the suite has always finished (five runs), and the whole
suite without it passes (2,872 tests). *Why it matters beyond tests:*
the app's exports and background renders read compositions the same
way, beside the viewer's; F4's capture had render tests timing out too.
Severity 2 while it may be a hang an export can meet.
*Counted (2026-11-29, `CompositorCensus`):* AVFoundation makes one
compositor per pipeline, and the census keeps each one's requests. Over
a whole-suite run that stalled, 3,386 requests were started and 3,386
finished; the stalled reader's compositor had been asked for one frame,
drew it and held none. The app's compositor isn't what is waited on.
The stalls with the census were both in the export read of a −37.5%
case, not a plain forward clip; the earlier "plain forward clip" was
said before the runner could name the case (F139). Beside the suite
under added load the check stalled in two whole-suite runs of six.
*Reproduced alone (`ExportStallReproTests`):* reading the export
composition of "24 on 24.000 at -37.5%" 60 times, four at once, stalls
for good in about one read of fourteen (26 of 360), at any frame from
the 6th to the 110th, the reader still `.reading`; one at a time it
still stalls (1 of 60). "29.97 on 24.000 at -37.5%" stalls as often.
Nothing else tried does: forward at 37.5% (113 frames, as long), −50%,
±100%, and a clip passed through followed by one drawn, forwards or
backwards (0 of 660 reads). *Ruled out:* the asset shared through
`MediaTrackCache` (a fresh asset for every composition, 15 of 180) and
the conversion to half floats (the export drawn in BGRA, 19 of 180).
*What the stalling compositions alone have:* the backwards clip's
one-frame pieces round so that its video track runs 21 µs past the last
frame (4666687500/1e9 s for 112/24). The stretch past the clip holds
nothing, so it is drawn, a 21 µs black frame after the last, which an
export writes too; but folding that stretch into the one passed through
before it left the stalls (15 of 360). Drawing every frame through the
compositor, with nothing passed through, did away with them (0 of 180),
as did cutting the track back to 112/24 with `removeTimeRange`, only
because then no read gave a single frame. *Also found:* cancelling a
reader blocked in `copyNextSampleBuffer` from another thread crashed
the process in both runs that tried it (a null read and a CF assertion
in MediaToolbox just past the wait the read blocks in), once let one
go; a watchdog can't cancel a stalled read in the app's own process.
The pipelines' private waits are at MediaToolbox +0x252dc0 (videomentor)
and +0x75e43c (the read) on macOS 26.7.3 (25G342), for a Feedback
report.
*Split (`F138_LAYOUT`):* the "tail" is a 113th piece, 20,833 ns long, at
112/24, and between every two of the 112 pieces is an empty edit of
667 ns: each piece reads 1/48000 s of the file from a moment in
nanoseconds (250004167/1e9), and scaled to 1/24 s it comes out
41,666,000 ns, cut to the microsecond. At −50% and ±100% the moments
fall on 1/240000 s and each piece is exactly 1/24 s, with no empty edit
and no extra piece. Taking out the extra piece left the stalls (14 of
180), as did drawing it and the last frame (9 of 180); taking out the
empty edits as well did away with them (0 of 300, both −37.5% cases).
A passed-through track with sub-microsecond empty edits between its
pieces is what stalls the read.
*Fixed (`4a3055fa`):* a backwards piece's read starts on 1/240000 s
(`reversedPieceTimescale`), a multiple of 48 000 and of the common frame
rates, so each stretched piece is exactly a frame; the moment read moves
by at most 2 µs. Of the 43 cases' export compositions none now has an
empty edit (two had 112 each). `FrameIdentityTests` passes alone (twice)
and beside the whole suite under added load (three runs, no stall; two
of them failed on `ViewerFramingRedrawTests` and `BeatDetectorTests`,
which hold no retimed clip and pass alone). The probe's −37.5% exports
stalled in none of 360 reads, against 26 before. `BackwardsPieceTests`
checks the pieces meet and fails without the change. The extra 20.8 µs
piece past a −37.5% clip's last frame is gone too (`15ee9156`): the
0.3 ns its rounded end left past the frame was given a piece of its own,
which AVFoundation couldn't stretch that short, and now ends the piece
before it. *Left:* the export still writes a frame more than the
timeline holds, as a forward clip at 37.5% does (F140); cancelling a
stalled read crashes the
process (above), which matters if another cause stalls one; and the
check still runs alone (`FRAME_IDENTITY`), to be put back in the suite
once more whole-suite runs show no stall.
*Seen since (2026-11-30, once, a whole-suite run at load 5 to 8):*
`aBackwardsClipsPiecesMeetWithNothingEmptyBetween` "24 on 24.000 at
-100.0%" failed `stamps.count == presented.count`
(`FrameIdentityTests.swift:291`): a count off, not a stall. It passed
alone at once and in the next whole-suite run. Not reproduced; with
the check still run alone, a recurrence would argue for gating
`BackwardsPieceTests` with it.
*A stall again (2026-12-29, once of two runs alone, at `684d7b5b`):*
`FrameIdentityTests` stood for over 9 minutes in the export read of
"29.97 on 24.000 at -37.5%", which had given 25 frames. The compositor had
finished all it was asked for, and AVFoundation asked for no more. The next
run passed in 127 s, and the probe stalled in none of 660 reads of that
case, so whatever is left is rare; F250 may be the same. The Mac's screen
was locked, which wasn't tried apart.

**F140 — An export of a retimed clip whose length ends past its last
frame writes a frame more.** *Observed (2026-11-29):* a clip of 112
frames at 37.5% (forwards or backwards, `FrameIdentityTests`' "24 on
24.000 at ±37.5%") is 14/3 s long, kept to the nanosecond as
4666666667/1e9 s, 0.3 ns past 112/24. The composition ends there, so it
holds a frame at 112/24, 0.3 ns long, and a ProRes 422 export writes it
as a whole frame: 113 frames of 1/24 s, a 2825/600 s movie, where the
timeline holds 112. At −100% the export is 42 frames, as it should be.
The 113th is the clip's own last picture (black before F138's fix of
the 21 µs piece). *Why it matters:* exports of retimed clips can run a
frame long, which shifts anything placed after them in an edit
elsewhere.
*Fixed (`96044fc9`, guards `ee3c054b`), in the model:* the length came
from multiplying by a Double, which CoreMedia rounds to the nanosecond;
a speed of up to four decimal places is now a ratio of integers (37.5 is
75/2), which CoreMedia multiplies by exactly, so 1.75 s at 37.5% is
14/3 s. The clip's whole-frame placement (`coveringWholeFrames`) then
gives a whole number of frames exactly, where it got within a
tolerance. Its policy stays: the nearest frame when within the
tolerance and the footage lasts, else down, so the last frame is always
footage, and ramps go the same way. Placed lengths are worked out, not
stored, so saved projects need nothing done. `RetimedLengthTests` checks
the timeline, composition, player item and ProRes export agree exactly
(`CMTimeCompare`) on 112 frames at ±37.5%, 109 for 41 source frames at
37.5%, 42 at −100% and 38 for a 50%-to-200% ramp, and that the export's
last frame shows what the composition's does; ffprobe counts the same;
the 37.5% clips fail without the change. *Guards:* an export of a
composition less than a microsecond past a whole frame writes up to it
through the session's `timeRange` and logs; the flattener's rule for a
sub-microsecond remainder (F138) logs. Undoing the ratio, both logged
and the export still wrote 112 and 109 frames; with it, neither logged
across the whole suite.
*Follow-on, the whole-frames invariant (`71a86ba4`, `56f4219e`,
`e2a326fc`):* a placed length is exactly a whole number of the
timeline's frames, the nearest with a half rounding up, at a steady
speed or a ramp; the speed decides which source moment each frame shows,
the count how many. It is held as an invariant of the trim, kept by
every edit that changes a length (placing, pasting, retiming, a frame
rate change, opening), not as a stored frame count, which the clip,
not knowing its timeline's rate, can't hold. Speeds that are fractions
of denominator up to 10 000 (continued fractions) are exact, 33.333…%
as 100/3; a ramp's trim is nudged a tick until exact. Two exceptions
round down: where the footage runs out, and a backwards clip, which
rounded up would start before its in-point and show the frame before
it (frame 5 of an in-point at 6, `RetimedLengthTests`, without the
exception). Opening logs each clip it moves (category `Project`, before,
after, difference). An export always stops at the last whole frame and
logs any cut at any size (category `Export`); the black after the
pictures runs to the next frame so sound isn't cut. *Accepted:*
`RetimedLengthTests` passes for 112 frames at ±37.5%, 41 source frames
at 37.5% (109), 33.333…% (126), a ramp (39), 45 frames of a 29.97 source
at 24 (36), 2825/600 s (113), and 109.6 frames forwards (110) and
backwards from a cut (109): composition, timeline, player item and
movie lengths equal the frames exactly, the ProRes export writes that
many by `AVAssetReader` and `ffprobe -count_frames`, and no frame shows
footage outside the trim. The export log was silent across the whole
suite (2,876 tests, `FrameIdentityTests` among them). *Trade-off:*
rounding up carries a forwards clip's trim up to half a frame past its
out-point; pictures stay inside, but sound plays that far on, so scenes
placed on a timeline of another rate overlap by that much of the next
scene's sound (`SceneReviewTests` now allows it). *Left:* speeds not
within a billionth of such a fraction still go by the Double; the
export check reports their sliver.

*Thread Sanitizer, and what it can't see.* The first run reported one
race: `TapContext.prepare` writes on the reader's thread and
`process` reads on the tap's, ordered by MediaToolbox, which isn't
instrumented. Judged a false positive and suppressed in
`scripts/tsan-suppressions.txt` by `race_top:` on `prepare` alone
(first written as `race:` on the whole class, which would have hidden
any later race in the tap; narrowed on a reviewer's note). The
narrowed rule then let through the mirror report, `unprepare` (which
frees the meter's buffer and empties the units) against an earlier
`process`, with the same framework mutexes held on the writer's side;
judged the same and suppressed by `race_top:` on `unprepare`. Blind
spot, accepted for the sanitizer runs: a real race with `prepare` or
`unprepare` as one side. The design rests on MediaToolbox never
overlapping them with `process`, which no run here has disproved and
none can prove; if it ever did, `unprepare` would free `weighted`
under `process`, so freeing it only in `deinit` is cheap hardening to
consider with F131. *Runs:* the second stopped on F131's crash; the
third ran 726 tests with no race in the app's code (a thread leak
inside CoreMedia only) and no crash; a fourth, of the sound suites
alone, ended in a SEGV inside the sanitizer's own allocator
(`__tsan::MetaMap::AllocBlock`, under `AVAssetReader.startReading`),
an artifact of the instrumentation. In the third and fourth, about a
dozen sound tests read the mix as silent (0.0 for 0.25), which they
don't without the sanitizer or run alone under it; a probe logging each
tap's source audio found every call succeeding. Whether that is
loose-ends.md's load-sensitive silence or the sanitizer's slowdown
isn't told apart here, so it isn't evidence for F5 either way.
*Replaced (`bb5f912a`):* the blind spot was real; MediaToolbox does
call `unprepare` under a slow `process` (F131). The taps' shared state
now goes through `AudioTapLifecycle`'s atomics, which the sanitizer
sees, and both rules are gone. Run without any, the sound suites and
200 tapped swaps reported one race: the context's initializer, on the
thread that made the mix, against the first `process` reading the
`lifecycle` it set, on the tap's thread. It is the one rule left,
`race_top:` on `TapContext.init`. The reasoning, which is a judgment
and not a proof: the initializer returns before the tap is made, and
the tap's callbacks reach the context only through the pointer handed
to `MTAudioProcessingTapCreate`, which MediaToolbox carries to them;
that publication, not the order in time alone, is what must make the
initializer's writes visible, and the sanitizer can't see it. So the
rule narrows what's hidden to races with the initializer as one side,
but would hide one if MediaToolbox ever published the pointer without
that ordering. With it, three runs: two with no report and every test
passing, none of the sound tests reading silent (why not, this time,
isn't established); the third crashed inside `GetSourceAudio` (F131)
with no report. After the protocol's second version, again no report
over `AudioTapLifecycleTests` (the two-thread schedules among them)
and 300 swaps, twice. The run over the sound suites is incomplete, not
a pass: of 104 tests started, 44 passed and two failed (a read silent,
a stems export failing with F141's error) before AudioToolbox crashed
(F131); the rest never finished, and it printed no race report before
then.

**F144 — *(fixed in `82004e19`)* A
designer's Done undoes an edit made elsewhere with its own.**
*Expected:* an edit made elsewhere while the motion designer or the
Keyframe Designer is open (in a Timeline window, by a script, an import
finishing) is a step of its own under the designer's, so undoing the
designer's keeps it, as `docs/motion-designer.md` said. *Observed
(2026-11-30, while building the Keyframe Designer's undo, `c7738a07`):*
the history holds both back and Done records them as two steps, the
edit elsewhere first (`MotionDesignController.tearDown`,
`KeyframeGraphHUDs.endSession`), but both are registered in Done's
event, and the editor window's `UndoManager` groups by event, so one ⌘Z
takes both back, and one redo brings both. Nothing is lost: undo and
redo move them together. `KeyframeDesignerCardTests.anEditElsewhereIsKeptWhetherDoneOrCancelled`
holds the grouped behaviour (one group for Done's press, as the event
makes); the designers' docs now say so. It has been so since the motion
designer's Done was built. *Next:* record the designer's step on the
next turn of the run loop, in an event group of its own, or end the
event's group before it and open another (`groupingLevel`, at the risk
of an unbalanced group if the run loop closes it too); either with an
event test that edits a second clip while a designer is open, presses
Done and checks one ⌘Z keeps that edit. *Fixed (2026-11-30):*
`ProjectHistory.endDesigner` ends the hold and records both steps, and
between them ends the event's group and begins another, which the
event's end closes in its place; neither step merges with an edit just
before or after. Leaving the next registration to open a group of its
own, as a proposed fix had it, raises on this macOS ("must begin a
group before registering undo"): Foundation prepares event grouping
once an event. Probes outside the app, in a plain run loop and in a
real `NSApplication.run` loop, closed the begun group at the event's
end with no exception, and undo and redo took one step at a time,
also when ⌘Z came in Done's own event. Under event grouping a group
begun at level 0 opens the event's around it, so a caller's group
shows as level 2 or more: Done pressed inside one is refused before
anything changes (a beep, the designer left open), since ending one
group there makes only siblings inside theirs. During an undo or redo
(the Keyframe Designer closing because its clip went) both are
registered in that group, as before. *Verification:*
`DesignerDoneHistoryTests` (an event-grouping manager, real run loop
turns: two steps, either alone, Cancel, no merging, a caller's group,
repeats), `KeyframeDesignerCardTests` and, under `UI_EVENTS`,
`KeyframeDesignerInteractionTests.doneByItsKeyIsUndoneApartFromAnEditElsewhere`
(⌘Return as a real event, the event's own group closing) all fail with
the boundary taken out. The motion designer's Done goes through the
same call, tested at the history; no event test drives its panel. The
owner pressed Done in the running app after an edit elsewhere and one
⌘Z kept that edit (2026-11-30).

**F145 — A read of the mix ending inside sped-up sound can stall for
good.** *(fixed in `19faf4f9`)* *Expected:* a read of the mix ends, whatever its range.
*Observed (reproduced without the app, 2026-11-30, while measuring
F141's reads):* an `AVAssetReaderAudioMixOutput` read whose
`timeRange` ends inside a scaled stretch played faster than its source
is handed sound to a frame or so short of the range's end (0.999 s of
0.5–1.5, its last stamp 1.4990) and `copyNextSampleBuffer` never
returns, the process idle. The same with the app's taps, with the
time-pitch algorithm alone, and in a composition of AVFoundation's
alone; the same every time for a given case, alone or eight at once.
Which ranges stall is irregular: in a 2 s clip at 200% `.varispeed`
(Change Pitch), every range from its start ending at 0.1 s to 1.1 s
stalls and those ending at 1.15 s or later don't; 0.5–1.5, 1.0–1.9 and
1.5–1.6 stall, 0–1.5 and 0.3–1.77 don't; in a 12 s clip 0–0.5 stalls
and 0–0.3 doesn't. `.varispeed` at 200% to 400% stalls most, `.spectral`
(Keep Pitch) at 300% and 400% at some lengths (0.15, 0.25 and 0.8 s
from the start); none slowed, at 125% or 150%, or at the clip's own
speed. Of 96 ranges of 2 and 4 s ending at random inside an 8 s clip,
at 200% and 400% with both algorithms, none stalled. It is F143's
stall, which needed nothing after the stretch on its track, met at the
read's end instead: F142's silence after the clip is past where such a
read stops, so doesn't help. Cancelling a stalled reader from another
thread (`cancelReading`) crashed the test process in
`FigSemaphoreWaitRelative` (`EXC_BAD_ACCESS`), so a timeout can't free
it. *Where the app reads like this:* exports read from the
composition's start to its end, or to its last whole frame (F140), so
don't. The scrubbers do, through `MixReading.read`, which stalls on the
ranges above (0.5–1.5 and 1.9–2.0 of a 2 s clip at 200% changing
pitch): `ScrubAudio` reads 4 s from a second before the playhead,
`TapeScrub` 2.25 s pieces ending on 2 s boundaries. At their sizes,
across clips 1 to 11 s long sped up 200% and 400% with both
algorithms, none stalled (`ScrubAudio`'s windows 0 of 60, `TapeScrub`'s
pieces 0 of 72); not tried in the app. One that did would block its
scrubber's serial queue for good: no scrub sound until the project
reopened, and a caller awaiting a grain never resumed. Severity 2, a
hang, not reproduced in the app. *Tested:* `RetimedRangeStallProbe`
(`STALL_PROBE=1`, one case a process, set by `STALL_SPEED`,
`STALL_PITCH`, `STALL_FROM`, `STALL_TO`, `STALL_TARGET` and
`STALL_READ`: `tap`, `pitch`, `scrub` or `bare`, the last without the
app) leaves a stalled read blocked and ends its process. *Next:* keep
the scrubbers' reads from ending inside a stretch played faster than
its source: end the read at the stretch's end or its drain silence and
keep only the samples wanted, or read such a track in pieces ending at
its stretches' ends; then a test that reads the stalling ranges above
through `MixReading.read` and ends. Report the bare reproduction to
Apple with F131's.
*Fixed (2026-12-01, `19faf4f9`):* `MixReading.read` makes a read that
would end inside a sped-up stretch, or less than its stage's drain
after it, from a copy of the composition whose sped-up sound is cut
where the read ends and followed by the cut segment's own source at its
own speed. Media after the stretch within the read drains the stage, as
F142's silence does at a clip's end. The copy is read for the drain's
length past the end (`RetimedSoundFlush.drain`: 40 ms changing pitch,
100 ms keeping it), which is then dropped, so a read is never longer
than asked. Reading on to the stretch's end and its silence instead
also ends (1.9–2.25 and 0.5–2.25 of the 2 s clip read whole), but costs
the rest of the stretch every grain: 0.25 s for 29 s of a 30 s clip at
200% or 400%, either algorithm, too slow for tape scrubbing through a
stretch of minutes. And a read ending exactly at the stretch's end
(1.9–2.0) stalls, so reading in pieces that end there is no remedy.
`ComposedAudioTrack.sources` keeps the sources each track was built
from, with their assets, so the copy is made synchronously on the
scrubber's queue, from the cut segment's own source, so the track's
format doesn't change partway. `MixReadingTests` reads twelve ranges
that stalled (2 s clips at 200% to 400% both ways, a 12 s clip, AAC
and 16-bit mono 44.1 kHz sources). Each returns the samples asked for,
the same as a read running on past the stretch but for the stage's
look-ahead at the end: changing pitch, the same to within the last
10 ms; keeping it, first differing 35 to 40 ms from the end, in phase,
within 1 dB. On the old read the run hung in `copyNextSampleBuffer` and
the runner stopped it (`hang-20261201-141647-*`; fails without). The
probe with `STALL_READ=scrub` ends, reading what was asked, for all 16
ranges mapped above, in about 0.1 s each. The scrubbers', skimming and
export-reach suites pass. *Left, the owner's:* scrubbing and
tape-scrubbing across long sped-up clips in the running app, and the
bare reproduction to Apple with F131's: `STALL_READ=bare` still stalls,
since it is AVFoundation's.
*Fallback (2026-12-01, `c3c38b0d`, from a review of the fix):* where
the cut couldn't be made (no source matching the segment, or the
insert failing), the read was made as asked, silently: the read that
stalls. It now reads on to the end of each such track, past its sound
and its drain (or to the composition's end, as exports read), at the
cost of the rest of the stretch measured above; only a track with
nothing after its sound is read as asked. Both are logged ("Reading the
mix: …"), and `MixReading.drained` says which was done. The cut is made
for every format the export suites use (float, 16-bit mono 44.1 kHz,
AAC at 48 and 16 kHz, Opus in CAF, MPEG-4, Ogg and Matroska, AC-3);
with the sources taken away, three stalling ranges read on and return
what was asked, and with the old fallback hung (fails without). The
tests read on a dispatch queue of their own, as the scrubbers do: 21
cases each blocking a cooperative thread at once left none for what the
reads wait on, and every read stalled, those that end too.

**F146 — *(fixed in `07e1d142`)* A slowed clip whose silence can't be
written ends its read early.** *Expected:* a clip's sound is heard to
its end at any speed it plays. *Observed (reproduced, 2026-11-30, while
measuring F141):* F142's drain is silence written in the clip's file's
own format, and a format AVFoundation reads but can't encode (MP3,
AC-3, E-AC-3, MP1 and MP2, AMR) got none, which F142 took to lose the
tail as before. Measured with MP3 and AC-3 files, a slowed clip's read
without it ends anywhere in the clip's last stretch, the mix read and
the movie export alike, and differently from run to run: at 50%, 0.16 s
early; at 25%, 0.33 s; at 12.5%, 0.37 to 0.71 s; at 3.125% the read of
a 2 s clip ended 0.06 s in, the rest of the mix not written. The same
reads drained are handed all their sound. Severity 3: sound lost, up to
nearly a whole slowed clip, from formats common in films' sound.
*Fixed:* where silence can't be written, the clip's track goes on with
up to a quarter second of its own file, unscaled, from where the clip's
sound ends in it (or its start where too little is left), never past
the composition's end, with F142's cut to make room; the tap silences
it, as it does from the sound's end, and `flush` returns where each
track's sound ends (`ComposedAudioTrack.soundEnd`), since the drain can
no longer be told by its file. Measured on AC-3 at 3.125% to 50%, two
runs, every whole read was handed its sound (+0.076 s at the least).
*Tested:* `RetimedSoundFlushTests` (an AC-3 clip goes on with its own
file, unscaled, from its sound's end, and its end is returned: fails
without by construction); `ExportReachTests`, slowed 50%, 25% and 12.5%
and cut at the end, from AC-3, as a movie and as the mix. Without the
drain, the same cases from MP3 failed in one run of one (4 issues);
since MP3 isn't imported (owner's decision, `2d0c39fa`) they read AC-3,
not tried without.

**F147 — *(fixed in `15254e41`, trade-off: a decoded copy of the
whole file)* Sped-up sound from a compressed file stalls the read and
the export, from a speed that falls with the file's sample rate.**
*Expected:* an export finishes or fails.
*Observed (reproduced, 2026-11-30, first by `RetimedReachProbe` with
`REACH_SOURCE`):* a 2 s clip at 3,200%, Keep Pitch, from an AAC, AC-3
or MP3 file, starting at the timeline's start, stalls the mix read and
the movie export for good, every time, trimmed at its start or not,
drained or not; from a 32-bit float file it reads through.
*Mapped (2026-11-30, without the app or a tap,
`scripts/retimed-stall-repro.swift`, one case a process, a 440 Hz
tone made compressed by `afconvert`):* the read hands over one
4,096-frame buffer and then nothing, with a tap or without, so the
app's taps aren't in it. What decides it:
- *The file's format.* AAC, stereo or mono, and ALAC stall; 16-bit,
  24-bit and float PCM never did: at 3,200%, both algorithms, 8 to
  48 kHz, read whole, from inside the stretch and a second in, and
  exported whole and in part, with a tap and without (80 cases). Not
  bytes, since mono stalls where stereo does, nor packets, since
  ALAC's hold 4,096 frames and AAC's 1,024: the decoder's path.
- *The speed, from a cliff below 32×.* Reading the mix, Keep Pitch
  stalls from 24.8× (48 and 96 kHz AAC), 22.8× (44.1 kHz), 22.4×
  (22.05 kHz), 25.1× to 25.8× (8, 16, 32 kHz) and 25.2× (ALAC);
  3,199%, 3,000% and 2,800% stall as 3,200% does, so it isn't an edge
  at 32×. A grid from 10× to 32× at 22.05, 44.1 and 48 kHz passes
  below the cliff and stalls above, every step. Change Pitch and Time
  Domain read the mix through to 32×.
- *The movie export stalls lower, falling with the file's sample rate,
  Change Pitch too.* With the app's preset (ProRes 422, LPCM sound),
  Change Pitch stalls from 5.7× at 8 kHz, 11.2× at 16 kHz, 15.6× at
  22.05 kHz, 22.9× at 32 kHz, 31.8× at 44.1 kHz and about 32× at
  48 kHz; Keep Pitch from 5.5×, 10.4×, 13.7×, 20.1×, 22.7× and 24.8×.
  So AMR, which is 8 kHz, can't be exported sped past about 5×, and a
  16 kHz voice memo not past 10×. Time Domain reads through at 32×,
  but its export stalls for 16, 22.05 and 32 kHz AAC.
- *Where the read starts, not where the clip does.* A clip a second in
  reads through when read from the timeline's start, as an export is,
  but a read starting at its stretch or inside it (from 0.99, 1.0 or
  1.5 s) stalls, as does a read from 1 s into a clip at the start.
  2,048 frames of the file at its own speed before the stretch let
  it through (1,024 don't), as do 0.1 s of nothing (0.001 s don't).
  A stretch one buffer long (0.05 s at 3,200%) reads through; 0.1 s
  stalls. The stretch's length doesn't move the cliff.

Severity 2: the export never ends and says nothing, as F143, and not
only at 32× or keeping pitch. *Ruled out as fixes:* capping Keep Pitch
under 32× (the cliff is lower and moves with the file); keeping the
stretch off the composition's first moments (a read or export of a
range starting in it still stalls, as playback seeking into it might;
playback isn't tried); Time Domain above 20× (its export stalls at
lower rates). *Fixed (`15254e41`):* sound played faster than its
source from a file that isn't linear PCM plays from a decoded copy
(`DecodedSoundCopies`): the whole file's sound as 24-bit CAF at its own
rate, with its channels and their layout, made once and kept beside the
stereo copies, named for the file's stamp. Any speed-up, not only
above a measured cliff, since the cliff moves with the file's rate and
the algorithm. A panned mono clip already played from its stereo copy,
which is PCM. Without the copy the viewer plays the file and an export
stops saying why. *Trade-off:* the first build after a compressed
clip is sped up decodes its whole file, in the viewer too (a 10 min
48 kHz stereo file is about 170 MB and some seconds), where a copy of
only the stretches played would be smaller but would be remade as
trims move. *Tested:* `ExportReachTests` exports 64 s of 48 kHz AAC at
3,200% keeping pitch from the timeline's start and 24 s of 16 kHz AAC
at 1,200% changing it, as a movie and as the mix, held to the same
checks as every case; without the copy the movie export of the first
stalled for good (sampled: `AVAssetExportSession` with every media
thread in `FigSemaphoreWaitRelative`). Its boundary check allows 8 of
the file's own frames past a clip's end, measured 23 at 48 kHz from a
16 kHz file, converted up after the cut. `DecodedSoundCopiesTests`: the
copy holds the file's decoded sound sample for sample (48 kHz stereo,
16 kHz mono, 5.1 with its layout); only sped-up compressed sound plays
from it (not slowed, at its own speed or from PCM); a copy that can't
be made stops the export, and the viewer plays the file.
*Playback (tried 2026-12-01, the repro's `play`, an `AVPlayer` with a
passthrough tap counting frames that hold sound):* played from the
file, sped-up compressed sound doesn't stall but goes silent. The clock
runs on to the item's end, the tap is called throughout and the item
never fails, but after the first buffer or few (4,096 frames at 48 kHz)
it hands silence: from the start and seeked into the stretch alike.
Unlike the export, the cliff doesn't move with the file's rate: whole
to 18× at 8, 16, 44.1 and 48 kHz, partly silent from 19× to 20×,
silent from 24×, for all three algorithms (Varispeed too, which reads
offline through to 32×) and ALAC; 16-bit PCM is heard whole at every
speed tried. So before the copy the viewer was silent past about 19×, and
where the copy can't be made it still is, saying nothing: kept, since
the file is all there is then. *Tested:* `SpedUpPlaybackTests` plays
the viewer's composition through a real player, 32× keeping pitch from
AAC from the start and seeked a second in, and 24× changing pitch from
16 kHz AAC seeked in, held to the tone's level through the stretch
(heard 0.16 to 0.18 of 0.18); with the copy kept from being made, all
three failed (0.0, 0.0, 0.015). *Report (drafted, not filed):* in the
main checkout's `build/f147-apple-report/`, the Feedback text, the
repro with its tones, every run's log and a `sample` of a stalled read
and export (every media thread waiting, none running). *Next (the
owner):* take the `sudo spindump` during a stall that its README gives,
and file it with F131's and F145's; and try it in the running app:
export a long AAC clip sped past 25×, and seek playback into the
stretch, noting how long the first build waits for the copy. Changing
pitch, playback also starts late, from PCM as much (F149).

**F148 — *(fixed in `bd8547a1`)* A test run that hangs before any
test has finished is never stopped.** *Expected:* `scripts/run-tests.sh` samples and stops a run
with no test finishing for `STALL_SECONDS`. *Observed (reproduced,
2026-12-01):* `STALL_SECONDS=40 scripts/run-tests.sh --filter
ExportReachTests`, with F147's copy switched off so a movie export
stalled, ran 84 minutes until stopped by hand. Its log was still
empty: the test process's output, written to a file, hadn't reached
it, though some 20 cases had finished, and the watchdog counts quiet
time only once a finished test is in the log. So the commit hook's
run, which goes through the same script, would wait for good on a
hang that comes before its output is first written. Severity 3: it
hides a hang the script exists to catch, in the tests' tooling only.
*Next:* count quiet time from the run's start, or from the log's last
growth, and have the test process's output written as it comes
(line-buffered, or a pseudo-terminal); a run of a test that waits for
good, stopped within `STALL_SECONDS` with its sample kept. Take it with
F150, whose hook runs the same script. *Fixed:* the run goes through a
pseudo-terminal (`script -q /dev/null`, with `NO_COLOR` and
`TERM=dumb`), so the build's and the tests' output reaches the log line
by line; and before the first test finishes, quiet is time since the
log last gained a line, held to `FIRST_STALL_SECONDS` (300 s by
default, for a long build step), the main actor's watch's lines not
counting, since its reports would keep a hung run going. After it, the
rule stays no test finishing for `STALL_SECONDS`. Quiet is wall-clock
time, so a run across the Mac's sleep is likely stopped on waking.
*Tested:* `RunnerHangProbe` (gated by `RUNNER_HANG`), a test that never
ends: alone, with `FIRST_STALL_SECONDS=20`, the run was sampled and
stopped in 42 s, the build included; beside a test that passes at once,
`STALL_SECONDS=20` stopped it in 47 s with the pass in its log, where
the previous script still ran after 90 s with only the build's output
logged. No test process was left either time.

**F150 — *(fixed in `9ad8a96b`, `576b084e` and `2748845e`, residual:
F151)* A commit goes through untested when the commit hook's run ends
without a verdict.** *Expected:* a commit that touches Swift is made
only after `scripts/run-tests.sh` passes (`.claude/hooks/check-before-commit.sh`,
whose exit 2 blocks it). *Observed (reproduced once, 2026-12-01, the
commit of F147's playback test, `d86970fc`):* the hook's run started at
07:43:56; its log (`build/test-logs/run-20261201-074356.log` in that
worktree) ends mid-line with no summary at 07:55:31, the second the
commit was made. Inside it, `MainActorWatch` jumped from 3 s straight
to 117 s and later to 436 s with no steps between, as if the whole
process had been held, and the player and analysis suites waiting on
it timed out. The same tree's next run, by hand, passed whole (3,014
tests in 125 s, `run-20261201-075624`). So a hook stopped before it
answers, by its 300 s `timeout` in `.claude/settings.json` (shorter
than a slow build and run) or otherwise, counts as a pass. Severity 3:
the check meant to keep failing commits out can be skipped without a
word, in the tooling only. *Next:* have the hook bound its own run
under the settings' timeout (`run-tests.sh` with a deadline) and exit 2
with the log's path when it runs out, and raise the timeout to fit a
cold build and a run; then a commit whose run is made to hang, blocked.
With F148, whose watchdog the hook's run relies on. *Cause:* the Mac's
sleep. Its power log (`pmset -g log`) has the run start at 07:43:56 in
a dark wake from Deep Idle, a `caffeinate` assertion having ended at
07:43:25, and the Mac asleep 07:44:10 to 07:44:45, 07:45:30 to 07:47:28
(118 s: the watch's 3 s to 117 s) and 07:48:14 to 07:55:31 (437 s: its
436 s), when a keypress woke it, the second the log ends. So the hook's
300 s timeout, counting the time asleep, ran out during the sleep and
fired on waking, and Claude Code let the commit go ahead. *Fixed:* the
hook runs the build and the tests in the background and stops them
itself at `AMV_COMMIT_DEADLINE` (540 s from its start), exit 2 with the
log's path; it passes a commit only on `run-tests.sh`'s `PASS`, written
into `AMV_VERDICT_FILE`, with a zero status, so a run stopped, cut short
or ended any other way blocks; `run-tests.sh` stops its run on TERM, HUP
or INT and when its caller has gone, so no test process outlives a
killed hook (`9ad8a96b`). The hook holds `caffeinate -i -s` while it
works (`576b084e`), and the settings' timeout is 1800 s, far past the
deadline, since both fire as the Mac wakes: a sleep ending between them
is a block, not a race (`2748845e`). *Tried:* with `RunnerHangProbe` in
the whole suite, a 60 s deadline blocked with exit 2 at 65 s; TERM and
KILL sent to the hook mid-run left no test process after 4 to 5 s, the
KILL's run logging that its caller had gone; a normal run passed 3,016
tests and exited 0 in 140 s; `caffeinate`'s assertions are held while
the hook runs and gone after. Not tried against a real sleep, nor
through Claude Code's own timeout. A sleep past 1800 s, with the lid
closed on battery where `caffeinate` doesn't hold, is F151.

**F151 — A commit can still go through untested when the Mac sleeps
past the commit hook's timeout.** *Expected:* as F150's. *Observed
(suspected, from F150's power log, 2026-12-01):* Claude Code's hook
timer counts time asleep and fires as the Mac wakes, as the hook's own
deadline does, so a sleep that ends past both, 1800 s after the hook
started, is a race the hook can lose, and a hook stopped by the timeout
lets the commit through. `caffeinate -i -s` keeps the Mac from idle
sleep and, on AC power, from system sleep while the hook runs, but not
a closed lid on battery. Severity 3, as F150's, made rarer. *Decided
(the owner, 2026-12-01):* no further hooks, so not the git `pre-commit`
hook first proposed (refusing a commit without a recorded `PASS` for
its tree). Instead `run-tests.sh` itself holds `caffeinate -i -s` for
every run, by hand, in CI or from the hook, and when the Mac sleeps all
the same (`sysctl kern.sleeptime` changed during the run) a run that
didn't pass is stopped and started again with its own log, up to
`SLEEP_RESTARTS` (3) times, the sleep checked before the stall so a
wake isn't taken for a hang. *Tried:* with `SLEEP_MARK_FILE` standing
in for the sysctl and `SLEEP_RESTARTS=1`, a run whose mark changed was
restarted, and a second change failed it saying the Mac had slept,
nothing left running; the whole suite passed through it (3,016 tests).
Not tried against a real sleep, nor whether a dark wake's maintenance
sleep moves `kern.sleeptime`. What is left is accepted: the restart
keeps a run's result honest, but a sleep ending past the hook's 1800 s
timeout still lets Claude Code's timer fire first on waking.
*Closed (the owner, 2026-12-01):* no longer an issue.

**F129 — *(fixed in `e603454a`)* The mix's render path allocates on the audio thread.**
*Expected (plan, "Real-time audio"):* the taps, `AudioEffectUnit` and
`EqualizerFilter` don't allocate, lock or call into Swift concurrency
on the render thread. *Observed (read):* each buffer builds a Swift
array of channels (`AudioLevelTap.swift:401–409`,
`EqualizerFilter.swift:77–86`), works out the equalizer's settings
and their sections from its controls (`Equalizer.settings(of:at:)`,
`appendSections`), and reads Audio Unit controls through
`values(at:)`, which returns an array; filter state is made again when
bands change. `MixCurves` takes an `OSAllocatedUnfairLock` for a copy
of three dictionary references, short and priority-donating, so that
part stands. `MixTimeMap`'s comment says nothing is allocated there,
which is true of it alone. Severity 4: under load, a dropout in
playback, not a wrong result; export reads the mix off the real-time
thread. *Next (phase 9):* measure allocations on the audio thread
while a heavy equalized project plays (Allocations, filtered by
thread), then keep the channels in fixed storage and work settings out
when the curves change (`MixCurves.replace`), not per buffer.
*Measured (2026-12-02, `AudioThreadAllocationTests`):* libmalloc's
`malloc_logger` hook, with the taps marking each thread while it runs
the app's own mixing (`AudioTapFaults.markMixing`, leaving out
MediaToolbox's getting of the source audio), counted what an offline
read of two tones allocated, each clip through an EQ sweeping a bell and
a shelf with a band switched on halfway, a compressor with its threshold
keyframed, a limiter and voice isolation, metered as the viewer meters:
about 360 buffers. In a release build, 12,350 allocations, about 34 a
buffer: most in `EqualizerFilter.process` (the settings glided every 32
frames, each a new array), then `Equalizer.settings(of:at:)` at each
buffer's start and end (the controls' values, the bands, their sort),
the tap's array of channels, each Audio Unit control's keyframed value
(`AnimatedValue.value(at:)` interpolating a new `ComponentValue`), and
`EqualizerSpectrum.shared` made the first time a buffer read it. In a
debug build, 1,056,149: unspecialized, the standard library's iterators
allocate, so every `for … in` over a range did, per sample in the
filters. Lock waits weren't measured. *Fixed:* the curves are compiled
off the audio thread whenever `MixCurves` is made or replaced
(`MixCurves.Compiled`, `Export/SoundCurves.swift`): each volume and pan,
and each sound effect control, as a `ScalarCurve` (one component's
keyframes in a flat array, read by a search of its own, giving what
`AnimatedValue.value(at:)` gives: `SoundCurvesTests` checks 200 random
keyframed values with eases, holds and missing components), each EQ as
an `EqualizerPlan` (which `Equalizer.settings(of:at:)` now reads too, so
the graph and the sound agree), each Audio Unit's controls as a table of
parameters (`AudioEffectUnit.parameters(of:)`), clamped through a
`ControlClamp` looked up once, not the effect registry. A buffer reads
the compiled set once, through one short lock where it took one for each
stage's gains, and looks its effects up by ID. The epoch holds room for
the channels and both K-weighting filters; `EqualizerFilter` holds its
settings, sections and their state at their largest, made with it; the
audio thread's loops are `while` loops. After a first read (the Swift
runtime filling its caches of types and conformances the first time
each is used), a second counted 2 allocations, debug and release alike:
one Audio Unit's own first render inside `AudioUnitRender`, and the
runtime's state for a new thread's first checked access (each offline
read runs on a new thread; a player's audio thread makes it once). The
test allows those two kinds, at most one first render a unit, and fails
on any other; before the fix it failed with 1,055,900. Its hook checks
itself: an allocation made on purpose as counting starts must be counted
(a release build had optimized away the first such probe), so a macOS
that stopped calling `malloc_logger` fails the test rather than passing
it. *Timing (`TapTimingProbe`, release, run alone):* no worse within
its noise. The heavy project (eight layers with every sound effect)
playing took at most 8.6%, 8.3% and 6.0% of a buffer's length before,
10.2%, 6.8% and 11.2% after; offline 6.8%, 6.9% and 6.9% before, 7.1%,
6.7% and 8.6% after; voice isolation's own unit is most of it (alone,
14% to 18% either way), and each effect alone was the same or less
(the EQ offline 2.8% before, 0.2% after). *Left as they are:* the
compiled curves and the meter (`MixLevelMeter.record`) are reached
through `OSAllocatedUnfairLock`s, and the EQ's spectrum through one
while a graph shows it: short, priority-donating, and held elsewhere only
to copy or read a few values. A set of curves replaced while a buffer
holds it is let go of on the audio thread, freeing it there, once per
edit at most.


### Phase 7

**F153 — *(fixed in `da021c13`, with F157)* A clip in another color space
than its timeline's was drawn and exported wrong.** *Expected (plan,
"Color"):* each source's transfer function and primaries converted to the
timeline's exactly once, and the export tagged as its pixels are.
*Observed (measured, `ColorConversionProbe`, `COLOR_PROBE=1`):* nothing
converted a clip from its color space to the timeline's. Drawn, an SDR
Rec. 709 clip in a Rec. 2020 PQ timeline was handed on with its SDR
values, SDR white at 0.994, about 9,000 nits as PQ; exported, the file was
tagged Rec. 709 (its source's), white clipped to 1.0 and the orange (0.9,
0.45, 0.1) became pure red. A PQ clip in a Rec. 709 timeline came out a
light grey (0.574). Passed through, either was exported unconverted under
its own tags; an SD clip tagged SMPTE C in a Rec. 709 timeline, drawn and
exported, was tagged SMPTE C and shifted. `MediaClip.colorSpace` was used
nowhere in drawing, the compositor read a clip's values as the
timeline's, and the video composition named no colors. Severity 3, gate
proposed blocking. *Fixed:* every frame of footage is converted as the
compositor reads it (`ColorConform`, `Drawing.picture`): decoded with its
own curve to linear light in the Color kernel's scale (1.0 at reference
white: 100% in Rec. 709, 203 nits in PQ, 75% in HLG), taken to the
timeline's primaries by a 3×3 matrix worked out from the chromaticities,
and encoded with the timeline's curve, so SDR white lands at 203 nits in
PQ (BT.2408). HDR into SDR keeps values below 90% of reference white and
rolls brighter ones off toward 1 by the largest channel, so hues hold and
nothing clips hard; reference white lands at 95% (chosen as the simplest
curve that keeps white near white and leaves highlights room). A source's
colors are its track's tags, or for an untagged track the tags the
decoder puts on its first frame, read once per file on a queue of its own
(a read blocks its thread, F159): an untagged SD file is SMPTE C with the
601 matrix, as the decoder takes it. The frames' own tags couldn't be
used: with the video composition naming the timeline's colors, which it
now does so the export is tagged as the timeline, AVFoundation retags the
frames it hands a custom compositor as those without converting them
(measured on first frames only: it converts the rest, F235; this is also why `COLOR_CONFORM=1` once seemed to do nothing).
A clip passes through only when its colors are its timeline's; on a 10 s
1080p clip, drawing and converting it cost no measurable export time over
passing it through (0.28 to 0.35 s either way, within run-to-run noise).
The render cache's format version is 7, so renders made unconverted
aren't reused. Described in `docs/rendering.md`, "Source colors".
*Verified:* `RenderingChecksTests.f153AClipIsConvertedToItsTimelinesColors`
over SDR in PQ, PQ in Rec. 709, SMPTE C in Rec. 709 and the two
same-space cases, passed through and drawn, against conversions worked
out apart from the app (SDR white 0.5807 in PQ, PQ white 0.9741 in Rec.
709), with the export's tags and values; run before the change, every
converted case failed in its values and its export's tags.
`ColorConversionProbe` now gives SDR white 0.581 in PQ, PQ white 0.974 in
Rec. 709, and passed-through and drawn frames that agree.
`FrameIdentityTests` passes, run alone; the whole suite passes (3,050
tests). The shared gray test movies (`writeMovie`) are now tagged Rec.
709: untagged at 128×72 they read as SD and were no longer passed
through, which two passthrough tests rely on. *Not covered:* HLG and
full-range sources, Display P3 stills beside video, and a nested timeline
in another color space than the one it is drawn in, which is drawn as one
picture in its own encoding.

**F157 — *(fixed in `da021c13`, with F153)* Frames an export drew came out
shifted when the source was tagged otherwise than the timeline.**
*Observed (measured, `MomentsProbe`, then `TransitionsProbe`'s
`f157AgainstTheCodecAlone`):* the outlines movie (untagged H.264, read as
SD: SMPTE C, 601) with Trails in a Rec. 709 timeline: at frame 6 the
ProRes 4444 export was its compositor's frame shifted by red −4.2, green
−2.3 and blue +2.7 levels on average, a Morph across a cut the same; the
movie tagged Rec. 709 was within the codec. A stretch passed straight
through kept the source's frames and the export file took their tags; the
frames the compositor drew were tagged Rec. 709 and came out shifted in
that file. Severity 3. *Fixed* by F153's change: the source is converted
to the timeline's colors whether it is passed through or drawn (an
untagged SD source is now drawn, since its colors aren't the timeline's),
and the export is tagged as the timeline. *Verified:*
`RenderingChecksTests.f157AnExportOfAClipWithTrailsIsWhatItsCompositorDraws`,
over the untagged movie and the same tagged 601, at frames 0 and 6,
within the codec (mean under 1.5 levels); both failed before the change.

**F159 — *(closed: not a defect in the app)* Reads of video files
stalled for good together.** *Observed (once, 2026-12-02, `TransitionsProbe`
with its 25 cases run side by side):* the test process sat at 0% CPU for
over an hour, 14 threads of the cooperative pool blocked in
`copyNextSampleBuffer`, the shared queue
`com.apple.coremedia.boss.makedataready.shared` in
`FigReadSchedulerExpediteRequest` → `dispatch_group_wait`. *Reproduced
(`ConcurrentReadStallProbe`, `READ_STALL=1`, one case a process, ten
rounds each, Mac16,8 with 14 cores; samples in `build/test-logs/read-stall-*`):*

| Reads | Where | Files | Result |
|---|---|---|---|
| 4 to 32 | the pool | just exported, one round | read whole |
| 14, 25 | the pool | just exported, or written by an earlier process | stalled within a few rounds, the same stacks as the original |
| 8, 12, 13 | the pool | just exported | read whole |
| 14, 25, 32 | threads of their own | just exported | read whole |
| 14 | threads of their own, loading their tracks there | earlier | read whole; with 13 pool threads held, read whole |
| 2 | threads of their own | earlier | with 14 pool threads held by tasks waiting on a semaphore, stalled before the first frame |
| 14, 25, 32 | the app's `SampleReading.run` | earlier or just exported | read whole |

So reads stall when, and only when, every thread of the pool is blocked,
by reads or by anything else; how many files are read doesn't matter,
nor whether they were just written. A scratch test showed why: with the
pool full of blocked threads, work sent to the default- and utility-QoS
global queues, or to a private concurrent queue, didn't run within 3 s
(a private serial queue's and the user-initiated global queue's did), and
AVFoundation's reading waits on such work. The pool has one thread per
core, efficiency cores included: 14 here (13 held read whole), 8 on the
smallest Mac supported (D2: an M1, M2 or M3), so the app's margin is
counted against 8. *The app:* reads that block a pool thread are
`ScrubCache`'s reader (one at a time) and `ViewerCopies`' copy and its
frame-time read (one copy at a time), at most two at once; every analysis
and audio read goes through `SampleReading.run` (its own concurrent
queue, 32 at once read whole), the scrubbers read on serial queues of
their own, `WaveformAudio` on the utility global queue, the source-color
read (F153) on a serial queue; the player, exports and renders read on
AVFoundation's own threads. No other blocking wait (a semaphore, a
group, a synchronous image) is in `Sources`. So the app can't fill the
pool with reads; a new path that blocks the pool would narrow the margin,
and `SampleReading`'s comment now says why not to. *Not a defect in the
app*, as for F154; the tests are another matter (F160). Severity: none
for the app.

**F160 — *(fixed in `1581677e`)* Tests read video on the cooperative pool,
so parallel tests could fill it and stall a run on a Mac with 8 cores.**
*Expected:* a test run ends, whatever the Mac. *Inferred, from F159's
measurement:* reads of video stall for good once every thread of Swift's
cooperative pool is blocked, and the pool has one thread per core, 8 on
the smallest Mac supported (D2); the runner runs up to 8 tests at once,
and 23 reads in 16 test files (the probes' decoders, which the always-on
`RenderingChecksTests` use, the Matroska and Opus fixtures,
`EndToEndSyncTests`, `FrameIdentityTests` and others) blocked a pool
thread while they read. Not seen: this Mac's pool is 14 wide. Severity 4,
tests only. *Fixed:* `OffPool.run { … }` (`Support/OffPool.swift`) runs a
block of reading on a thread of its own while the calling task waits,
suspended, holding no thread of the pool; the block may use and change
the caller's values as a synchronous call would. Every test read is in
one, or in `SampleReading.run`, a thread or a queue of its own as before;
the two probes that read on the pool on purpose
(`ConcurrentReadStallProbe` with `READ_STALL_ON=pool`, and
`RetimedRangeStallProbe`, whose caller gives it a thread) say so on the
line. Four probe helpers became `async` to do it
(`MomentsProbe.drawn`, `ViewerAgainstExportProbe.drawn`,
`PreviewScaleProbe.frame`, `PrecisionProbe.drawnRow`). A block can't call
a function declared in a `@MainActor` test (it is the main actor's, and
Swift stops the process when it runs on another thread, as
`TransitionsProbe`'s F157 case first did), nor use `#expect`; `OffPool`'s
comment says so. The commit hook refuses an added `copyNextSampleBuffer()`
line in a test outside such a block, unless marked `// on the pool: …` or
`// off the pool: …` (`.claude/hooks/on-pool-reads.awk`; tried on a bare
read, which it refused, and on every converted one, which it passed).
*Verified:* `OffPoolTests.aReadFinishesWithThePoolHeldButOneThread`
(`POOL_HOLD=1`, alone) holds all of the pool's threads but one and reads a
movie through `OffPool.run`: it reads whole; with `OFFPOOL_INLINE=1`,
reading on the pool as the tests did, it stalls (13 of 14 threads held)
and its watchdog ends the process. The suites touched pass (72 tests),
`FrameIdentityTests` alone, and every gated probe that uses a converted
helper (`MomentsProbe`, `GeometryProbe`, `LineArtProbe`,
`PreviewScaleProbe`, `PrecisionProbe`, `ColorConversionProbe`,
`ViewerAgainstExportProbe`, `RenderReuseQualityProbe`, `TransitionsProbe`);
the whole suite passes through the commit hook (3,052 tests, 148 s, against 3,050 in about 158 s before). Not run: `TapOverrunRepro`,
which holds the taps and runs alone (its loop calls nothing of its
caller's).

**F154 — *(closed: the codec's loss, not a defect)* With some package effects, an export differs from what its own
compositor draws and the viewer shows.** *Expected (plan, "Viewer against
export"):* an export holds the picture its compositor draws, within what
its codec loses. *Observed (measured, `ViewerAgainstExportProbe`,
`VIEWER_EXPORT=1`, `VIEWER_EXPORT_EFFECT=<kind>`):* the same project, the
outlines movie at half opacity with one effect over the gradient one,
exported as ProRes 4444 and read back, against the export's build drawn by
its compositor and read directly: with no effect, or Displace at its
defaults, largest difference 9 and none over 8 (the codec); with Twirl,
largest 22, 0.26% of values over 8; Posterize 33, 2.9%; Gradient Map 48,
6.5%; Chromatic Aberration 104, 13.6%, PSNR 27.6 dB, from the top rows
down. The viewer agrees with the direct read (largest 22, as without an
effect), so it is the export pass that draws them differently. It does so
the same way every time (two exports identical), and it isn't a frame early
or late. Not the cause, as far as measured: values outside 0 to 1, which
the compositor's half floats hold in every case, the one without an effect
too, and transparency (none). Severity 3: an export differs from the viewer,
on effects the person sees as they build. *Next:* find what the export
pass hands these looks that a direct read doesn't (the render context's
size and scale, the source frames' format, the kernels' arguments, how
many frames are drawn at once), logged in both; then a test that holds the
export to its compositor with an effect, failing without the fix. *Closed (2026-12-02, the transitions check,
`TransitionsProbe`'s `f154AgainstTheCodecAlone`):* not a defect. The
compositor's own frames written through ProRes 4444 and read back lose
as much: largest 100 against the export's 104 with Chromatic Aberration,
48 and 48 with Gradient Map, 34 and 33 with Posterize, 22 and 22 with
Twirl. The export pass is handed what a direct read is (size, scale,
formats, source frames, color tags) and draws what its compositor does;
the codec can't hold thin color fringes and hard steps exactly at this
size, and the viewer agreed with the direct read because neither goes
through a codec. `RenderingChecksTests.anExportWithChromaticAberrationLosesOnlyWhatProResDoes`
now holds the export to the codec alone, within 12 levels.

**F155 — *(fixed in `23c06be2`)* Footage with pixels that aren't square
was drawn as if they were.** *Expected (plan, "Geometry"):* non-square
pixels drawn at the shape they are shown at. *Observed (measured,
`GeometryProbe`, `GEOMETRY_PROBE=1`):* a movie stored 240×180 with
pixels 4:3 wide (shown 320×180), in a 320×180 timeline, exported exactly
as one of 240×180 square pixels: pillarboxed at 240×180, its 60-pixel
square block still square (1.00), where it should fill the frame with
the block 4:3 wide. This is how DVD and DV sources store SD anime:
720×480 or 720×576 with pixels 32:27 or 8:9 wide. Severity 3, gate
proposed blocking for SD sources. *Cause, corrected:* the entry first
read `naturalSize` as the stored grid; it is the shown size (320×180
here, 853⅓×480 for a DVD's 32:27), which is why Conform Timeline to
Clip already took the shown size. Frames are decoded at the stored size
(240×180), and `MediaTrackCache` built the drawing transform as if the
decoded buffer were `naturalSize`: the compositor drew the stored pixels
square, and a lone clip filling its timeline had an identity transform
and was passed straight through, which AVFoundation centred at its
stored size. *Fixed:* `MediaTrackCache` reads the stored size and the
pixel aspect ratio from the format description (`PixelShape`:
`CMVideoFormatDescriptionGetDimensions` and
`CMVideoFormatDescriptionGetPresentationDimensions` with the ratio, not
the clean aperture) and stretches the decoded frame to its shown shape
before the track's rotation; square-pixel files take the same path as
before. The transform is no longer identity for such footage, so it is
drawn, not passed through. The opaque size, which hidden-layer culling
and scrub stand-ins map through the same transform, is now the stored
size. Viewer copies (`ViewerCopies.copy`) were written at `naturalSize`
with no ratio, so their frames were stretched once in the copy and would
have been again in the drawing; they now keep the stored size and the
ratio. *Verified:* `RenderingChecksTests.f155NonSquarePixelsAreDrawnAtTheirShape`
over 4:3-wide pixels (block 1.34, picture 320×180), a DVD's 720×480 at
32:27 in 640×360 and 4:3-wide pixels turned a quarter in their track
(block 0.75), and `.nonSquarePixelsKeepTheirShapeInACopyAndConformToTheirShownSize`
(a copy's `PixelShape` is the original's; Conform gives 853×480);
run before the change, the three shapes and the copy failed (Conform
passed: it already held). `GeometryProbe`'s other cases are unchanged;
`FrameIdentityTests` passes, run alone; the whole suite passes (3,050
tests). *Color, now that such footage is drawn* (F157 shifts drawn
frames whose source is tagged otherwise than the timeline): an untagged
and a Rec. 709-tagged 720×480 H.264 at 8:9, alone in a 640×480 Rec. 709
timeline, exported before (passed through) and after (drawn) the same
to the level (orange 232, 121, 30; grey 201), each export tagged Rec.
709; a source tagged 601, and passed-through and drawn frames in one
export, are F157's to measure. *Not done:* the clean aperture. The
probe's movies carry none, so honoring it changes nothing there; SD sources
commonly declare one about 704 wide of 720 (not checked on a real
file), which would crop about 8 stored pixels a side and change the
shown width by about 2%. Whether to honor
it is the owner's. Real DVD rips and DV files are D7's to try, with the
thumbnails, which AVAssetImageGenerator makes and this fix doesn't
touch.

**F156 — *(fixed in `9dc566b2`)* Feedback, Slit-Scan and Flow Smear drew
nothing in a real build.** *Expected (psychedelic-effects.md):* each
draws from the clip's footage at other moments, given on tracks of their
own. *Observed (measured, `MomentsProbe`, 2026-12-01):* with each at its
defaults, every frame drawn in order, after a seek, in an export and from
a render was identical to the same clip without it. The planner
(`CompositionExporter.planRanges`) cut the timeline where Blend's, Echo's
and Trails' copies start and end, but not the moment copies or Flow
Smear's frames-ahead one; a stretch keeps only the copies covering all of
it (`MediaDraw.covering`), and these start a delay into the clip (or, for
a clip running to its file's end, end a frame early), so they were
dropped from every stretch, since the effects were added (`f2c5845a`).
Their tests (`MomentLookTests`, `LookReferenceTests`) draw hand-made
clips through the compositor, past the planner. Severity 2: three
shipped effects and three recipes did nothing. *Fixed:* the planner cuts
there too, so a clip with Feedback at its defaults is 17 stretches,
about one a frame while copies start. *Verified:*
`RenderingChecksTests.anEffectReadingOtherMomentsChangesTheFrameAndASeekDrawsItTheSame`
fails without it for all three; `FrameIdentityTests` passes, run alone;
the whole suite passes (3,043 tests).

**F158 — *(fixed in `1f1cf701`)* Copies of a clip at earlier moments
made the export longer than its timeline, ending in black.** *Expected:*
an export as long as its timeline. *Observed (measured, `MomentsProbe`):*
a 48-frame timeline whose clip has Trails (4, two frames apart) exported
56 frames, the last 8 black; with Feedback at its defaults 56, with
Slit-Scan 60. Each copy (`CompositionFlattening`, `copy(_:)`) was the
clip's placement shifted later by its delay (`Placement.shifted`) and
never cut at the clip's end, so its track outlasted the clip and the
composition ran to it; no clip covered the time after, so it was black,
in the viewer past the end too. Echo built its copies the same way.
Severity 3: every export with one of these ended with black frames.
*Fixed:* `Placement.shifted` cuts each piece where the placement it
copies ends (`Placement.Piece.ending(by:)`), and a copy delayed past the
clip has no pieces and no track. A retimed piece cut partway reads its
share of the file at its own ratio; a backwards piece, which reads one
moment, keeps that read if its share would round to nothing. The cut was
preferred to ending the composition at the timeline's length, which
would have left dead tracks in the composition and in the planner's
stretches; with the cut, a copy ends on a cut the planner already makes
(the clip's end), so Trails' 48 frames are 5 stretches, not 9.
*Verified:* `RenderingChecksTests.f158AnExportWithCopiesFromOtherMomentsIsAsLongAsItsTimeline`,
over Trails, Echo, Feedback, Slit-Scan, Flow Smear, Trails at half speed
(a copy cut inside a retimed piece) and Echo on a backwards clip at a
delay of a frame and a half (cut between frames), checks the
composition's length and the export's; run before the change, every case
but Flow Smear failed in both (its copy reads ahead and lengthens
nothing). `MomentsProbe` exports every case at 48 frames, each frame
after a seek still the frame drawn in order, and the moment effects
still change frame 6 by the same amounts (means 68.9 and 9.7);
`FrameIdentityTests` passes, run alone; the whole suite passes (3,049
tests). Not done: Trails on this fixture leave the frame unchanged
before and after the fix (the copies are drawn under a clip that fills
the frame), so a copy's picture being right after the cut is shown by
the moment effects, not by Trails.

**F162 — *(fixed in `0c795944`, PR #96)* A Matroska file's
open-GOP keyframes were full sync samples.** *Expected:* a read of a
Matroska file's video from any time decodes. *Observed,* in the owner's
project: the opening's two stacked clips read Daicon (a 10-bit H.264
MKV) from 117.159 s. Of the stretch's four background renders, 0–96 was
cached, and 192–288 and 288–351 failed every time in 0.1 s with
AVFoundation -11821 (Cannot Decode) over -12137, as 22 times in the
app's log of 2026-12-02; so they composited live, and a seek into them
stalled or drew black, while playing through from the start worked.
Compressed reads from anywhere worked; decoded reads failed from just
after the keyframe at 124.791 s, and at 145.6 s and 659.8 s. Those
keyframes are open GOP: non-IDR I slices with a recovery point, followed
in decode order by B-frames shown before them that refer to the GOP
before. `MatroskaReferenceMovie` made every Matroska keyframe a full
sync sample, so a read began decoding at one and failed on its leading
frames. *Fixed:* a keyframe that a frame shown earlier follows, before
the next keyframe, is written NotSync and PartialSync
(`MatroskaReferenceMovie.openKeyframes`), as MP4 marks an open GOP's,
and a read starts at a closed keyframe before it: at most 29.7 s back
in that file (12 of 112 keyframes open), none in a Kare Kano episode.
Marking them not sync at all worked as well; partial sync says what
they are. Reference movies' names carry `MatroskaMedia.movieVersion`
(2), so those made before are made again. *Held:*
`MatroskaReferenceMovieTests.aReadAfterAnOpenKeyframeDecodesFromTheKeyframeBefore`,
on a fixture whose `openKeyframeFrom` marks a reordered P-frame a
keyframe, failed without the change with the same -11821/-12137.
Severity 2 (a stall), proposed blocking: many anime encodes are open
GOP. HEVC's IDR_W_RADL keyframes, whose leading frames decode, are
treated as open too: a slower seek, not a wrong one.

**F166 — *(fixed in PR #95)* Scrub reads of retimed
sound stalled for good again.** *Expected:* a scrub read of the mix
ends, whatever its range, as F145's fix made it. *Observed
(2026-12-02 from about 21:45, after commits that passed the whole suite
at 20:14; through 2026-12-03):* every run with `MixReadingTests`, whole
or alone, hung in `copyNextSampleBuffer`, on `HEAD` with nothing else
changed and on `19faf4f9`, F145's fix itself, which stalled the probe's
scrub read of 0.5–1.5 at 200% changing pitch 4 times in 4 where on
2026-12-01 it ended. No macOS update since 2026-11-16, no audio driver
changed since November, and a restart, with fresh audio daemons, didn't
help; quitting Brave, which was playing video, didn't either. Rogue
Amoeba's capture driver (`ARK.driver`) runs in the audio server and
can't be quit, nor should the app need it to be. Two things had
changed. *The cut's drain:* a stalled cut read stopped 2 ms short of
where its copy's track ended (1.538 of 1.540 s), wherever its range
ended: the 40 ms of source after the cut no longer drained the stage
(60 ms stalled 4 in 4, 80 ms 3 in 4, 100 ms none of 4, for that range),
and a longer tail moved the stall to the read's end. 250 ms of source
after the cut, read on 250 ms past it, stalled none of 108 reads one at
a time (50 ms past: 1 in 108). *Reads beside other work:* with the 18
ranges read at once, the same ranges stalled every time, a different
set for each way of cutting, and reads running on to the composition's
end, which never stalled alone, stalled too (3 of 18; now and then with
two at once). With every read in the process made one at a time, the
suite still hung: one read, alone, while other cases built their
projects. *Fixed:* a scrub read no longer goes through the time-pitch
stage. Retimed sound it reaches, to 0.25 s past its end, is rendered
for it from the clip's source decoded at its own speed (Change Pitch
by resampling with `AVAudioConverter`, Keep Pitch through
`AVAudioUnitTimePitch` in an offline `AVAudioEngine`, its latency
dropped) and put on a track of its own beside the clip's, emptied
there, mixed through the same taps with no time-pitch algorithm
(`RetimedScrubSound`). Put on the clip's own track, a float rendering
stalled the tapped read of every source not 32-bit float, 8 ranges of
18 every time, as F145 found a track changing format partway does.
Rendered, the 18 ranges read at once stalled none, with taps or
without, and `MixReadingTests` passes in about 2 s, 3 runs in 3. Where
rendering can't be done, which is logged, the read goes through the
stage as before, cut with the 250 ms tail (`MixReading.cutTail`,
`pastTail`). And any read through `MixReading` that hasn't ended by 5 s
past its length is left behind on its own thread and returns nil,
counted (`MixReading.abandonedReads`): a stalled read can't be
cancelled (F145), so it holds that thread rather than the scrubber's
queue and every grain after it. *Held:* `RetimedScrubSoundTests`
renders ten cases (200% to 1200% and 50% changing pitch, 300%, 400% and
50% keeping it, AAC, 16-bit mono 44.1 kHz and Opus in Matroska sources):
the tone's pitch within 2% of what the speed makes it, its level
within 1.5 dB of the clip at its own speed, heard in every 10 ms from
the clip's start to its end and silent after; `MixReadingTests`, that
a read through the stage that stalls is given up by its deadline (1 s
there). The
scrubbers', tape scrubber's and browser skim's suites pass. The owner
scrubbed sped-up clips in the running app (2026-12-04) and heard the
rendering as it should be. *Left, the owner's:* what changed on this
Mac, and the bare reproduction to Apple with F131's and F145's.
Playback and exports still read through the stage; exports read to the
composition's end, which hasn't stalled in the suite.

**F164 — *(fixed in `1463eadd` and `66b92430`, PR #100)* Retimed clips with trims in nanoseconds ended off a
frame.** *Expected:* a clip retimed to fill whole frames ends on a
frame. *Observed:* speeds such as 199.99999999999574, 49.99999999999915,
300.0000001598419 and 400.00000000004087 %. A clip a hair too long
(`BC6004CF` ends at frame 432.000000024, `2A7D8B01` at 478.000000016,
`97B5ABD5` at 1193.000000008) covers the next frame by a sliver, and
`makingRoom` places the next clip with `placementTime(_, .up)`, a whole
frame later (433, 479, 1194). One a hair too short (`BAF2A01A`, ending
at 1242.999999992) leaves frame 1243 black. On 2026-12-04 an 11-frame
clip dropped into the 11-frame gap after `BC6004CF` (432 to 443) landed
inside it, by 0.67 ns, went to 433 and pushed the layer a frame on.
*Cause:* not the speeds, which `fraction(of:)` reads as 50/1, 200/1 and
so on, but trims saved in nanoseconds (`179095583333/1000000000`), left
by Double arithmetic before F140. The exact source length of 13 frames
at 23.976 and 50% is 13013/48000 s; added to a time in nanoseconds it
needs a timescale of 3e9, past CMTime's Int32, so CoreMedia rounded it
to the nanosecond, and `exactlyLasting`'s nudges by 1/240000 s can't
reach it either: F140's pass on load left these clips as they were.
*Fixed:* where no moving end is exact, `exactlyLasting` puts the trim's
fixed end on the 1/240000 s grid, by at most half a tick (2 µs; every
common frame rate's frames are on it, so an in point a nanosecond off a
source frame goes onto it), and tries again; reopening the project
repairs every such clip (all 8 in that one, the largest move 2 µs).
`NanosecondTrimLengthTests` holds `BC6004CF`'s values: aligned on
reopening, and the drop landing at 432 with nothing pushed. A length can also be
exact in nanoseconds (625625000/1e9 is 15 frames at 23.976) and the end
still be rounded, adding it to a start in 1/24000 s, so a length is
taken only when the end it gives is exact too (found with F163).
`FrameIdentityTests` passes. *Since:* edits still left such ends (a
trim, slip, cut or speed of a clip with nanosecond trims, or at a speed
that is no small ratio, and most slow ramps), and one-frame gaps with
them. Lengths are now kept on the 1/240000 s grid and the trim's end
makes up the rest (`TimelineClip.settled`); `RetimedEdgesMeetTests` runs
random edits at seven rates and finds every end on its frame. *Left:*
`05E3C23A` and `E87F62F7` start off the grid (F163), which this
doesn't touch.

**F165 — *(fixed in `7a0036ac`)* A transition can't join a retimed
clip.** *Expected:* a transition dropped between two clips joins them
when either or both are retimed, and a dissolve into and out of a clip
at 50 %, 200 % and a ramp draws and exports the frames playback shows.
*Observed:* `isJoinable` left retimed clips out, since their spare
footage was a length of source time and the composition placed a
neighbour's spare footage one-to-one; the transition stayed inside one
clip. *Fixed:* `spareFootage` measures each clip's footage past its
ends in timeline time through its time map, at its speed at that end
(the speed integral holds the edge keyframe's speed past it), and for a
backwards clip on the other side of its trim. The composition places a
retimed clip's spare pictures, its frames before its in point under its
own lead and its crossfade sound with `retimedPlacement` over a range
past its ends, so they play at its speed; a ramp's `mixTimeMap` covers
that range. `rollCut` moves each edge through its clip's time map
(`setTrailingEdge`, `setLeadingEdge`), and `jointSlipLimits` turns the
joint's timeline lengths into source at the clip's speed
(`sourceSpan`). `RetimedJointTests` hold joining at 50 %, 200 %,
backwards and a ramp, rolling and slipping;
`RetimedJointCompositionTests` checks a dissolve out of a 200 % clip by
its pixels and fails with the spare footage placed one-to-one.
`FrameIdentityTests` passes, run alone. A retimed nested
timeline joins too, now that it plays at its speed (`NestedTime`,
`RetimedNestedTimelineTests`). *Left:* the joint's
sound past a retimed clip's ends was built, not listened to.

**F167 — *(fixed in `aadf8a0c`)* The Import panel offered SVG files,
which failed as unreadable.** *Expected:* a file the Import panel lets
you pick comes in. *Observed (2026-12-11, the graphics check):* the
panel's types include `.image`, which takes in `.svg`, and
`MediaImportFlow.importable` accepted it, but ImageIO finds no image in
an SVG (`CGImageSourceGetCount` 0), so each failed in the Import Failed
alert as unreadable. *Fixed:* an SVG is read into a shape layer that
draws its paths in its own colors (`SVGReader`, `VectorArt`, the SVG
effect), from Import…, a drop on the browser or the timeline, and New
Shape Layer > SVG… (`graphic-layers.md`, "SVG drawings").
`SVGReaderTests` and `SVGDrawingTests` check reading, saving and
drawing; `SVGCorpusProbe` (`SVG_CORPUS=<list or folder>`) compares 3,259
files with AppKit's drawing, 3,025 within one level. *Left:* text,
embedded images and filters in SVGs aren't drawn, and are named in the
inspector.

**F168 — *(fixed in `37ef1fd9`)* An adjustment reaching part of the
way down adjusted layers past its reach.** *Expected (`effects.md`,
"Reach"):* an adjustment set to reach down to a layer adjusts the layers
down to it and no further. *Observed (2026-12-12, read in
`DrawClip.assembled`, then drawn):* with A1 reaching down to V1 and A2,
reaching every layer below, between them, A2 took V1 and V2 first, and
A1 took A2 whole as a layer of its reach, V2 with it: a blue V2 came out
gray (0.23, 0.23, 0.23) under A1's desaturation, where A2 alone left it
(0.12, 0.23, 0.98). *Fixed (the owner's choice, of stopping at its layer
or reaching through A2):* Below and Coverage are worked out per layer
(`DrawClip.limited`): what A2 holds past A1's reach is drawn through A2
into Below, and Coverage is V1 as A2 draws it, so the reach follows A2
moving V1 (`anAdjustmentReachingPastAnotherFollowsWhereThatOneMovesItsLayers`).
Without a lower adjustment in the way, nothing is drawn differently.

**F169 — *(fixed in `9baed786`)* An Opacity above a look was applied
after it.** *Expected (`effects.md`, "The idea: the list is the render
order"):* Opacity 40% then a look is the look applied to the faded clip.
*Observed (2026-12-12, `CompositingOrderProbe`):* `runStack` held the
opacity to the end of the stack past any look that doesn't read beside
a pixel, taking per-pixel looks to scale with alpha. Seven shipped looks
at their defaults don't: Alpha Tools (0.60 off), Strobe (0.60), Static
(0.57), Interference (0.54), Light Leak (0.40), Fractal Noise (0.11),
Lens Flare (0.03), each setting alpha or adding light and noise where
the clip is transparent. *Fixed:* the opacity is applied before every
look, since a person's package can't be told apart; the Color step's
controls, measured to match within 0.001, still let it wait.
`CompositingOrderTests` holds all seven.

**F170 — *(fixed in `e62abe39`)* A reduced picture didn't fill the
handles' box.** *Expected (`viewer-handles.md`; plan, phase 7,
"Geometry"):* the handles sit on the pixels the viewer shows.
*Observed (2026-12-12, read and worked out):* at Half and Quarter the
player draws at the frame size times the scale with each side rounded
to an even pixel, and the compositor stretches the whole frame into
that; the viewer's layer then showed it `.resizeAspect` in a box the
frame's shape, so the rounding's bend came back as bars. A 320×181
timeline at Quarter (80×46) was 1.6% narrower than its box, its sides 8
points inside the handles at a 1000-point Fit; 2048×858 at Half 0.23%;
1920×1080 and other even sizes nothing. *Fixed:* the picture is
stretched to fill when its shape is within what the rounding explains
(`ViewerDisplay.gravity`), and fitted as before otherwise, so a
timeline's last picture shown until a new frame size's first arrives
isn't distorted. Not seen on screen; `ViewerDisplayGravityTests` holds
the rule against `ComposedTimeline.reducedSize`, which it shares.

### Phase 8

**F171 — *(fixed in `fe5ce8e7`)* One place through a linked folder
wasn't the same place.** *Expected (`audio.md`, the export queue):* a
place an export under way or waiting saves to is refused, since the one
finishing second replaces the first's file. *Observed (2026-12-12,
reproduced):* `ExportDestinations.conflict` compared paths as spelled,
symlinks left unresolved because a file not yet written resolves
differently from one that exists; the same file reached through a
linked folder, or `/tmp` beside `/private/tmp`, was let in, and with no
file there yet the save panel asked nothing. *Fixed:* links are
resolved in the nearest folder above that exists, the rest appended as
spelled, so a destination not yet written and a stem in a folder not
yet made compare alike.

**F172 — *(fixed in `e1b3daef`)* A mix and a stem of one name.**
*Observed (listed in `loose-ends.md`, reproduced 2026-12-12):* a stems
export's destination is its folder, so a WAV Mix saved in it as one of
its stems ("Name - Layer.wav") was let in, and replaced by the stem when
the stems finished after it; the other way, stems into a folder holding
a waiting mix's place replaced the mix, the stems export asking only
about files already there. *Fixed:* each job lists the places it writes
(`ExportWindow.Job.places`: for stems, each stem's file as
`AudioExport.stemFiles` names it), and Export… checks a new export's
places against all of them.

**F174 — *(fixed in `33f9615d`, by the owner's decision)* An earlier
file of a replaced media item.** *Observed (read):* after Replace Media
the item kept the files it had pointed at (`MediaClip.previousPaths`),
offered back by **Use Earlier File**, and undo could put one back, but
only the file in use was refused as a destination, so an export could
be saved over an earlier one. *Decided (2026-12-12):* replacing is
final rather than the earlier files guarded. The history takes a
replacement on without a step and keeps it in every snapshot it
restores (`ProjectHistory.adoptReplacement`), Use Earlier File is gone,
and the open panels and the sync dialog say a replacement can't be
undone. Earlier paths are still recorded, as what `wasReplaced` reads.

**F176 — *(fixed in `ff5b1d86`)* A failed export said nothing to act
on.** *Expected (plan, phase 8, "Export"):* a full disk, a destination
without permission or one removed mid-export gives a message that says
what to do. *Observed (2026-12-12, `ExportFaultProbe`):* the movie
exporter turned every error into its text, so AVFoundation's Disk Full,
which `ErrorAdvice` knows, reached the person as "Disk Full"; a disk
detached mid-movie as "The operation could not be completed"; the mix
passed on Core Audio's bare statuses, -40 on a full disk and -54 without
permission. *Fixed:* a failed write whose error says no cause asks the
destination before its partial is deleted (`ExportFile.failure`): its
folder gone, its disk read-only, its folder closed to the app, or under
32 MB free; an error that says why passes as it came. Each of the five
cases now gives `ErrorAdvice`'s advice.

**F177 — *(fixed in `759aa46f`)* Missing files found after the copies.**
*Observed (2026-12-12, read, then reproduced in the queue):* the build
refuses a missing font or file before writing, but a movie job builds
after making its clips' ProRes copies (D14) and its Subject Mask
mattes, which a missing file is left out of, so the person heard of it
only after those, minutes on a long timeline; and Export… queued a job
with a file already gone. *Fixed:* `ExportPreflight` checks fonts and
files, nested timelines included, at Export… and again as the job
starts, before its copies.

**F173 — *(fixed in `e1b3daef`)* Media files refused late, or not at
all.** *Observed (reproduced 2026-12-12):* a destination that is one of
the project's media files was refused by the exporter as it started, so
a queued export was accepted and failed when its turn came, perhaps
long after; and a media file of another export's project, under way or
waiting, wasn't refused, so this export could replace it while that one
read it, or before it started. *Fixed:* Export… refuses both, the other
project named; the exporter still checks as it starts, since the files
can change while a job waits.

### Phase 9

**F182 — *(fixed in `99633ae1`)* Caches filled the disk and saves
failed.** *Expected:* what can be made again never takes the room the
project's own saves need. *Observed:* with half the room a ProRes copy
needs free on a disk image, the copy ran to the last byte; 1 to 4 saves
at each later edit were refused ("out of space"); the copy was deleted
without a word, and the next edit started it again. Background renders
had a 20 GB cap whatever the disk held, and copies none. *Fixed:* both
leave 2 GB free (`CacheSpace`); a copy looks as it writes and, stopped,
waits until it would fit; the editor says the disk is almost full. The
probe then refuses no save. *Not covered:* sound copies, mattes, and the
room an export itself takes.

**F185 — *(fixed in `8e12f731`)* Clip rims shaded on the CPU.** A border
stroked with a gradient is drawn by Core Graphics over the whole block
at each new width. Cut to the rim by a mask instead, a zoom of 300 clips
takes 57 ms for 94 (55 with no rim), and looks the same within 9 levels
of 255.

**F186 — *(fixed in `78b14381`)* Repeated looks in a row.** *Observed:*
Long Shadow then Light Rays, 10.8 s a frame at 4K once warm; with Glow
before them, 20 s at 2,048 a side and 20 GB. *Cause, inferred from what
fixed it and from 1,024 a side being quick:* Core Image draws a large
frame in tiles, and each tile of each pass worked out again all that
reached the look. *Fixed* by drawing that picture into memory first:
0.49 s, 0.28 s and 4.5 GB. Keeping it with `insertingIntermediate`
changed nothing.

**F183 — *(fixed in `379f90f3`)* Low memory didn't reach the largest
caches.** The system's warning emptied thumbnails and the like, but not
`ClipPictureCache`, `ScrubCache` or `StillImages`, up to 1 GB each. All
hear it through `MemoryWatch` now.

**F184 — *(fixed in `c4828bd3`)* Decoded sound copies were never
deleted.** About 1 GB an hour of sound, and a new copy whenever a file
changed. `SoundCopyStore` holds them to 10 GB, least recently used first,
sparing those used this session or in the last day unless the disk has
under 2 GB free.

**F189 — *(fixed in `74f9e864`)* Zoomed in, stepping stalled as the
timeline scrolled.** Every row left out clips off to the sides, but rows
scrolled out of their area's view up or down still built theirs: of the
benchmark's 30 layers, most. `LayerClipRow` now builds clips only within
200 points of the view (all of them with VoiceOver on). A block also drew
itself twice as it came into view, and one wholly in view was drawn again
at every scroll; mending those two alone took the worst step only from 87
to 90 ms to 77 to 81. Three rounds in release on 2026-12-16, with 300
clips on 30 layers: the longest step 28 to 29 ms, `busy-zoom` 25 ms a step
from 60, `busy-zoomed-in-zoom` 32 from 100. The linked audio and parameter
lanes of rows out of view are still built.

**F190 — *(fixed in `8270b6e5`)* A picture of the largest texture.**
*Observed:* Long Shadow then Light Rays on one layer peaked at 74 GB at
8192 × 4320 and 140 GB at 8192 a side, yet 12.4 GB at 8190 × 4320 and
9.8 GB at 8194. With its margins that frame's canvas is 16,384 wide,
exactly the largest Metal texture. Why Core Image behaves so there isn't
known. *Fixed* by keeping that picture two pixels smaller at each edge of
its margins: 12.5 and 15.9 GB. Two pixels larger didn't help. A frame
16,384 a side without margins isn't trimmed.

**F192 — *(fixed in `5cfaecdb`)* The first press after a zoom was mapped
as before it.** `ViewerFraming.mapping` read the zoom and place only once
they had been set for the frame's size, so what mapped at Fit (the pen,
the handles, the Subject Mask brush) wasn't drawn again for the first
change, and placed its next press by the old mapping. The canvas read
both itself to get round that, which no longer draws the inside of its
`GeometryReader` again (seen on macOS 27.2.1 with Xcode 27.3; which of
them changed it isn't known). The mapping reads both always now, and the
workaround is gone. A second event test failing with it,
`spaceLeavesFocusedButtonsAloneButPlaysFromTheGraph`, was the test's: the
app gives the focused button its Space, but AppKit no longer asks the
button's cell to click, which the test counted. Both are in `5cfaecdb`,
whose message names only the test.

**F193 — *(fixed in `3ce5ab35`)* The preroll let go of the frame it was to play from.**
A quarter of a second after a seek ended the player was prerolled, which
has AVFoundation cancel what the compositor is drawing; the frame sought
was then drawn for the preroll but never handed to the viewer. Under that
time nothing was wrong, so a slower Mac would have met it with lighter
looks. The preroll now waits while the compositor draws the paused frame.
Waiting for its picture instead, tried first, lost frames of its own: a
frame from before the seek can come after it, and now and then the player
asks for none until it is prerolled. In the benchmark no frame was lost
at any size afterwards; before, at 4K, its numbers couldn't be read for
F195, so how many were isn't known.

**F194 — *(fixed up to 5K in `9fb65d2b`)* Heavy looks drawn in tiles.** Core Image's own
allowance is small, and each tile works out again all it reads: one 8K
frame of Light Rays took 15,124 passes. Allowed more
(`kCIContextMemoryLimit`, see "Drawing a frame whole" in `rendering.md`),
a 4K frame of Glow, Light Rays and Surface Blur went from 1,257 ms to
157, three layers of them from no picture in 5 s to 367 ms a frame, and
the first picture after play from 3.7 s to 0.03. 1080p frames, the dense
edit and `RenderThroughputBenchmark` didn't change. *Found on the way:*
8K frames were ten times faster and more too, but a blur of one 8,192
wide ended the process in Metal, so frames past about 5K aren't drawn so.
*Next, if 6K and 8K matter:* narrower margins for large frames, or the
blurs drawn at half size there.

**F195 — *(fixed in `060f019c`)* Small clips in pieces.** Core Image's doing, where it
draws in tiles, whatever the source's format or sampling; sources 640
wide or less were, 720 and wider never. Found because the benchmark's
numbered clip couldn't be read. Drawn first at its final size, it is
whole.

**F196 — *(fixed in `ba7e3bff`)* Every waiting clip's backdrop at once.** The
viewer's processing notice sits over its clip's first frame, blurred.
One was read and blurred for every clip waiting, as soon as the project
opened, each a task holding a thread on the GPU: with 400 clips they held
every thread Swift's tasks share, and the first build, 25 ms of work,
waited seconds behind them. They also took about 370 MB (worked out from
their size). Only the one covered is read now. With F198, first openings
went from 5.7 s to 1.5 with 400 files, 1.3 to 0.55 with 100 and 1.5 to 1.0
for the dense edit; later ones from 4.4 to 1.0 with 400.

**F197 — *(fixed in `0cfa1204`)* The clip on screen copied last.** The notice
covers a clip until its ProRes copy is made, and copies were made in the
project's order, so one opened late in a long edit stayed covered until
all before it were. The notice now says which clip it covers, and that
one is made next: in the editor, jumping from the first of 100 clips to
the 91st, the copies came in the order 1, 91, 2.

**F198 — *(fixed in `eb1a9e88`)* Files one by one.** Loading a package, then
the first build, each opened the media one file after another, and a file
that doesn't name its colors had a frame decoded for them, one at a time
too: 100 of those took 2.5 s to open, now 1.0. Four are read at once.
`AssetAnalysis` looked over the whole project as each file's saved
results came back, 0.4 s in all with 400; now once for those that come
within 50 ms. *Left:* the editor's first pass with 320 to 400 clips holds
the main thread 0.5 to 0.7 s, SwiftUI making each block's views, with
nothing of the app's own standing out: what is left of F187. A
file lookup that looked like half of it in a debug build didn't show in
release. *Not measured:* files not in the disk's cache, or on a slow or
sleeping disk.

**F199 — *(fixed in `d3f48a57`)* Cuts of an episode.** A made 24-minute
1080p episode (`scripts/make-episode.py`: 34,525 frames, 384 cuts, fades
and one- and two-frame flashes) took 106 s to analyze, 88 of them scoring
its frames, with a quarter of a processor core busy. The reader gave
64x36 frames at 360 to 420 a second, and whole ones at 2,200: it shrinks
them in turn and waits for each. H.264, HEVC, VP9 and AV1 frames are now
taken whole and shrunk eight at once by the same system transfer, to the
same bytes: none of the scores differs, for the H.264 or the 10-bit HEVC.
Scoring takes 35 to 48 s, and 4K frames go about twice as fast too. All
384 cuts are on their exact frame, none added. Full-range video gains
less, and one score in 960 moved by the conversion. ProRes is as before.
The process peaked at 73 MB. Beside it, playing still shows every
frame, dragging gives the same 51 pictures a second, and jumps are 3 to
6 ms slower in the middle. The 911 reference pictures take 10 to 15 s,
all else under 2 s each.
*Not measured:* real footage.

**F200 — *(fixed in `abc527f7`)* Sound that ran late.** In that episode the
end song's beats came 60 ms late from the MP4 and 180 from the MKV, though
evenly spaced. `AVAssetReader`, converting to a low rate, gives more
samples than the sound lasts and stamps them to match, so `TimedSamples`
saw nothing wrong. It depends on how finely sound and picture are
interleaved. The last click of a 24-minute video, read at 8,000 Hz
(waveforms, envelopes), was 240 to 270 ms late, and at 22,050 Hz from
48 kHz (beats, Beat Match's onset curve) 76; in a sound file alone, 30 to
40 and none. So beats found on songs were right. Sound is now read at
44,100 or 48,000 Hz, which were exact from 22.05, 32, 44.1 and 48 kHz
sources, and brought down by `Decimator`; the beats are 1 ms off in the
middle. *Left:* envelopes saved before are as late as they were, so a new
file is measured the old way to be compared with one (`keepsTime`), and
beats saved before for a video on a Music layer stay. The reader also
slips a little between high rates: 88.2 kHz sound in a video, read at 48
as exports do, by 12 ms over 24 minutes, and 96 kHz read
at 44.1 (beats, spectrogram) by 29. Neither is common, and both are under
a frame. `AVPlayer` itself wasn't measured.

**F201 — *(fixed in `221af60e`)* A long session.** `LongSessionProbe` keeps
a project of twelve 1080p shots, a third under Glow, open in the editor
for 60 rounds over 9 minutes: an edit that changes a looked-at clip's
renders, the 4 s of quiet renders start after, five jumps, 2 s of play,
undo and redo every fourth round, and every eighth another 10-minute
song tried under a Waveform layer. `Cache/Renders` held 17 to 25 files,
about 400 MB, throughout: pruning takes each edit's old renders.
`Cache/ViewerCopies` stayed at the 1.8 GB the shots take. The sound
copies in Caches grew 165 MB a song, within F184's 10 GB. Memory didn't
stay put: from 0.8 GB to 1.7, and a memory warning left 1.3. `footprint`
and `heap` named it: sixteen arrays of 16-bit samples, every song a
Waveform had heard, which `WaveformAudio` kept for the session with no
limit, through warnings and replacements (a file changed on disk was
still drawn from its old sound). Files heard in the last 30 s are kept
now, however large, since frames want them; past those the least
recently heard go beyond 256 MB, a warning lets all but those go, and a
replaced or changed file is forgotten. A limit on all of them was tried
first: a frame hearing more than it (as one hearing an episode's stems
would) read its files again each time, and no render finished. The same
session ends at 930 MB, 525 after a warning, with what is left the
viewer's picture caches (IOSurfaces), which a warning empties. *Not
measured:* sessions of hours, and other kinds of work (nested
timelines, Subject Masks, scripts).

**F202 — *(fixed in `d980d3fa`)* Background work beside playback.**
`BackgroundYieldProbe` opens a project of one 170 s 1080p H.264 take in
the editor. Alone, its ProRes copy is made 9.6 s after opening. Playing
4 s in every 10, as trying a moment again and again goes, no copy was
made in 240 s: playing cancelled the copy under way and pausing started
it over from its first frame, so a copy longer than the pauses never
finished, its clip was drawn from the original meanwhile, and renders,
which wait for copies, never started. Playing now holds the copy
between frames, and it goes on from there: made 13.5 s after opening.
Copies were also the one background job at the main thread's priority
(a `Task` started on the main actor); they start at utility now, as
renders and analysis do. A Subject Mask matte under way goes on while
playing, on `SampleReading`'s utility queue, and didn't cost playback a
frame: all were shown in two plays of 6 s beside it, the longest wait 53
and 52 ms (69 matte frames were written during the second; the first
fell in its first pass, which writes none). The matte wasn't finished in
240 s, so there is no play without it to compare with.
Renders lose at most a segment (`RenderSegment.maxFrames`) when play
cancels one, and wait for a cool Mac and for Low Power Mode to end;
copies and mattes don't, since the viewer needs them to show the right
picture; only their utility priority gives way. *Editing beside a copy* (2026-12-19, the
probe's `edit`, two rounds alike): an effect's value changed over and
over showed in the viewer 19 and 20 ms after while the copy was made and
17 once it was (p90 27 and 24 to 25), at 15 and 14 ms of the main thread;
a step of the playhead 17 either way, its longest 71 and 36. The copy was
made 10 s after opening all the same. Nothing to mend. *Not measured:* a
hot Mac and Low Power Mode, which need the hardware.

**F203 — *(fixed)* A loud song ended the app.** Found by the owner on
2026-12-18, adding songs beat matched elsewhere: the app crashed, and the
project, saved before its analysis, crashed it again at every opening.
`AudioEnvelope.level(forRMS:)` turned a level into a byte with no upper
bound. The envelope is measured on the file's channels mixed to one,
which AVFoundation adds up, so a stereo song mastered loud passes full
scale (the one that did peaks at -4.2 dB RMS a channel), and `UInt8`
traps past 255. Anything over full scale is now 255. Any such song would
have done it, imported any way; the fixtures were all quiet or mono.
The other conversions to a byte in `Analysis/` are bounded already.

**F205 — *(fixed)* A whole episode in view.** 1,200 clips on two layers
of a 24-minute video, with a song, each under two points wide: a zoom
step took 1,068 ms, a frame step 49 and a nudge 239 (medians, release, M2
Max). Nearly all of it was SwiftUI keeping 1,200 whole clip blocks up to
date, each with its menu, gestures, handles and accessibility actions,
on a clip no one could press. Clips narrower than `minimumHitWidth` (6
points) are now drawn together (`ClipSlivers`), the render progress bars
too. One has its own block while it is under the pointer, selected,
dragged or open in the motion designer, as do those beside it, which an
edge drag can be handed to; with VoiceOver on, every clip has. *After:*
24 ms, 4 and 71. The event tests found more: the press areas of clips
this narrow overlap, and the later lay on top, so a click picked the clip
beside the one under the pointer, and the blade, finding its time outside
that clip, did nothing. The clip under the pointer is now on top.
*Left as they are:* a drag of a clip under about 4 points wide trims it,
as its handles cover it; that the pointer gives a clip its block isn't
tested, since SwiftUI hears only the real pointer hover (a click, which
does the same, is); joining transitions each still have a view. *Open:*
71 ms a nudge, the same zoomed in, so it isn't the clips drawn: F208.

**F206 — *(fixed)* Keyframes by the tens of thousands.** The graph drew a
mark and a piece of curve for every keyframe in view, twenty or more to a
point of width. With more than three to two points, the curve now keeps
each column's first, last, highest and lowest, so a spike one frame long
still shows, and a mark within a few points of one like it isn't drawn.
With 34,560 keyframes: opening 221 ms from 397, a scroll step 56 from
148, an edit 80 from 173; with 2,000, 8 from 12 and 10 from 13; with 100,
the same. The rest of the time goes to reading each keyframe in view
once.

**F207 — *(fixed)* Filmstrips of a 24-minute clip.** At a picture a
second, a row worked out where each of 600 uses lay over the whole strip
to keep its own part. It now looks only at its own cells, found by
halving: a trim step 12 ms from 25 (longest 21 from 60), a scroll step 8
from 10. The grid of scenes, measured for the first time, took 28 ms a
scroll step, with uses or without, and 41 a trim step with 600 uses
(longest 93).
*The grid, improved (2026-12-20):* a trim step 12 to 16 ms from 43
(longest 29 to 37 from 95 to 101), a scroll step 21 to 27 from 31 to 36,
release, three rounds against two before. Every edit looked through all
600 uses for each of 1,440 scenes, a quarter of a trim; the uses are now
joined once and each scene finds its own by halving. And every row in
view was drawn again, with its clips' menus and actions; a row is now
compared by what it shows and what its menus read (`GridRowInputs`).
Scrolling is the making of new clips, about ten a step of 120 points.
With one part left out at a time, what cost was layers: the rim and the
duration are now drawn in one canvas, and a row's dividers in two shapes.
The menus and VoiceOver's actions cost nothing measurable. *Left:* about
2 ms a clip, 6 of a step's being the AppKit view that takes the mouse;
sharing one between a row's clips would take the context menus off them.

**F208 — *(fixed)* Work for each clip after every edit.** What was left
of a nudge among 1,200 clips (F205). `ViewerCopies.stretches`
standardized the URL of each clip's file, which asks the file system; now
once a file. `keepTransitionsWithinScenes` looked through the layer for
the clip before each one, then whether either had a transition; it now
asks that first. 50 ms a nudge from 71. The largest of the rest that is
the app's own is `followMusic`, run as the edit is made and again once
it lands, a tenth; most is SwiftUI's. No test is timed: the sampled
share is the evidence.

**F191 — *(fixed)* A browser test could miss a scene.** It looked every 5
ms for which scene plays, from the main actor, so a pause there longer
than a scene of 0.4 s hid it. The step first noted, having the skim
report each scene it takes, wouldn't have helped: the skim hears where
play is on the main thread too, and steps over the scene itself, which
does no harm in the app. A test now tells the skim where play is and
checks the scene at each time, and the one that really plays asks only
that scenes come in order and end on the last.

**F209 — *(fixed)* A paused viewer could keep a half-decoded frame.**
`CancellationStress`, comparing the viewer at rest with a fresh player,
found two players showing the same moment differently: a disc half gone
and part of another frame's beside it. It isn't the app's drawing. A
bare `AVPlayer` given the plain file does it, when the item is prerolled
before the frame it was sent to has come: 3 of 240 frames, the same ones
each time. Prerolled after, none. The viewer prerolled each new item as
soon as it was ready, which is before. It now waits for the item's first
picture, for 250 ms at most, since a paused player sometimes holds the
picture back until it is prerolled. Only H.264 from Apple's encoder with
reordered frames did it, of the files tried (240 frames each): x264 with
and without B-frames and at 1080p, x265 and Apple's HEVC didn't. Footage
with a viewer copy is played from the copy, so this was met before the
copy was made.

**F210 — *(fixed)* Open-GOP H.264 in an MP4 couldn't be sought into.**
In a 10 s movie from ffmpeg's x264 with `open-gop=1:keyint=48`, 113 of
the 240 frames failed in `AVAssetReader` and `AVAssetImageGenerator` with
-11821 over -12137, and a player sent there showed nothing; x265's open
GOP lost one frame a keyframe. Where the encoder kept no B-frame as a
reference, reads gave a wrong picture instead, with no error (11 of 237
tried in a 10-minute file). F162's cause, in the file itself: ffmpeg lists
the open keyframes like any other. Such a file is now opened through a
movie of its own index that describes them in a `sync` sample group, as
Apple's encoders do theirs (`OpenKeyframeMovie`): every frame tried comes,
and rightly, as fast as before (25 ms at most). Told by a listed keyframe
that a frame shown before it follows, with no such group in the file.
Tried first, taking them off the list: right, but a seek decoded from the
last closed keyframe, which many encodes have only one of; 47 of 50 seeks
failed in a two-hour film, which the fixtures of a few seconds didn't
show. The check takes 0.04 s for that film. *Left:* a fragmented MP4 of
such video fails the same way and isn't helped, its index holding no
samples; remuxing it unfragmented helps.

**F214 — *(fixed)* The same in Matroska files, after F162.** F162 wrote
the open keyframes as partial sync samples, and frames were still lost
after each when several came in a row: 129 of 237 in a 10-minute x264
encode at its medium preset. The movies now describe them as F210's do,
and are made again for projects made before (`MatroskaMedia.movieVersion`
3). Checked on 21 of the owner's own MKVs (H.264 and HEVC, 7 with open
keyframes, F162's file among them): 286 reads around open keyframes and
at random, none missing, none unlike the same frame decoded from 10 s
before, 0.27 s at most. F162's test marked an ordinary predicted frame a
keyframe, which no read can start at; real encodes replace it.

**F211 — *(fixed)* An edit took back a move of the playhead.** A change of
structure swaps in a new item at the time the player was at. Moved just
then, the playhead had sent the player somewhere it hadn't reached, or
sent the item going out while the new one was being readied, and nothing
sent the new one after it: the viewer rested on the old frame, and the
player, saying where it was, took the playhead back there. The new item
is now sent where the playhead last went, before it goes in. The test
moves the playhead just before the swap, which did it every time; how
many of the stress test's wrong pictures were this and how many F212
isn't known.

**F212 — *(fixed)* A seek that never finishes froze the viewer.** The
viewer sends one seek at a time, the latest move waiting for it.
AVFoundation now and then never finishes one that follows a preroll, as
every move after a rest does: 7 of 900 in a bare `AVPlayer`, on a plain
file and through the compositor, cancelling the preroll first or not;
none of 600 without prerolls, nor of 300 given a new video composition
during the seek, suspected first. Each was ended by asking again, which
the app never did, so one froze the viewer for good. A seek is now asked
for again, or the newest move instead, after half a second, or four
times what the last took, so slow ones aren't cut off over and over; the
log says so. Measured with the display asleep, so how often a person met
it isn't known. Prerolling is kept for what it saves when play starts.

**F213 — *(fixed)* An edit during a seek drew the frame being left.** A
change of values has the paused player draw its frame again, armed for
the player's time, which during a seek is still the old one: that frame
was kept as the paused one, and the frame sought might not show. It now
waits for the seek to finish.

**F34, F75, F76, F216 — *(fixed)* Files that go, change or come back while
a project is open.** What is known of a file's tracks is kept
(`MediaTrackCache`), and a Matroska file's reference movie opens whether
or not the file is there, so a file gone after it was first watched still
built as if present: no gap, and an export that ended on a failed read.
The file check now forgets a file's tracks before it flags it missing, an
export looks for its files before it builds, and one whose file goes
partway is said to have lost it, by name. Those looked for now include
effects' inputs. A clip at another speed and an effect's input asked for
their tracks without the check an ordinary clip has, so either one offline
failed the whole timeline in the viewer (F216); all three ask through
`trackInfo`. A Matroska file back after opening had no movie and none was
made until a save (F76): the check makes it before the file stops being
missing, and while it can't, as with one still being copied, the file
stays missing. A changed file whose new movie can't be made has none,
rather than one pointing at bytes that have moved (F34).

**F78, F215 — *(fixed)* What a replacement file has to cover.** The
stretches a project plays were taken before the new file's analysis, which
can last minutes while another window goes on editing; they are taken
again when it ends. They also left out the frames past a cut that a
transition there plays, so a file without them went in unremarked and the
transition changed; `neededRanges` adds those, as far as the old footage
had them, and a file without them is refused like any other too short.
Looking into how inputs are bound by file time turned up F215: a clip's
`duration` is its file's length, used in many places as the end of the
footage in the original's time. They differ by the alignment offset, so
with a second of leader in the new file, clips could be trimmed a second
past its end, and with a second missing from its head they stopped a
second early. `MediaClip.sourceEnd` is the end in the original's time;
the two are the same for a file never replaced.

**F217 — *(fixed)* A project locked by a window that has gone.** Opening
takes the project's lock, loads it, and only then hands the lock to the
session. A window closed in between had none to let go of, and the load
then gave the closed session the lock, which its window's leftovers kept
for as long as the app ran: opening the project again was refused, naming
the app's own process. Seen when `movieVersion` 3 (F214) had the first
opening make 35 reference movies again, long enough to close the window
in. Closing also cancels the load, whose files not yet read were then
taken for missing. A cancelled load now stops, and a session closed
meanwhile, in an opening or a save, lets the lock go and says nothing.

**F221 — *(fixed)* A project was "already open" in its own window.** A
session is empty until its project has loaded, which can take many
seconds, and the start sheet stayed up meanwhile with its buttons live
and nothing to say a project was on its way. Asked for again, by a second
click or from Finder while the app reopened it at launch, the project was
opened a second time in the same session, which met the first's lock; the
first went on once the warning was dismissed. Reported by the owner after
F217's fix, which is another way to the same warning; which click or
double-click led to it isn't known. The session now knows what it is
opening, a second request waits for the first, one from anywhere else
brings that window forward, and the sheet says "Opening…" with nothing
else to choose.

**F82 — *(fixed)* A copied clip's Keyframing effects looked hand-edited.**
A copy's keyframes are marked as made by the copy's effects, and the
marks are part of the fingerprint that tells whether anyone has edited
them since. `duplicated()` now takes the fingerprint again for each
effect whose own still matched, as `duplicateEffect` did; keyframes
edited by hand in the original still are in the copy. Pasting effects
wasn't affected: it makes their keyframes again at once.

**F83 — *(fixed)* A duplicated timeline's effects followed the
original's layers.** `duplicateTimeline` renewed the IDs of layers and
clips but only an adjustment clip's reach followed. The layer whose beats
a method follows, what Audio Keys and Waveform listen to, and an
expression's recorded reads now name the copies too. What the copy
doesn't have stays as it was: the project's music, which it shares, and
other timelines. Effects that were up to date stay so, so duplicating
runs no expression again only because the IDs changed.

**F84 — *(fixed)* A matte wipe's video wasn't counted as used.**
`uses(of:)` and `isUsed` count it, as a use of its own kind (`matteOf`),
so removing it is asked about and Find All lists it ("Matte of Matte
Wipe"); removing it puts the wipe back to noise rather than leaving it
pointing at nothing, and a pasted clip brings it along. Another kind of
transition keeps the setting without using it, and isn't counted.

**F220 — *(fixed)* A matte wipe's missing file was drawn as noise without
a word.** `missingMedia(in:)`, the check before an export, looked at clips
and effect inputs only, and `MatteMaps.load` leaves out what it can't
read, so a movie was exported with noise in place of the video chosen.
Found reading for F84. *Fixed:* the check counts the videos the wipes of
the clips played read, nested timelines' included, so an export stops
before its copies and names the file. One that is there but can't be read
stops it at the build (`CompositionError.unreadableMatte`), after a
movie's copies and mattes. The viewer still draws noise. As for any
missing file, WAV and stems exports and background renders stop too.

**F225 — *(fixed)* A held pattern showed the frame after its last.**
*Observed (2026-12-22):* `PatternClipTests.exportsShowThePatternsOwn`
"hold 100.0% from 0 at 30.0" failed in one whole-suite run, all 38 held
frames showing the footage's frame 45 for 44. *Cause:* a hold reads
1/48000 s of the file, stretched. With footage before it on its track,
AVFoundation gives a B-frame, which is stored after the frame that follows
it, as that following frame, wherever in the frame the moment is; plain
compositions without the app do it for every B-frame. The test's encoder
puts B-frames on odd frames but sometimes, with other encodes beside it,
on even ones, so the test failed by which it got. *Reach:* only footage
read from its file: ProRes has no B-frames, read right in every layout
tried, and exports make missing copies first (D14). A long video not yet
agreed to, a disk too full or a copy that failed leaves the file.
*Fixed:* the hold has a track to itself, which read right for every frame
tried; since F226 by the general rule there, and only where a file is read
without its copy. The small pictures (`TimelinePreview`,
`EffectThumbnails`, `MaskPicture`, `PatternMeasuring`) were built without
the copies and always read the file; they are given them now.

**F226 — *(fixed)* A clip turning round began on the wrong frame.**
*Observed (2026-12-22):* comparing exports read from an H.264 file with
the same read from its ProRes copy, frame by frame: a clip played
forwards, then backwards from where it ended, showed the file's frame 28
for its first backwards frame, 27. The viewer, which seeks, was right.
*Cause:* as F225. Each frame of a backwards clip is a moment of the file,
stretched; only the first went wrong, and only when it is a B-frame and
footage is before it on the track. The comparison written up under F225
had missed it, having no clip that turned round on a B-frame. *Reach:* as
F225, only while there is no copy. *Fixed:* a clip whose first piece is
under a frame long has its own track, when the file stores its frames out
of order (`needsOwnTrack`). *Also compared, and right:* one- and two-frame
cuts, stutters, ramps, echo, trails, frame blending, optical flow, looks
that read other moments, dissolves, and nested and pattern clips.

**F227 — *(fixed)* Pictures read straight from a file were a frame early.**
*Observed:* in a 23.976 fps file stamped in milliseconds, as from
Matroska, a freeze frame of frame 11 was written as frame 10; thumbnails
and the trim preview likewise. *Cause:* builds read a tick late for such
files (`videoReadNudge`); these read exactly on time, where a frame whose
stamp was rounded up hasn't begun. *Fixed:* `MediaTrackCache.readTime`.

**F228 — *(fixed)* The scene before showed where two copies meet.**
*Observed:* a clip at 37.5% across two copies showed the first one's last
frame at the frame where the second starts, in the viewer. This was with
the copies, the usual path, but takes a retimed clip across a scene cut.
*Cause:* each copy is read a tick late, but the join between them stood
exactly on the frame, and rounding put it a hair past. *Fixed:* the join
is a tick early.

**F229 — *(fixed, measured on CI)* A loop paused at each turn.**
*Observed:* by the owner, before every replay of a loop region. *Cause:*
the turn was an exact seek, which empties the player: files are decoded
from their keyframe, frames drawn and sound mixed again before anything
moves: 60 to 424 ms a turn on the CI runner. Beat Match had the same turn
in a copy of its own. *Fixed:* a second player, prerolled at the start, is
set going for the moment the first reaches the end, and they trade places
(`LoopTurner`; [loop-region.md](loop-region.md), "The turn", has the
measurements), in both. A queue player was tried first and was no better
with sound: its next item waits on the audio taps. The seek stays for what
the turner isn't ready for. *Left:* hear and see it in the running app,
with the beat tick; the memory of the second item.

**F230 — *(fixed, not measured)* Kept thumbnails came late.**
*Observed:* in the code. `FilmstripThumbnail` and `TimelineFrame` drew
black until their task had run, though the picture was in memory.
`FrameThumbnails` kept every time it had made a picture at, repeats and
all, for good, and `nearestKept` (the scrub's stand-in) went through every
file's and sorted all of the file's on each move. *Fixed:* a kept picture
is drawn in the first pass; the times are kept in order and once
(`PictureTimes`), searched outward from the one asked for, and forgotten
with their pictures. A picture two cells ask for is not made twice when
the second was still waiting its turn.

**F231 — *(fixed, not measured)* Thumbnails made again at each opening.**
`browser.md` ruled out keeping them on disk, as cheap to make and against
keeping per-asset data small. One in long-GOP footage takes decoding from
its keyframe, four at a time, and a cache outside the project is what the
README's principle allows. `ThumbnailStore` keeps a video's in the Caches
folder, at most 200 MB. *Left:* time a large project's browser opened a
second time, and compare a stored thumbnail's color with a fresh one's.

**F234 — *(fixed)* A black bar filled with the picture's color.**
*Observed (measured on CI, macOS 27.0.1):* the pillarbox test, once it was
run there: an untagged 240×180 movie in 320×180, drawn and exported with
its picture's grey from the left edge of the frame and ending a pixel
short on the right. *Cause:* the movie is SD, so its colors are converted,
and the kernel doing it (`ColorConform`) read its input at the output's
own position. Core Image may ask for more than the picture, or a tile of
it, and gives the input only what it has. The Color and Blending kernels
read the same way; Optical Flow's allowed for it. *Fixed:* all three read
by where the two regions are, transparent outside the input
(`KernelPlace`). *Left:* F195's pieces of small clips look like the same
fault; its way round is kept, not tried without.

**F235 — *(fixed)* Footage in other colors than its timeline's was
converted twice.** *Observed (measured on CI, macOS 27.0.1,
`SourceFrameProbe`):* a frame read alone differed from the same one read
in order, with nothing done to the clip, by 1.1 to 1.5 levels on average
in untagged SD footage; a PQ clip's orange in a Rec. 709 timeline was
handed over as stored (0.55, 0.45, 0.30) in the first frame of a read and
as (1.00, 0.53, 0.17) in the rest. *Cause:* F153 relied on AVFoundation
tagging source frames as the colors the video composition names without
converting them. Here it converts them, all but a read's first, and the
compositor then did again, so the seek tests were right to fail. From the
file or its ProRes copy alike; Rec. 709 in Rec. 709 has nothing to
convert. F153's test read first frames only. *Fixed:* each composition
track says its footage is in its timeline's colors (`declareFootage`), so
there is nothing to convert and every frame comes as decoded. Leaving the
colors unnamed did that too, but exports were then tagged as the source.
Renders made before are made again (`RenderSegment.formatVersion` 8).
*Tested:* F153's test over a later frame too, and
`f235UntaggedFootageIsDrawnAsWhatItIsTakenToBe`. *Left:* whether macOS
versions before converted too isn't known; F153 measured first frames.
HDR footage with Dolby Vision isn't covered.

**F237 — *(accepted risk)* Whole builds drew other frames than they should,
once.**
*Observed (CI, a virtual M1, 2026-12-25):* `RenderingChecksTests`, beside
other suites, failed two tests that passed in the next runs, the same
commit's among them. The viewer's frames were 9.5 levels off the export's
compositor on average, and for four kinds of transition every frame outside
them differed from the timeline's without them, while a frame read alone
matched the same build read in order. *Suspected:* a read a frame off its
footage, which alone makes about that difference (6.4 levels, without the
barcode). Neither that nor the cause is confirmed, nor whether it happens
off CI. `FrameShiftProbe` builds and reads such timelines over and over and
says, for a wrong frame, whether the build, the reading or the drawing was
off.
*Reproduced off CI (M2 Max, macOS 27.2.1, 2026-12-25, `eaa604f0`, so with
F234 to F236 fixed), one frame at a time:* a timeline frame shows the source
frame before its own, the other 47 right. With `FrameShiftProbe`'s 6 workers
1 of 3,579 builds had one, beside the suites it first failed next to, and
none of 2,940 alone; with 12 workers 50 of 10,938, the viewer's builds and
the export's alike. On CI (four runs, 3,141 builds, with F234 to F236 fixed
and without) none did.
*Cause of those: AVFoundation loses a frame as it decodes H.264 with the Mac
busy decoding and encoding.* Traced in the compositor, the frame it was
handed was the one before every time (58 of 58), and outside transitions it
drew what it was handed. Read by `AVAssetReaderTrackOutput` with none of the
app's code, the same movies came a frame short now and then, from a
composition (47 of 48) and from one file by itself (71 of 72), while other
reads of the same files were whole. The reader ends `.completed`, with no
error. Compositions made without the app's code lost frames too, with exact
times, with `exactGridNudge` and half a frame in, so the nudge isn't it.
Where the video composition wants the lost frame, it hands over the one
before. ProRes 422 lost none in 623 rounds, in which H.264 lost 12 over two
such reads a round: likely safe, not proven.
Under the same load reads also stall for good in `copyNextSampleBuffer`,
plain ones included (10 of 12 workers in one run); whether by the same fault
isn't known.
*A sign of it:* the lost frame's stand-in was the very buffer of the frame
before in the three cases looked at, but so were 95 of 23,453 right frames,
whose buffer had been used again: enough to look twice, not to tell. The
compositor is given no time stamp for a picture
(`sourceSampleBuffer(byTrackID:)` is nil).
*Left:* CI's whole builds aren't explained by one lost frame each, and
weren't seen again. No exported file has been seen with a repeated frame,
nor looked for.
*Accepted (the owner, 2026-12-25):* the fault is macOS's, and it takes a load
far past ordinary use. The viewer and exports read clips from their ProRes
copies, an export making those missing first (`ViewerCopies.makeAll`). The 44
copies of a real project held every frame of their originals. A check in the
compositor, decoding a lost frame again, was begun for exports and dropped.
*Still exposed:* a copy is made by reading its original once, and checked
against the frames that read gave, not the original's own; and an original is
read where there is no copy, as for a long video waiting to be agreed to
(`wholeCopyLimit`) or with the disk full. Should a copy be found a frame
short, compare its times with the original's as it is made.

**F236 — *(fixed)* ProRes copies were read on the cooperative pool.**
*Observed (CI, a virtual M1):* `RenderSchedulerTests`, run alone, timed out
on `main` waiting for renders to start, and beside other suites the run
hung. The samples show `ViewerCopies.copy` holding threads of the pool in
`copyNextSampleBuffer`, and every other read waiting (F159). One project
copies one file at a time, so the app was within its margin; each of these
tests has a project of its own, and renders wait for its copies. *Fixed:*
a copy's frames and its reading back go through `SampleReading.run`, as
the analyses do, which hold no thread of the pool.

**F238 — *(fixed)* The scrub cache was read on the cooperative pool.**
*Observed (CI, a virtual M1 with three threads in the pool):* the event
suites run together stopped at a pattern waiting to be measured, two runs
of two. The sample shows three `ScrubCache` reads, of editors earlier tests
had opened, holding every thread of the pool in `copyNextSampleBuffer`, and
nothing else in the background running (F159). One window fills one cache,
and F159 counted that as the app's margin; each window has a player of its
own, so several windows used up more of it. *Fixed:* each frame is read
through `SampleReading.run`, as a copy's are (F236). Of the app's reads
F159 lists as blocking the pool, none is left.

**F239 — *(fixed)* A fast scrub's stand-ins were too light.**
*Observed (CI, `aSteadyDragNeverStepsBack`):* a filmstrip picture shown
while the player caught up read 72 where the frame it was of read 54, on a
linear scale to 255, and the others as far off by the same curve. *Cause:*
AVFoundation tags the pictures as CoreMedia's Rec. 709, whose curve isn't
that of `CGColorSpace.itur_709`, which `ScrubStandIn` drew them in; the
conversion lightened them, and the buffer was then tagged as CoreMedia's.
Freeze frames had the same (`FreezeFrameCapture.encoded`). *Fixed:* they
are drawn in the space the buffer's tags are read as, so a picture already
in it isn't converted, and any other still is.

**F85 — *(fixed)* A refused script result was reported as kept.** Each
change is checked at its line against the clips locked when the run
began, so one locked meanwhile (the Motion Designer opening on it) was
refused only when the whole result was written, which nobody was told.
`ProjectState.write` now says why it refused; the run ends as `refused`,
with the reason in the console and an alert, and its step is named only
once the changes are in.

**F240 — *(fixed, not measured)* The copies' files were looked at by every
edit.** `ViewerCopies.refresh` read the size and date of each copy's
footage, then the copy's own file three times, on the main actor: once as
the viewer asked for a build and again once it had it. An edit now takes
what is wanted against the copies as last seen, in memory, and the files
are looked at in the background (`checkFiles`), once a file; what that
finds gone or replaced is dropped then, and the viewer built again. The
look is still made at once as a package opens, as an export asks, and as
footage replaced at its place is accepted, since the build that edit asks
for would otherwise draw the file before. Copies are chosen and deleted on
the main actor as before.

**F241 — *(fixed, not measured)* Masked scenes were asked of the disk.**
`SubjectMaskMaker.missing` looked at the file and hashed its folder's name
for every stretch each time it was read: up to three times an edit, at
Play, and every 250 ms while renders waited. What isn't made is now kept
(`unmade`): the store is asked at once only of stretches new to the
project, and of all of them in the background after each edit, for
mattes cleared from the Caches folder, and before anything is started,
for those another window made.

**F242 — *(fixed, not measured)* The render cache's folder was read by
every plan.** Which of the plan's renders are there is now taken from one
listing made in the background, and no render starts until it is done.
Which to delete is still worked out and done on the main actor, against
the plans as they are then: a deletion that ran late would keep an older
plan's renders and delete a newer one's. The folder's size after each
render is added up in the background too; it is evicted from only when
over its cap.

**F243 — *(fixed, not measured)* Memory was given back all at once, and
only when asked for.** `MemoryWatch` now has the caches keep a share, half
and then a quarter, and nothing only when memory is critical; holds them to
it and draws nothing ahead for a while; and gives it back over minutes.
`MemoryKeeper` cuts them down before the system warns, when the app holds
over half the Mac's memory, and while it is hidden or long behind another
(`docs/rendering.md`, "When memory runs short"). A trim of `ClipPictureCache`
by use alone would have dropped the frames at the playhead first, since
they are drawn first: it takes the pass drawn ahead from its end. The
viewer's kept timelines and the filmstrips' generators, now 32 at most,
hear it too.

**F244 — *(fixed, not measured)* The scrub cache read what it held.** It
reads the runs of frames it is missing, from the playhead on first, then
back from it. It first waited for `PlayheadPrerenderer`'s pass as well, so
the two shouldn't slow each other; but that pass seeks for each frame, and
`CancellationStress` found nothing kept 0.9 s into a rest. They run side by
side again, as before.

**F245 — *(fixed, not measured)* A save hashed the project's file on the
main thread.** What `ProjectFileMonitor` compares later changes with is
read and hashed in the background, while the save or the opening is still
under way, so no check for changes from outside falls in between. A change
from outside is still hashed on the main thread as it is noticed: it is
rare, and the project is read again then anyway.

**F246 — *(fixed, not measured)* A value drag's step did its work
several times over.** The key of the step before is kept, the pipeline is
handed this one's, and `MixCurves.replace` does nothing for the curves it
has. What is left of a step is one key, its comparison with the last, and
drawing.

**F247 — *(fixed in `2894f64` and `46fb8fe`)* A loop's turn left to a seek
failed the tests of the turner's.** `LoopTurner` leaves a turn it isn't
ready for to a seek, by design. In all five failures of
`itStandsStillForLessThanASeek` it had taken four of the five turns, and a
seek the other; `itTurnsWithoutAJump` counts seeks too, and failed once by
that alone. Both now try again, up to four times, for turns that are all the turner's
(`withoutASeek`), as strict about those as before.
`aTurnItIsntReadyForIsASeeks` calls a turn off to see that a seek takes it
and the next is the turner's again. *Left:* why it wasn't ready. It has
only been seen beside the whole suite, not with every core busy, so the
lead is the main actor, which that suite shares: a turn is armed on it
0.45 s before the end, and held up for longer than that, it is missed.
Each time now prints the longest it was held up: 0.98 s, the one time
since that a turn was missed unforced, and the retry passed. So a long
stop of the app's own main thread costs a turn as well, and arming sooner
(`LoopTurner.armLead`) would be the thing to try. *Since explained
(2026-12-29):* another failure of `itTurnsWithoutAJump`, where a turn
didn't come in 20 s and the player was outside the loop, came back in two
whole-suite runs in a row once a new suite had changed the tests' order.
The main actor was held for 3 s and more, so the player ran from the
loop's end to the clip's, 3 s later, and stopped. Sampled, what held it
was `aTransitionChangesOnlyItsOwnFramesAndASeekDrawsItTheSame`, which
compared its frames there: 12.8 s in one 20 s stretch, where no other
test took over 1.8 s in any. Run beside it alone, the loop's test failed 3
times of 3. *Fixed:* it compares them off the main actor, and the loop's
test beside it passes 3 of 3. *Again (2026-12-30):* with two new suites,
7 of 15 whole-suite runs failed in the playback tests, 6 of them in
these, and none of 5 without them the same day. A watch that sampled the
process whenever the main queue didn't answer for 0.35 s named the rest
of `RenderingChecksTests`, which went through their frames on the main
actor for up to 4 s at a time. Beside them alone the loop's test failed
6 times of 6. *Fixed:* none of that suite is on the main actor now, and
it passes 3 of 3. *Left:* `BeatMatchSessionTests`,
`VoiceIsolationPlaybackTests`, `EffectsPanelPlayheadTests` and
`ProjectHistoryTests` held it for 1.4 s at most, against the 3 s from
the loop's end to the clip's.

**F248 — *(open)* Turns with sound may come early.** Two passing runs
measured -0.176 and -0.181 s over four turns with sound, where others
measure under a millisecond: the loop took less time than what it is
counted as playing. The test only has an upper limit, so it passed. *Next:*
print each turn's time, and see whether the end of the loop is cut off or
the player's clock is what is off.

**F249 — *(fixed in `ee629f1`)* An export's sound read that never ended
held the export for good.** *Expected:* an export finishes, fails or
stops when told to. *Observed (2026-12-28, two whole-suite runs, one of
`trim-tool`'s, with the same stacks):* `run-tests.sh` stopped the run with
`aMovieExportPassesAndHoldsItsSound` on "sped up changing pitch, ending
with the timeline, cut to make room", its thread in
`copyNextSampleBuffer` under `TapFreeMix.read` and every media thread
idle. *Cause:* that clip's sound has 40 ms of silence after it
(`RetimedSoundFlush.drain`), all the timeline has room for once cut. That
was enough when measured on 2026-11-30, but since 2026-12-02 scrub reads
drained by 40, 60 and 80 ms stalled where 250 ms didn't (F166), and only
the scrubbers were changed. *Fixed, both ends:* an export reads its sound
from a copy of the composition that drains such a track for the full
250 ms, past the timeline's end (`RetimedSoundFlush.drainedPastEnd`), and
still takes only the timeline's length, so nothing sounds different. And a
read with no buffer for 30 s is left behind and started over, twice at
most before the export fails with a message; Stop ends it meanwhile
(`ReaderPull`). *Measured (`EXPORT_SOUND_STALL=60`, four at once, the
owner's Mac):* that case stalled in 56 of 60 reads as the timeline holds
it, and in none drained past the end; the three slowed cases in none
either way. Four whole-suite runs since had no hang and no real stall. The
sound could now also be heard to
its end in an export rather than cut 40 to 100 ms short (F142's
trade-off); not done, since playback cuts it the same way.

**F250 — *(open)* A movie export stalled in the export session.**
*Observed (2026-12-28, once, a whole-suite run of `main` at `22b583a`):*
`anExportWritesTheFramesTheTimelineHolds` never finished "109.6 frames at
-37.5% from a cut". The app was in no read of its own; AVFoundation's
threads for reading, drawing, compressing and writing the movie were all
idle, waiting. It is F138's kind of stall, at the same speed, whose fix
left 0 of 360 reads stalling. `ReaderPull` doesn't help: the session does
the reading. `F138_REPRO=1` still finds 0 of 360 reads stalled, but it
only reads, and this export was writing. *Next:* export that clip many
times over, and see whether a stalled session can be cancelled without a
crash, before the app watches its progress.

**F251 — *(fixed, cause of the first miss open)* A loop could turn by
seeks for good.** *Expected:* a turn left to a seek is followed by the
turner's own. *Observed (2026-12-28, once, `LoopTurnerTests` alone, the
main actor never held up over 0.03 s):* a turn called off once armed, the
waiting player stood at the loop's start and wasn't ready in the 20 s
after, some ten rounds. *Cause, from the code:* `LoopTurner.prime` ends
quietly where the player isn't in a state to preroll, and waits for good
on a seek or preroll that never completes; nothing tried again. Which it
was isn't known. *Fixed:* a player not ready within 3 s is let go and
another made, given twice as long, and so on. The log says what the first
was waiting on, for when it is seen again.

**F253 — *(fixed, why the hover's end is missed open)* Skimming the
timeline showed nothing after a clip was skimmed in the browser.**
*Observed (the owner, 2026-12-29):* it worked again once a clip was
skimmed in the clip bin. *Cause:* a strip hears the pointer from the
window's moves (`StripPointer`), but the browser heard it leave only from
SwiftUI's `onHover`. Where that didn't come, the browser's clip stayed
over the timeline's picture, which was skimmed unseen behind it; the clip
bin's strips take the same skimmer over and end it themselves. That it
didn't come in the app is inferred from the bin's cure, and why isn't
known: in the test's window, which is never key, it never does. *Fixed:* the browser hears the pointer leave from the
moves too (`onPointerLeaving`), and skimming the timeline ends a clip's
skim however it was left.

**F254 — *(fixed)* A see-through clip showed the clip before it through a
whole transition.** *Reported (the owner, 2026-12-29):* a Cross Zoom to a
clip under 100% opacity kept the clip before until its end, then dropped
it at once. *Cause:* the picture after was the clip over all that was drawn
by then, and at a joined cut that includes the clip before, whose extra
frames are on the same layer. The renderer went wholly over to the picture
after, which had the other clip in it. A way out had it the other way
round, the clip after showing from the first frame. *Fixed:* each clip of
a joint is drawn over what is beneath their layer (`Drawing.draw`). Only
stretches with such a joint are rendered again (`joinsPictures`). The
stack each level of nesting takes was kept as it was: a first try used
more, and timelines nested to the limit ran out in a debug build.
*Left then:* the kinds that act on the clip alone (F255).

**F255 — *(fixed)* A see-through clip showed the clip before it through a
dissolve.** Cross Dissolve, Film Dissolve, Wipe, Slide, Zoom and Spin fade,
cut or move the clip over the clip it joins, which a see-through clip
showed to the transition's end, then dropped at once. *Fixed:* as much of
the other clip is let go as the transition has covered (`JointMix`), so
half way through a dissolve half of each picture is there. Solid clips are
drawn as before, to within 0.012 a channel, also reaching past the frame
and motion blurred. A solid clip that doesn't fill the frame now fades the
other out around it too. *With it, for F254's kinds too:* the solid clip
before hid the layers under it from the whole stretch (`withoutHidden`),
so where it was let go nothing showed; it hides them now only where the
clip after would. Stretches with such a joint are rendered again once.
*Left:* clips in patterns and adjustment layers. *Seen beside it, not
fixed:* Core Image draws an enlarged picture a tenth see-through in the
frame's outermost column where it is moved by some exact amounts (1.25×
and half the frame), with or without a transition.

**F256 — *(fixed)* Matte Wipe jumped at its start and Ripple washed the
picture out.** Core Image's noise has random alpha, which its color matrix
divides by, so 45% of the blocks came out past white and showed at once;
the noise is multiplied by its alpha first, and its blocks are now spread
evenly from dark to light. Ripple was given one color as its shading, which
Core Image reads as a lit ball by each wave's slope, so still water was
lightened by a quarter as well; its waves now only move the pictures. They
also reached past the pictures and left clear pixels at the frame's edges;
the pictures go on past them. Both are rendered again once, but not a
matte wipe by a video.

### Fixed early in the review: detail

**F1 — The loop region's end edge couldn't be taken.**
`UI/Components/LoopBar.swift:177`. The edge handles straddle the chip's
ends, but the region's content shape was the chip's own rectangle, which
limits hits for everything inside it: the outer half of each handle was
dead and a press exactly on the end edge reached nothing.
`LoopBarInteractionTests` failed its edge click and drag on every
`UI_EVENTS` run, hidden by F2. The content shape now reaches half a
handle past each end, sideways only.

**F2 — Event runs ended early and reported success.** A test pressed
Space on a focused `NSButton`; its click flash left a `CFRunLoopStop`
that, landing on the main run loop Swift Testing runs on, made the
process `exit(0)` without a summary, so later tests never ran and
printed failures still exited 0. Traced in `lldb` on `CFRunLoopStop` and
`exit`. The button's cell now counts the click instead of flashing.
*The same way, any posted event (2026-11-30):* a test posting an event
to the app's queue (`NSApp.postEvent`) ended the process with status
0: a `keyDown`, a `flagsChanged` and an `applicationDefined` event
alike, so not a key equivalent or a key handler. An `atexit` stack
showed `exit` called from `swift_task_asyncMainDrainQueue`: with no
`NSApp.run`, nothing is inside AppKit's event fetch, and the queue's
wake-up stops the main run loop Swift Testing runs on. The app runs
`NSApp.run`, which takes it, so nothing the user meets. The commit hook
refuses a test that posts (`bea594d0`); the harness sends its events
with `NSApp.sendEvent`.

**F3 — Convert to Path's refusal said "nil".**
`EffectsPanelEffects.swift:329` interpolated the optional `Effect.name`;
it uses `displayName`.

**F6 — The binaries recorded SDK 15.0** (`LC_BUILD_VERSION`), the
deployment target, though built with the 27.2 SDK. With the minimum at
26.0 they record 26.0: behavior "linked on or after 26" is had, behavior
new in 27 isn't. That works round the symptom; the recorded SDK is
still not the one built with, F113.

**F8 — A failed export lost the file it was replacing.** Movie, WAV Mix
and stems exports deleted the destination before writing. Each writes
beside it (`Export/ExportFile.swift`) and swaps in only when whole;
tests stop a mix and a stems export halfway.

**F9 — A take that couldn't be copied into the project was deleted** by
a `defer`. It is kept in the Recordings folder and the error names it.

**F10 — An outside edit was marked seen while the Motion Designer
refused it,** and the next save wrote over it. It waits until the locks
go.

**F11 — Stale background renders for effect inputs.** The render key
never read `DrawClip.inputs`; it names the input's file, stamp and
played stretches, or describes the nested timeline. The test fails three
ways without the fix.

**F12 — The Waveform and Audio Keys heard silenced clips;** one check,
`EditingProject.soundIsHeard`, states the mix's rule.

**F13 — Beat match played every enabled sound track** while its
waveform, the timeline and export use the first. It plays the first.

**F14 — Status lines behind the code,** corrected in the docs.

**F15 — Logged names were read as format strings.** Thirteen `NSLog`
calls interpolated into the format; twelve `%@` in a project's name
crashed a probe with a bus error. Each logs `"%@"` with the text as its
argument.

**F16 — Matroska files that crash, hang or overrun the index:** lacing
running past its block (a trap), children bounded by the file rather
than their parent, fixed lacing over nothing, a million tracks with a
linear lookup, a timestamp scale of 0, PCM samples past the file. Each
is refused or not indexed; a sweep of every cut and changed byte of a
small laced file reads or refuses, never traps. Not yet run under the
address sanitizer.

**F17 — `audio.bin`'s start overflowed** (Int64.min); starts beyond
2^40 windows are damage.

**F18 — An edited viewer-copy index could delete any folder**
(`../../..`); only plain names with times that fit are read. The test's
sibling file was deleted without the fix.

**F19 — A cache folder linked out of the package was emptied;** both
clean-ups clear only a folder resolving inside the package.

**F20 — An allowed script could import code no one allowed.** Allowing
covers the name and hash of every other file in the script's folder, and
the helper forgets a script's own modules when it ends. Links in the
folder are refused since F89. Residual, F124 (it pointed at F55, which
covers confined expressions only): imports reaching outside the
folder, the interpreter's start-up (`site`, `.pth`), and what a run
leaves in the shared scripts helper, threads included.

**F21 — Expressions could read terminals and the home folder.** `/dev`
is gone from the readable list, an installation that is or holds the
home folder is left out, and fork, `posix_spawn` and `subprocess` of the
interpreter are tested refused.

**F22 — Repeated IDs crashed the app;** a file repeating a media file's,
timeline's, layer's or section's ID is refused, naming which.

**F23 — A negative keyframing component trapped, and package repeats and
delays trapped or hung;** components outside the control write nothing,
passes are finite and at most 256, a delay too far draws the present.

**F29 and F66 — Backups ordered by name.** Outside backups begin with the
project's name, so after a rename each new one was pruned as soon as it
was written; package autosaves were named in local time, which repeats
an hour when clocks go back. Outside backups are ordered by the time in
their `backup.json`; autosave names are in UTC.

**F48 and F49 — Numbers no project has, and text runs past their
words,** crashed on opening or the first redraw. Times beyond 10^9 s are
refused where read; frame sides outside 1 to 16,384, frame rates outside
0 to 1,000, beat positions past 2^20 and runs outside their words are
refused at load with a message.

**F63, F64 and F65 — Saves and outside edits.** A save half a second
after an edit came before the two-second check and wrote over an outside
edit; saves and reloads shared a busy flag the save cleared mid-reload;
and a file that couldn't be read was marked seen and then saved over. A
save now waits for a reload and takes a change first, asking while there
are unsaved edits; a change it can't take is never written over by an
automatic save and Save asks; an unreadable file is read again once and
then told, naming the project.
