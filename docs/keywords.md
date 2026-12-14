# Keywords

Status: **built and tested; seen in snapshots, not yet tried on screen.**
Built in `Model/ClipKeywords.swift` (the model), `UI/Browser/KeywordFilter.swift`
(filtering and what an edit acts on), `KeywordFilterBar`, `KeywordShelf`
(the keyword list), `KeywordDrag`, `KeywordEditor`, `KeywordMenu` and
`KeywordChip` in `UI/Browser/`, and `UI/Design/KeywordColors.swift`. Decisions the request didn't settle are
under [Decisions made here](#decisions-made-here).

Keywords tag clips in the browser's Clips tab so they can be found again:
a whole file, one of its scenes, or a range picked in a filmstrip, one at
a time or a selection at once. Keywords can also be made ahead, on no
clip, in the **keyword list**, and dragged from there onto clips. The tab
can be filtered to the clips with some keywords, searched, and sorted by
keyword.

## The project's keywords

The project keeps a list of its keywords (`EditingProject.keywordList`),
those on no clip included. A keyword joins it when it is made in the
keyword list or first put on a clip, and stays, whether or not any clip
has it, until it is **deleted**: taking it off every clip leaves it in
the list with a count of 0. Deleting a keyword takes it off every clip
too. Projects saved before the list was kept read it from their clips.

## What a keyword is on

A keyword belongs to an **asset** (`MediaClip.keywords`) and covers either
all of it or **stretches of its original time**, the time the browser's
scenes and ranges are measured in. Putting one on:

- a clip listed whole (a still, a sound, a video whose scenes aren't
  found) puts it on all of the asset;
- a **scene** puts it on the scene's stretch;
- a **range** picked in a filmstrip puts it on that range.

Because keywords are kept as time and not by scene, they outlast the
scenes: merging two scenes, splitting one, or finding scenes again
leaves every keyword where it was, and each scene shows the keywords on
any of it.

Stretches of one keyword join where they overlap or touch, and a keyword
that comes to cover the whole asset (within half a frame of each end)
is kept as on all of it. Taking a keyword off part of where it is leaves
the rest: "crowd" on a whole 20-second clip, taken off seconds 5 to 10,
is on 0–5 and 10–20. A clip has a keyword when the keyword is on more
than half a frame of it; a sliver less than that is never put on.

Names are tidied (spaces trimmed and runs of them made one, at most 60
characters) and compared without case or accents: "Beach" and "beach"
are one keyword, spelled as it was first typed in the project.
Timelines take no keywords.

Keywords are edits like any other: undoable, named in Edit > Undo
("New Keyword “drone”", "Delete Keyword “drone”", "Rename Keyword “drone”
to “aerial”", "Edit Keywords of Skate.mov", "Edit Keywords of 3 Clips"),
and saved in `project.json` (see [Saved](#saved)).

## The keyword list

The **tag button** at the right of the filter bar opens the keyword list
under it, between the bar and the clips, and closes it again; whether it
is open is remembered between launches. It is a panel in the browser
rather than a floating window, so it stays put beside the clips it is
dragged onto and can't be lost behind the window.

```
Keywords                                  +
▮ drone                              0    ⊖
▮ jump                               1    ⊖
▮ park                               3    ⊖
  No keywords                        4
Click a keyword to show only its clips. Drag it onto a clip to tag the
clip, or the range picked in it.
```

- **+** opens a field: type a keyword and press Return to make it, on no
  clip; several between commas make several, as one edit. Escape, or
  leaving the field empty, puts it away.
- **Each keyword** is its tag and how many clips listed have it. A
  **click** shows only the clips with it, as a filter (see
  [Filtering](#filtering)); a click again stops. Over the tag the
  pointer is an open hand.
- **Dragging** a keyword onto a clip's filmstrip puts it on what the
  clip's menu would act on: the **range picked** in that clip if it has
  one; else, when the clip is one of **several selected**, on **all of
  them** (a video selected whole with its scenes); else on **all of the
  clip** (a scene's stretch, for a scene). Dropped on a clip outside the
  selection, it goes on that clip alone. While the keyword is over a
  clip, every strip it would go on is outlined in the accent color. The drag carries the
  app's own pasteboard type (`KeywordDrag`), which only the strips take,
  so a keyword can't be dropped as text into a field, or onto the
  browser, which imports files dropped on it.
- **⊖** deletes the keyword: out of the list and off every clip,
  undoably.
- Each keyword's menu, and its VoiceOver actions: **Show Only Its
  Clips**, **Add to Selected Clips** (the keyboard path for dragging:
  it goes on what is picked, as the Keywords menu does), **Rename
  Keyword…** (every clip's keyword takes the new name; a name already
  used joins the two), **Remove from All Clips** (it stays in the list)
  and **Delete Keyword**.
- **No keywords**, there while some clip has none, shows only those.
- Past about seven rows the list scrolls. With no keywords yet it says
  to add one with + and drag it onto clips.

## Putting keywords on

Besides dragging from the keyword list, keywords go on what is picked.
What an edit acts on is the same everywhere: the range picked, else every
clip selected (a whole asset taking its scenes with it), as Add to
Timeline is (`ClipsTabModel.keywordTargets`).

- **Keywords ▸** in every clip's menu, and in a video's heading for the
  whole video: each keyword in the project, checked when everything the
  menu acts on has it. Choosing one puts it on or takes it off all of
  them; one on only some reads "(on some)", and choosing it puts it on
  the rest. Then **Edit Keywords…** and, when any is on them, **Remove
  All Keywords**.
- **The keyword editor**, a popover under the search field, from
  **Edit Keywords…**, or **⌘K** with the browser holding the
  keyboard. Its title says what it edits ("Keywords for Scene 3 of
  Skate.mov", "for 3 clips", "for part of Skate.mov"). Type a keyword
  and press Return; several go on at once between commas, as one edit.
  Under the field, **On these clips** lists the keywords on them, a
  dashed outline for one on only some (a click puts it on the rest), and
  a cross to take one off. **Others in this project** lists the rest,
  narrowed to what is being typed; a click puts one on. With nothing
  picked ⌘K says to select something first.

## Seeing them

- **After a clip's name**, on its line, and after a video's name on its
  heading for every keyword anywhere in it: a dot in each keyword's
  color (`KeywordDots`), its name in the dot's tooltip and read by
  VoiceOver.
- **Threads on the filmstrips**: each keyword is a 3-point line in its
  color across the top of the strip, under just the stretch it covers,
  one under another for up to three keywords (the name line lists them
  all). So a range tagged inside a long clip shows where it is.
- **Colors** are the keyword's own, worked out from its name
  (`Design.keywordColor`): the same in every window and launch, and the
  same in the filter bar, the editor and the threads. Six hues from the
  bar color presets, leaving out the red of the used line and the blue of
  the selection. Colors repeat once there are more than six keywords;
  a dot's tooltip, the editor and VoiceOver say which is which, so color
  is never all there is.

## Filtering

The **filter bar** over the Clips tab holds:

- a **search field** ("Name or keyword") matching clip names, "Scene 3",
  and keyword names, as the Finder's search does (no case, part of a
  word);
- the tag button for the keyword list, lit while it is open;
- while keywords are picked in the list, their tags, each with a cross
  to drop it (so what is filtered shows with the list shut). Picking
  more than one shows clips with **all** of them; a switch under the
  tags changes that to **any**. **No keywords** shows only clips with
  none, and drops the keywords picked;
- while filtering, "4 of 18 clips shown" and **Show All**.

What is filtered out is gone from the list as a hidden scene is: the
arrow keys and Select All pass over it, and it drops out of the
selection. A video with some scenes shown keeps its heading, which VoiceOver
reads as "2 of 12 scenes". Remove from Project still reads the video's whole
list of scenes, so picking every scene shown of a filtered video
doesn't remove the video. **Show in Clips Browser** for a clip the
filter hides clears the filter to show it. With nothing let through the
list says so, with Show All.

The filter lasts while the window is open, across switching browser
tabs (`BrowserPanel` keeps it), and isn't saved with the project.

## Sorting

**Keywords** in the view options' **Sort by**: clips with keywords first,
by their first keyword in name order and then by name; those with none
after, by name. A video's scenes stay in source order under it.

## Saved

The project's keywords, those on no clip included, are a top-level
`keywords` list of names, sorted, left out while there are none:

```json
"keywords": ["drone", "jump", "Night"]
```

Each asset in `project.json` may have `keywords` too, where they are on
it, in name order, left out when it has none:

```json
"keywords": [
  { "name": "jump", "ranges": [{ "start": "1001/24000s", "end": "5005/24000s" }] },
  { "name": "Night" }
]
```

No `ranges` means the whole asset. The format version stays 2: older
builds refuse the unknown field rather than drop it. Loading tidies each
keyword as if typed, so a hand-edited name or a backwards span is left
out rather than refusing the project.

## VoiceOver and keyboard

- A clip reads its keywords after its name and duration ("Scene 2 of
  Skate.mov, 2:00, keywords jump, park"), and has an **Edit Keywords**
  action, as a video's heading does.
- The keyword list's rows read their name and count, and whether only
  their clips are shown; pressing one filters, and their menu's commands
  are actions too, **Add to Selected Clips** standing for dragging. The
  tag button reads "Keywords", on or off, and + "New Keyword". The editor's chips read "Add drone", "Remove
  jump", and "jump, on some of these clips".
- ⌘K is the keyboard path to the editor, whose field takes the keyboard
  as it opens.

## Decisions made here

- **In the browser, not on timeline clips.** Keywords say what footage
  is, to find it again, so they live with the media; a timeline clip
  playing tagged footage doesn't show them.
- **Keyword ranges, as Final Cut Pro has them**, rather than a list of
  tags per asset and per scene, so tagging a range works and scenes found
  again keep their keywords.
- **A clip is shown when it has any of a keyword**, not all of it: a
  two-second range tagged inside a ten-minute clip shows the clip, with
  its thread saying where.
- **The keyword list is a panel in the browser**, not a floating HUD:
  a HUD would cover the clips it is dragged onto, and could be left
  behind another window.
- **A dropped keyword goes on what the clip's menu acts on**: the range
  picked in it, else the whole selection when the clip is in it, else
  the clip. Dropping on a clip outside the selection tags only that
  clip, so a stray drop doesn't tag everything selected.
- **⌘K**, as Final Cut Pro's Keyword Editor. Final Cut's Control-1 to 9
  shortcuts for the first nine keywords aren't here yet.

## Not done yet

- Keywords aren't reachable from Python scripting (`ProjectBridge`).
- Keyword collections in a sidebar, and saved filters ("smart
  collections"), aren't planned.
