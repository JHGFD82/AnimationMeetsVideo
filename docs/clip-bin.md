# The clip bin

Built; not yet built on a Mac, tested or tried by hand. A drawer over the
timeline that keeps clips picked in the browser until they are used: a
selection is put by in it, and dragged from it to the timeline whole.

The rules are in `Model/ClipBin.swift`, the views in `UI/ClipBin/`.

## Opening it

The drawer is behind the bar between the viewer and the timeline
(`TimelineResizeHandle`), and slides up from it.

- **A click on the bar** opens it, to stay, and another closes it. A press
  that moves 3 points or more resizes the timeline, as before, and is no
  click, also when it comes back to where it began. **View > Clip Bin**
  does the same as the click. Open, the drawer has room of its own: the
  browser, the viewer and the side panel are that much shorter, and the
  timeline can't be dragged so tall that the drawer has none.
- **Dragging a clip** out of the browser opens it while closed, once the
  pointer is 24 points from where the drag began
  (`MediaDragSession.hasLeftStart`). It then lies over the panels rather
  than moving them (`ClipBinHolder`): a shorter browser can drop the row
  the drag came from, and the drag with it. It closes as the drag ends
  elsewhere, or a second and a half after clips were put in it, and stays
  while the pointer is on it.

  It covers the lowest part of the panels meanwhile, so an effect's input
  (`EffectInputRow`) or a timeline of the Timelines tab under it can't be
  dropped on until it is scrolled up.

The top edge drags it taller or shorter, from 84 to 320 points or what the
window has room for, and **its height is the thumbnails' size**
(`ClipBinMetrics`). Whether it is open and its height are kept for every
project, and go with Reset Panel Layout. It is hidden while the Pattern
Designer is open. While any other designer is open it lies behind it and
nothing in it plays: what the pointer had started stops as one opens.

## What is in it

- One row, which scrolls sideways. **A thumbnail is a whole clip**, however
  long, with its length on it: a video's first frame, or a sound's
  waveform. What the browser drags goes in as it is dragged: each clip or
  scene selected is a clip of its own, and a range is one clip.
  Where the system always shows scroll bars, the row has one under it from
  the first clip on, also while they all fit, and the thumbnails leave it
  room, so nothing moves as the row gets longer than its view.
- **The order is the media's**: series, season, episode, then order and
  name, as the browser's Series sort has it, then where each clip starts
  in its file (`EditingProject.orderedClipBin`). It can't be changed by
  hand. Correcting a file's season or episode
  ([file-info.md](file-info.md)) moves its clips to their place.
- **Markers split the row** (`ClipBinItem`): the season (S01) and episode
  (E05) stand before the first clip of each. A file with neither, which
  comes after those that have them, has its name instead, and so has
  another file of the same episode. With several series in the bin, each
  one's name stands before it.
- **No duplicates.** The same stretch of the same file, to within half a
  frame at each end, isn't put in twice; a note says it is there already.
  Stretches that only overlap are different clips.
- It takes video, sound and stills. Timelines and generators don't go in,
  nor files dragged straight from the Finder, which are imported first.

The bin is the project's, the same whichever timeline is open. Removing a
file from the project takes its clips out of the bin; the bin alone doesn't
count as a use, so Remove doesn't ask about it.

## Using a clip

- **Drag it to the timeline.** It lands by the rules of any drag from the
  browser ([browser.md](browser.md#dragging)), always whole: there are no
  ranges in the bin. Several selected clips go back to back in the bin's
  order.
- **Add to Timeline**, in its menu, or E, puts the selection at the
  playhead on the bottom layer of its area, by the browser's rules
  ([browser.md](browser.md#dragging)): video and sound selected together,
  or clips that don't fit there, go on new layers at the bottom.
- **A clip leaves the bin once it is on a timeline**, one in the Timelines
  tab it was dropped on included. Both are one step, so one Undo takes it
  off the timeline and puts it back in the bin. A drop that is refused
  leaves the bin as it was, and so does a clip dropped as an effect's
  input, which isn't on a timeline.

The drag carries which clips of the bin it is of
(`MediaDragPayload.binClipIDs`), since the session is over by the time a
drop is read.

## Playing one

Resting the pointer on a thumbnail for a fifth of a second plays the clip in
the viewer from its start, to its end, with its sound unless Skim Audio is
off. It is the browser's skimmer (`BrowserSkim`), so Space pauses it and
J, K and L shuttle it. When the pointer leaves, the viewer goes back to the
timeline. A still is shown, with nothing to play.

## Keyboard and VoiceOver

The bin is a panel of its own ([accessibility.md](accessibility.md), "Where
the keys go"). While it is the active one:

- ← and → pick the clip before or after and show its first frame, for Space
  to play; ⇧ extends the selection; Home and End go to the first and last.
- E adds the selection to the timeline at the playhead, ⌫ takes it out of the bin, ⌘A
  selects every clip and Esc lets go of them.
- The grip on its top edge takes ↑ and ↓ once focused.

**Add to Clip Bin**, in a clip's menu in the browser and among its
VoiceOver actions, is the way in without a drag; the drawer needn't be open.
Each clip reads as its name, season, episode and length, with Play, Add to
Timeline, Remove from Clip Bin and Show in Assets as actions. The bar
reads the timeline's height and whether the bin is open; pressing it opens
or closes the bin and adjusting it resizes the timeline.

## Saved

`clipBin` in `project.json`, left out while it is empty, in the order the
clips were put in:

```json
"clipBin": [
  { "id": "…", "asset": "…", "start": "1001/24000s", "end": "5005/24000s" }
]
```

Times are the file's original ones, as a timeline clip's are. A clip of a
media file the project doesn't have refuses the file; an empty stretch or a
repeated one is left out.
