# Openings and endings

Status: **built and tested (finding them on real episodes too); seen in
snapshots, not yet tried on screen.** Built in `Model/ClipCredits.swift`
(the marks and the sequences they make up), `UI/Browser/CreditsBlocks.swift`
(where the Clips tab lists them), `UI/Browser/CreditsMenu.swift`,
`Analysis/CreditsMatcher.swift` and `Analysis/CreditsSearch.swift` (finding
them in other episodes) and `UI/Browser/CreditsFinderSheet.swift`.

Most episodes of a series repeat the same opening and ending credits.
Listed in every episode they are the same footage many times over, and
an edit ends up taking it from whichever episode was at hand. Marked, a
sequence is listed **once**, as **OP** or **ED**, and left out of every
episode's own scenes.

## Marking

1. Pick the credits in an episode: J, K and L play through it, I sets
   the first frame and O the last, the one before the frame on screen
   (see [browser.md](browser.md), "Selecting"). Scenes selected next to
   each other do as well.
2. **Mark as Opening** or **Mark as Ending**, in the clip's menu.
3. Confirm the episodes it was found in (see
   [Finding it in the other episodes](#finding-it-in-the-other-episodes)).

For one it wasn't found in, pick its credits there and choose **Mark as
Opening > Same as OP · S01**. The submenu offers the sequences of the
episode's own season first, then, past a line, those of other seasons.
**New Opening** there begins another sequence, as when the opening
changes partway through a season. For a sequence the episode already has
elsewhere the item reads **Move OP · S01 Here**: a file has a sequence once,
so its mark moves.

A mark is kept on the file (`MediaClip.credits`) as a stretch of its
original time and the sequence it shows, so finding, splitting or
merging scenes leaves it where it was. A file has a sequence once:
marking it again moves it, and a mark over another takes its place.
Marks are saved with the project (an asset's `credits`), and marking and
removing are undone as any edit. Clips already on a timeline are left as
they are.

Only videos can be marked. A sequence belongs to one series (see
[file-info.md](file-info.md)); files in no series count as one together.

## Where they are listed

- The scenes under OP or ED are those of the **first episode that has
  it**, whichever was marked first, and the far end of the heading says
  which. Taking that episode out of the project, or its mark off, gives
  the sequence to the next one.
- A series' openings are together under an **Openings** heading over its
  seasons, and its endings under **Endings** after them, at the seasons'
  own level (`GroupHeading.Level.credits`), so they are never in with a
  season's episodes. Those of several seasons come first, then the rest
  by the episode they start with. Both headings close as a season's does,
  and are marked with a note and in secondary ink, so neither reads as
  one more season. In files of no series, which have no such headings, an
  opening goes before the first file that has it and an ending after the
  last.
- The heading says which episodes have it ("OP · E01–E12"). Where the
  series has several seasons each run of episodes says its season, and a
  whole season is said by its number: "S01", "S01, S03 E11",
  "S01 E01–E06, E08", "S01–S02".
- They are numbered only where there are several of a kind in the same
  place: in one season ("ED 1", "ED 2"), or among those of the whole
  series. Otherwise the episodes the heading names tell them apart, in
  the list and in the menus that offer them.
- A mark that starts or ends inside a scene parts it there in the list.
  The scene itself isn't cut. An end within three frames of a cut counts
  as on it (`MediaClip.onCuts`), so no stray frames are listed as a scene.

The tab finds the first and last in the order it is sorted by; the
footage is from the earliest episode in any order.

OP and ED fold like a video's scenes, and a click on one selects all of
it. Playing one stops at its end. Everything else (dragging, ranges,
keywords, the filter) works as on any scene, and a filter that hides the
episodes still lists an opening it matches.

## Correcting what is in it

- **Not Part of OP**, in the menu of a scene listed under one (or of
  several next to each other), takes that stretch out of the credits in
  **every** episode that has them, as one edit. Left in the others it
  would be hidden there and listed nowhere. The scene is then listed with
  its episode's own. Taken from the middle, it leaves the credits in two
  parts: marks with the same `sequence` in one file.
- **Add to OP · S01** is offered at the top of the menu of scenes that
  run up to or on from an opening in their own video, by itself rather
  than under Mark as Opening, as what is most likely meant. The other
  episodes get it where they have a cut just as far from theirs. When
  nothing else of that kind is left to offer, Mark as Opening reads
  **Mark as New Opening**. VoiceOver has the same Add to actions.

## Seeing and undoing it in an episode

An episode whose credits are listed elsewhere says so under its name
("OP, ED hidden"). In its menu:

- **Show Opening and Ending Here** lists them among its scenes again,
  until it is chosen again or the tab closes;
- **Remove OP Mark at 1:30** takes the mark off this file alone.

**Remove Opening Mark from 12 Files**, in the OP heading's menu, takes it
off all of them. Show in Clips Browser, for a timeline clip of a hidden
opening, shows that episode's again to select it.

A video listed whole, its scenes not found, stays whole: there are no
scenes to leave out. It can still be the one an opening is listed from.

## Finding it in the other episodes

Marking a **new** opening or ending looks for it in the other videos of
the series. When any has it, a sheet (`CreditsFinderSheet`) lists them,
each with its length, where it is, and its first and last frame under
those of the one marked. More than three files without it are only
counted, opening to which ("S01 E06, E08; S02 E02–E05"). **Mark** marks
the ones ticked as one edit. Nothing is marked, or hidden, before that.
When none has it, nothing is said. **Find in Other Episodes…** in the OP
or ED heading's menu looks again, for episodes imported or analyzed
since.

Rows select as in the Clips tab: clicks with Shift and Command, and the
arrow keys. A checkbox clicked on a selected row, or
Space, ticks or unticks all that are selected; **Tick All** and **Untick
All** do it for the whole list.

Ends are put on the nearest cut within three frames. When most of the
episodes also have the same frames just outside the mark, up to a cut
within a second, the mark is **widened** to take them in, in the episode
it was made in too (`CreditsMatcher.widen`): begun at the second of two
quick cuts, it would leave what is between them in every episode.

It reads no media: it compares what importing already worked out about
each file (`CreditsMatcher`), how much the picture changes at every frame
(the scores scenes are found with) and the loudness envelope.

- **Pictures decide.** The same footage changes alike from frame to
  frame whatever is heard over it, so another mix or a dub is still
  found, and the marks land on the same frames.
- **Every four seconds are compared by themselves.** One part that
  differs is another cut of the credits, so it is listed with where it
  first differs, and not ticked.
- **Sound finds what pictures can't**, such as an ending over a still,
  and is never ticked: the person compares the frames. The same song
  over pictures that do differ, as when the last episode plays its
  ending over a scene, is listed as that.
- A stretch under 12 seconds isn't looked for. A file marked there as
  another opening or ending is left as it is, and one not analyzed yet
  is named so it can be looked in later. Files whose scenes aren't
  detected have only their sound to go by.

### What was measured

`CreditsMatchBenchmark` on the 39 episodes of one cartoon's four
seasons, whose opening comes after a scene of 2 to 160 seconds:

- One 33-second opening marked in one episode was found in 24 others
  and ticked, though its sound differs in most of them (two mixes: by
  sound alone, the other mix reached 0.5 of 1). In the 15 of those whose
  frames were compared with the marked ones, the mark was on the exact
  frame.
- The first episode, which has an earlier cut of it under the same
  music, was listed as other pictures and not ticked.
- A 17-second version was found in its own 7 others, and said of the
  long one, which starts the same, that it differs 12 seconds in.
- The five episodes with neither open some other way.
- Of 908 stretches of 12 to 90 seconds taken at random and looked for in
  another episode, none was listed. Some correlate as a whole at 0.88 by
  chance, where a cut or two fall together, but not in their pieces.
  Shorter ones do, hence the 12 seconds.

It hasn't been tried on anime, whose openings are longer (90 seconds,
which makes chance matches rarer) but may have text or shots that change
by episode: those are listed as differing in part.
