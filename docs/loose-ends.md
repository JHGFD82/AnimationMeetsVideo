# Loose ends

Status: **temporary**. Known gaps left from the UX pass of October
2026 (PR #24, merged as c17953e) and since. The in-app checklist was
completed in November 2026. Resolve these notes or move them into the
documents they belong to; delete this file when it is empty.

## Known gaps

- **Keywords not yet tried in the running app.** The Assets tab's
  keywords ([keywords.md](keywords.md), merged December 2026 as
  bfc4ea65) were checked in snapshots (`UISnapshots/clipsTabKeywords`,
  `keywordFilterAndEditor`) and Command-K with real events
  (`ClipsTabEventTests`), but not on screen. To look at: the Keywords
  submenu's checkmarks in a context menu, the keyword editor popover
  opening from a menu item (it waits a turn of the run loop for the
  menu to close), the keyword list scrolling past seven rows, and
  dragging a keyword from the list onto a strip with the mouse (the
  drop is tested by handing the strip a drag, not by a real one).
  Keywords also aren't in Python scripting yet (`ProjectBridge`).

- **Sound renders that come out wrong only on CI.** Three tests that
  read the mix offline failed once each on a loaded runner, while the
  same commits passed elsewhere: `ScrubAudioTests`
  (`aGrainIsTheMixUnderThePlayheadFadedAtItsEnds`, the middle of a grain
  read as silence or doubled), `DetachAudioTests`
  (`aNestedTimelinesSoundDetaches`, levels before and after differed)
  and `LoudnessMasteringTests` (`aQuietMixIsRaisedToTheTarget`, a 3 s
  render came out 3.072 s and 0.3 dB off). A voice isolation render was
  once 2.048 s for 2 s, too. Both lengths are whole slices of 4096
  frames, so the reader seems to hand over extra or silent slices under
  load; all of these read through `AVAssetReaderAudioMixOutput` and the
  taps of `AudioLevelTap`. The load is the suite itself: uncapped,
  Swift Testing starts nearly every test at once, and on the runner's
  few cores almost all of them took over 100 s, with beat and scene
  analysis (utility priority) stuck at 0% past their two-minute waits.
  Run locally under `taskpolicy -b` with every core busy, the whole
  suite failed the same way (147 issues); capped at eight tests at a
  time it passed, no slower. CI now runs with that cap
  (`--experimental-maximum-parallelization-width 8` in
  `.github/workflows/build.yml`). Still open: whether an export on a
  Mac that busy could get gaps too: exports now mix without taps
  (`TapFreeMix`, F131), track readers through each track's effects and
  curves, so the question is left only for the tests' and scrubbers'
  offline reads through the taps.

- **The export queue lives in UI/.** `ExportWindow`
  (`UI/Export/ExportWindow.swift`) holds the queue's logic (starting,
  queuing, stopping, the destinations in use) beside the window it
  shows. AGENTS.md would put that logic in a non-UI type such as
  `Export/ExportQueue.swift`, with the window reading it; left until
  the queue next changes, since it moves every reference to it.
- **Exports in use are told apart without case.**
  `ExportDestinations.conflict` compares the places exports write
  (`ExportWindow.Job.places`: the destination, and a stems export's
  files) without case, so on a case-sensitive volume "a.mov" is refused
  while "A.mov" is in use; chosen when the check was added, since the
  Mac's volumes ignore case by default.

- **Speed: the menus follow playback.** To keep every item's
  on or off state exact, `TimelineMenuStatePublisher` checks the playing
  time once a frame while a timeline plays (the menu bar is rebuilt
  only when an item turns on or off). A check takes 0.23 ms with 321
  clips (`DenseProjectBenchmark`, M2 Max, release), under 1% of a frame at
  24 fps, so it is left as it is.

- **Left from the UX review.** While the Motion Designer is open its
  clips are locked ([motion-designer.md](motion-designer.md)): edits from
  elsewhere that would change them are shown locked and not offered, and
  refused with a note saying why if they come anyway. Still only
  refused, not greyed: the timeline's keys (B, Delete, the nudge keys), the keyframe
  lanes on the timeline, the browser's commands, and a drop on empty
  track that would push a locked clip. A song moved elsewhere leaves a
  locked clip attached to it behind, a redo refused meanwhile is lost,
  and an undo refused clears the redo stack.

- **Pasted media is analyzed again.** Scene detection runs anew in the
  project it is pasted into instead of taking the results the other
  window already has in memory. Its saved reference data does come along
  at the next save. Taking them would mean seeding `AssetAnalysis` with
  each result's source file, unsaved state and held pictures, which its
  race tests guard closely; left until it is worth that care.
- **Reference data of media referenced in place** comes along with a
  paste only while the project it came from is open in a window: the
  app finds that project through its window. Media inside the other
  project's package is found by its path and doesn't need that.

- **What SwiftUI could take over, and what it can't.** Tried on macOS 27
  in December 2026, each beside what the app has; nothing was switched.
  - *Drag endings* (`onDragSessionUpdated`): `EffectsDragSession`,
    `TransitionDragSession` and `MediaDragSession` watch for the next
    press, or the button, since a drag SwiftUI starts told no one it had
    ended. It now says so, and reports drags begun with `onDrag` as well
    as `draggable`. Still to see, with a real mouse: that a cancelled
    drag ends too, and that the end comes after `performDrop`, which
    reads the session to tell a move from a copy. If so, the three can
    end there instead.
  - *Modifier keys* (`onModifierKeysChanged`): didn't hear the events
    tests send, which `FlagsMonitor` does, so the viewer's tests of
    Command would be lost for a file of 24 lines.
  - *Reordering* (`reorderable`, `reorderContainer`): no list here only
    reorders. The shapes' moves those picked in and out of groups, the
    effects' takes drops from the library and copies with Option, and the
    timeline's layers copy with Option and scroll their area.
  - *Pointers* (`pointerStyle`): used where a whole view has one. The
    timeline and the viewer pick theirs by what is under the pointer
    (`TimelinePointers`, `HandleCursors`), some 28 places that would have
    to change together.
