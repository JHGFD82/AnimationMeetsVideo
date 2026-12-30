# Project package format

Status: **steps 1 and 2 implemented**: package layout, `formatVersion` 2,
stable IDs, rational times, deterministic output, media copy on import, undo
and redo, the single-writer `.lock`, unsaved-change tracking, and autosave
into `Backups/`. Step 3 is implemented but for dense reference frames:
`Reference/<asset id>/signature.bin` holds each video's change scores,
`reference.json` and `audio.bin` hold the metadata snapshot and audio
envelope captured at import, and `project.json` holds scene edits (see
[scene-cuts.md](scene-cuts.md)). `thumbs/` holds reference pictures. `beats.bin` holds detected beats (see
[beat-detection.md](beat-detection.md)); the beats the person confirmed
are the person's work, so they are in `project.json`, as an asset's
`beatMap`, written only once it has a section (see
[beat-matching.md](beat-matching.md#saving)). So are the openings and
endings marked, an asset's `credits`: each a `kind` (`opening` or
`ending`), the `sequence` episodes share, `start` and `end` (see
[credits.md](credits.md)), and where a song is sung once corrected, its
`sung` (see [project-music.md](project-music.md#where-the-singing-is)). The render cache is implemented (see [rendering.md](rendering.md)). Not yet implemented: dense reference frames, a list of the package's own
autosaves to restore from (only the newest unsaved one is offered on
opening; copy an older one over `project.json` by hand).
Step 4 is implemented (see [media-replacement.md](media-replacement.md)):
`project.json` stores each asset's alignment offset, earlier file paths, the
file stamp accepted at the last save, and whether its original was forgotten.
Step 5, live reload of `project.json`, is implemented (see
[Live reload](#live-reload)).

Music layers are kept only in Main and shared by every timeline; see
[project-music.md](project-music.md).

## Goals

- Open and hand-editable: text files a person or another tool can read,
  diff, and modify.
- A project is a file plus a folder of assets, in the style of Logic Pro,
  rather than a single locked-in library as in Final Cut Pro.
- Support [media replacement](media-replacement.md) and per-asset
  [scene data](scene-cuts.md) without storing duplicate footage.
- A render cache that lives with the project but is clearly disposable.

## Layout

A project is a folder that macOS treats as a single package:

```
MyProject.amv/
  project.json        the edit: assets, timelines, layers, clips
  view-state.json     where each timeline was left (see "View state")
  Media/              optional: assets copied in by choice
  Scripts/            the project's Python scripts (see python-scripting.md)
  Reference/          per-asset reference data (never auto-deleted)
    <assetID>/
      reference.json      metadata snapshot of the original file
      audio.bin           audio envelope
      signature.bin       per-frame picture change scores
      beats.bin           beat times of the audio (see beat-detection.md)
      original-signature.bin  scores of the original footage (alignment data)
      provenance.json     what the score and beat files were computed from
      thumbs/ ...         pictures of the original at cuts and intervals
  Cache/              disposable, excluded from backup
    Renders/            rendered timeline segments (see rendering.md)
    References/         movies of Matroska files and animated pictures
    ViewerCopies/       ProRes copies of the clips timelines use (see rendering.md)
  Backups/            autosaves
  .lock               single-writer lock (an flock held while the project is open;
                      skipped on volumes that don't support flock)
```

Finder and the open and save panels show the package as one item, not a
folder to browse into. The app sets the folder's package flag whenever it
creates, opens or saves a project, which works even when it runs from
`swift run`. The flag is file metadata that zip, git and some sync
services drop, so a project copied that way shows as a folder until it's
next opened.

The app bundle built by `scripts/build-app.sh` also declares the type
(`com.jhgfd.animationmeetsvideo.project`, extension `.amv`, conforming to
`com.apple.package`) in `Packaging/Info.plist`. With it installed, every
`.amv` folder is a single document whether or not its flag survived, and
double-clicking one, or dropping it on the app's Dock icon, opens it in the
app. The window asks to save unsaved changes first, as Open does.

Media may be copied into `Media/` or referenced from elsewhere. **Copying
into the package is the default**, and it happens at import: the file is
copied first and the copy is what the project imports. The project's
default (`copiesMediaOnImport`) is set by a checkbox in the New Project
dialog and changed later in File > Project Settings… (⌘J). The import
dialog has a "Copy into the project" checkbox that starts at the default
and can be changed for that import. To avoid duplicating
large footage, the copy is an APFS clone (copy-on-write) whenever the source
is on the same volume, which uses no extra disk space until a file changes.
If the source is on a different volume, the app shows the size and warns
before making a real copy. References from `project.json` use paths relative
to the package where possible, so the project can be moved or archived.

### Clones, deleting, and backups

A clone is an ordinary, independent file that shares disk blocks with its
source:

- Finder shows both files at full size, but the volume stores the shared
  data once. Per-file sizes add up to more than the space actually used.
- Deleting either file is safe. The shared blocks are freed only when the
  last file using them is gone, and the other file is unaffected. This also
  means deleting the original after cloning does not free space, because the
  package's copy still uses it.
- Editing one file writes the changed blocks to new space (copy-on-write),
  so the two only start costing extra for the parts that differ.
- Cloning only works within one APFS volume. Copying a package to another
  drive, a non-APFS volume, or a network share makes a full copy, so an
  archived package can be much larger than it looked on the original disk.

**Backup advisory.** Time Machine and most sync or backup tools see each
clone as a separate full-size file and do not preserve the sharing. Copying
media into a package therefore makes backups store that footage again, even
though the local disk does not. This is intended for setups where source
footage is excluded from backup and only becomes backed up once it is used
in a project, but anyone who backs up both the source folder and their
projects will store the footage twice. To avoid that, exclude the source
footage or the packages' `Media/` folders from the backup, or choose
"Reference in Place" when importing.

The package is a macOS package folder (`.amv`) rather than a plain visible
folder: it appears as one file in Finder and "Show Package Contents" gives
the plain folder.

## Creating and opening

Status: **implemented**.

There is always a package to write into. Each project has a window of
its own (`ProjectWindow`, with a `ProjectSession` holding the project, its
history, lock, analysis and file watching), so several can be open at
once, and clips copied in one paste into another (see "Copy, paste and
duplicate" in [timeline.md](timeline.md)). At launch the app
reopens the projects that were open when it quit, the first in the
first window and each other in its own (`ProjectWindows`); the system's
own window restoration is off for the app, so the two don't race. A
window with no project shows a start sheet offering New Project and Open
Project until one exists; while another window has a project, it offers
Close Window in place of Quit, and a window opened for a project that
then fails to open closes by itself once its alert is answered.
Closing the last editor window doesn't quit the app: a new window opens
with the start sheet, as Final Cut Pro goes back to its project
chooser, and so does clicking the Dock icon with no window open; Quit
on the start sheet or ⌘Q quits. New
Project asks where to save before the editor opens and writes the
package and an empty `project.json` right away. New Project, Open Project and Open Recent use the window in front
while its start sheet is up, and a new window otherwise; a project
already open brings its window forward, since the window group keeps one
window per package. Asking again for a project while it opens, as from the
Finder, waits for the same opening.

While a project opens, a loading screen covers its window
(`ProjectLoadingCover`), in place of the start sheet if that was up: the
app's mark, whose playhead moves along it as the media files are read, the
project's name, and what is being done. It stays after the project is in
the editor until the viewer has its first picture (`ProjectOpening`), so
the editor doesn't come up on a black viewer, but for 5 seconds at most,
since the rest of the editor works before a heavy timeline is drawn. Its
words wait a quarter of a second, so a small project opens without them
flashing. A project that can't be opened says why, and the start sheet
comes back. The loading screen hasn't been tried by hand in the running
app yet.

An open project's package can be renamed or moved in the Finder. The
window finds where it went from its `.lock`, which it holds open and
which moves with the package, at the next check for an outside change
(every two seconds) and before every save, autosave and backup, and
follows it as Save As does: the window, its lock, the file watch,
analysis and renders, and the paths of media inside the package, in
the project and its undo history alike. Before, the next save made a
second package where it had been, unlocked, its media paths leading
nowhere (code-review-notes.md, F67). Into a package put in the Trash, or
deleted, nothing is written: a save says why, an automatic one in the
toolbar, and Save As stays open to keep the edits (from the Trash, with
the media still there). An import or a recorded take follows a move
first too, so its file is copied into the package where it is now.

No write into an open package makes the package itself: its folders
are made one level at a time below it (`ProjectStore.makeFolder`), and a
save into the package already open requires it to be there. So a write
in the two seconds or less before a move is noticed (an analysis
result, a render, a viewer copy), or a save the package moves under
between its check and its write, fails rather than make a second
package at the old place; before, such writes made one there, and an
import's file landed in it, outside the project (F123). Analysis results
whose writes failed are kept and written again once the move is
followed; renders are made again in the new place; a viewer copy whose
making failed is tried again once the project's use of its footage
changes, and the viewer, renders and export read the original
meanwhile; a save says why
it failed.

The ten projects opened or saved last (`RecentProjects`, in the app's
defaults) are listed in File > Open Recent, with Clear Menu, and up to six
of those still on disk on the start sheet, each with its folder. A recent
project that has moved or gone is explained and taken off the list. They
also go to the system's recent documents, for the Dock icon's menu.

**Saving after every change** (Settings > Projects, on unless turned
off; `Preferences.savesAutomatically`). Imports, edits and the clip list
live in `project.json`. With this on, as Final Cut Pro does, each edit
is written half a second after it lands (`ProjectHistory.changeLanded`:
a step recorded or merged, the end of a drag, an undo or redo), so a
burst of edits is one write and a drag is saved when it ends. There is
nothing to remember to save, closing a window or quitting saves without
asking, and the title bar shows no edited dot. A save that fails shows
**Not saved** in the header above the viewer (`AutosaveStatus`)
instead of an alert at every edit, the dot comes back, and closing or
quitting then asks.

With it off, `project.json` is written only by Save. Closing a window
asks to Save, Don't Save or Cancel when its project has unsaved changes,
and quitting asks for each such project in turn; cancelling keeps it
open.
Every minute with unsaved changes an autosave goes into `Backups/`. With
saving after every change on it is skipped, since that save writes the
same edits, except while a gesture holds edits back (a motion designer
session lands only when it closes) or after an automatic save failed
(`ProjectSession.autosaveIsNeeded`). When
one can't be written, the header above the viewer says **Not backed
up** until a backup or save succeeds; clicking it explains why, with
Save Now (`AutosaveStatus`, `AutosaveWarning`). When a
project opens and its newest autosave is newer than `project.json` and
differs from it, as after a crash or a quit that skipped saving, the app
offers to restore it. Restoring is an ordinary, undoable edit on top of
the saved version and isn't written until saved. Declining, or choosing
Don't Save, marks the autosaves as seen (their dates are set back to just
before the save's) so they aren't offered again; the files stay.

**Backups outside the project** (Settings > Projects > Backups, on
unless turned off; `ProjectBackups`). While a project changes, every 15
minutes (or 5, 30, 60) a backup of it goes into an `Animation Meets Video
Backups` folder beside the project's package, as After Effects keeps its
auto-saves, in a folder named for the package (`Trailer.amv`'s go in
`Animation Meets Video Backups/Trailer/`); the newest 10 there are kept.
The folder is what identifies a project's backups: two projects can only
share it by having had the same file name in the same folder, as when one
is renamed to a name another used before, and then they prune each
other's. Backups written to the folder of the person's choosing that
earlier versions used stay where they are and still open from File >
Open. A backup is an `.amvbackup` package:

```
Name 2026-10-24 14.30.05.amvbackup/
  project.json   the project, media paths as in its package
  backup.json    the package it was taken of, its name, and when
  Media/         the media copied into the project
  Reference/     what was learned about each original file
  Scripts/       the project's Python scripts
```

so it opens on its own even if the project's package is gone. Media the
project refers to in place isn't copied, and the cache and the package's
own autosaves are left out. Each file is copied from the previous backup
when it is the same file (size and modification date), which on APFS is
a clone taking no space, so only the first backup copies the media for
real. Being on the project's own disk, backups cost nothing but don't
survive that disk failing. A backup's `Media/` is excluded from Time
Machine and other backup tools, which don't keep clones shared and so
would store the footage again with every backup; they already back up
the same files in the project's package. Restoring a backup clears the
mark, so the new project's media is backed up as usual. A backup is written half-way under a
hidden name and renamed when whole, off the main thread through the
`PackageCoordinator`. One that fails shows **Not backed up** in the
header above the viewer and is tried again at the next interval. One
cut off (the app quitting while it copies, which quitting doesn't wait
for, or a crash) leaves its hidden folder, which the next backup of
the project deletes.

Backups beside a project are made only on an APFS disk, or another that
clones files (code-review-notes.md, decision D12). Off APFS, as on most
external drives formatted for Windows or older Macs and on network
shares, every backup would copy the project's media again, with a save
waiting for one under way: on an HFS+ disk image on the internal SSD,
the best case for such a disk, a backup of 1 GB of media took 0.8 to
1.7 s and a save asked for during it 1.7 s (`BackupCostBenchmark`, F73).
There the header shows **Not backed up**, saying why, and the project's
own autosaves in `Backups/` go on.

Opening a backup (double-clicking it, choosing it in File > Open, or
File > Open Backup…, which starts in the front project's folder of
backups beside it, listed by date) never touches the project it came from: it is copied beside that project
as a new one, "Name from backup 2026-10-24 14.30.amv" (with " 2" if
taken), its `backup.json` dropped, its name set to match and a project
ID of its own given, so it is never taken for the original, and opened.
Where that folder is gone, the app asks where to put it.

Because of that, analysis results (change scores, reference data, pictures
and beats) are written into `Reference/` as soon as each is computed, and
pictures are then dropped from memory. They are keyed by asset ID and
recomputable, so writing them ahead of `project.json` is safe; a result
waits for the next save only if writing it fails. Outdated beats are
deleted at once. Forgetting an original still waits for the save so it can
be undone.

Saving writes `project.json` and copies nothing, since imports are already
in place. Save As copies what the old package holds in `Media/`,
`Reference/` and `Scripts/` into the new one; media referenced from elsewhere stays where
it is. Saving as a package that already exists, once the save panel's
replace prompt is confirmed, moves the old package to the Trash first (as
New Project does), so none of its media, backups or render cache end up in
the new one. It is refused if the old package is open in another window or
app, or if the project uses media stored inside it. Nothing at the
destination changes until every question about the save has been answered
(the replace prompt, then whether to copy media that would use disk
space), so cancelling any of them leaves an old package, or the lack of
one, as it was.

**Importing a file again reuses what was made from it.** When an imported
file matches an asset's reference data in `Reference/` by size and
modification date, and no asset in the project uses that ID, the new asset
takes the old ID, so its scores, pictures and beats are loaded instead of
computed again (the analysis loads whatever the package holds for an
asset before analyzing it). Likewise an unused file in `Media/` with the
same size and date is imported instead of making another copy. Copies keep
the original's modification date, so a copy and its original match.

An asset imported and then removed without saving leaves its copy in
`Media/` and its folder in `Reference/`. They are kept: an autosave in
`Backups/` may still list the asset, and the app never deletes reference
data on its own (see Retention).

## project.json

JSON was chosen over XML and YAML:

- It is already handled by `Codable` and is easy to edit by hand.
- YAML's implicit typing and indentation rules cause subtle errors in
  hand-edited files, and it is not part of Foundation.
- The reliability of Final Cut's XML comes from its strict schema and exact
  rational time, not from XML itself. We get the same with a published JSON
  Schema and rational time values.

Requirements for the file:

- **`formatVersion`** field. It is 2 today. Old versions aren't migrated,
  on purpose: the layer-transform and effects redesign changed what a
  layer is, and a one-way conversion wasn't worth carrying. They are
  refused with a message ("This project uses format version 1, which
  this version of the app can't open"), and loading rejects anything it doesn't
  recognize, naming it and where it is (see
  [effects.md](effects.md#loading-is-strict)).
- **Stable IDs** for every asset, timeline, layer and clip, written to the
  file, and references between them are by ID. Scenes aren't saved: a
  scene is known by its start time (see [scene-cuts.md](scene-cuts.md)).
- **Deterministic output**: sorted keys and fixed formatting so that two saves
  of the same project are byte-identical and diffs show only real changes.
- **Rational times** such as `"1001/24000s"`, never floating-point seconds.
  Saving fails rather than write an invalid, indefinite or infinite time.
- **Defaults are left out**, so untouched data adds nothing to a diff. For
  example a clip's `effects`, `anchorPoint` and `volume` (see
  [effects.md](effects.md#saving) and [audio.md](audio.md)) are written
  only once they aren't empty, (0, 0) or 0 dB, and a Sound or Music layer's
  `volume` likewise.
  A timeline's `sections` are written only once it has one (a section's
  `followsMusic` only as `true`, and its `music` while it is tied to a
  song), and so are its
  `guides` (an ID, `axis` `vertical` or `horizontal`, and `position` in
  pixels from the left or top). Likewise a
  clip's `streams` (`"video"` or `"audio"`) is written only once
  a video's sound has been detached, `soundMuted` (`true`) only while a
  clip's sound is muted, and `transitionIn` / `transitionOut`
  (`{"kind": "crossDissolve", "duration": "1s"}`) only when the clip has
  one. A piece of a clip of shapes or text cut in two has `splitFrom`,
  the ID of the whole, which may be gone since. Older versions wrote
  `copyOf` there, for copies too; it is still read, and only pieces that
  meet where they were cut are taken for pieces. A looped clip's `loop` (`{"start": "0s", "length": "10/24s"}`) is
  the part of its source it repeats, in source time, which its trims run
  on past; it is absent for any other clip, and a length of zero is read
  as none (see [clip-loop.md](clip-loop.md#saving-and-scripts)). A version
  from before the Loop tool refuses a project that has one, as it does any
  key it doesn't know. A transition's
  `curve` is written only when it isn't linear, as its points:
  `{"time": 0.4, "value": 0.2, "in": [-0.1, 0], "out": [0.2, 0]}`, with
  handles as offsets and absent for a corner. A way in joining two clips
  also has `lead`, the part played before the cut, when it isn't zero. A curve that doesn't run from
  (0, 0) to (1, 1) in increasing time loads as linear. The project's
  `copiesMediaOnImport` is written only as `false`, once imports are set to
  be referenced in place instead of copied into `Media/`, its
  `makesViewerCopies` is no longer written, and is ignored when read
  (copies are always made; see [rendering.md](rendering.md#prores-clip-copies-implemented)), and its
  `canvasMargin` only when it isn't 0.5. A cross zoom also has `zoomMotion`
  (`"inAndOut"`, `"forward"` or `"back"`), and `fringing` and `bulge` from
  0 to 1, and any transition the numbers set to something else than their
  default in `settings`, by name (`{"seed": 42}`); see
  [transitions.md](transitions.md#settings). A transition's `audioCrossfade`
  (`"sCurve"`, `"equalPower"` or `"linear"`) is written only when it
  chooses its own, and the project's `jointAudioCrossfade` only when it
  isn't `"sCurve"`. The project's `beatFrameThreshold` (0 to 1, which
  frame a beat goes on; see [timeline.md](timeline.md#snapping)) is
  written only when it isn't 0.8. The project's `clipBin`, the clips put by
  for later (`id`, `asset`, `start`, `end`; see
  [clip-bin.md](clip-bin.md#saved)), is written only when there are any. A clip's and a section's `color` (`"#RRGGBB"`,
  uppercase) is written only once the person has given it one (see
  [bar-colors.md](bar-colors.md#saving)).
- Written atomically so a crash cannot leave a half-written file.

## View state

`view-state.json` holds where the project's window was left: the timeline
open, and for each timeline shown, its playhead (an exact rational, as in
`project.json`), its zoom and sideways scroll, how far down each area of
layers was scrolled, the clip (or transition) selected, which the
inspector and effects panel show, and its loop region (`loop`: `start`
and `end` as exact rationals, `on`, and `color` when it has one; see
[loop-region.md](loop-region.md), "Saving"). Opening the project opens
that timeline and puts each back as it was (see
[timeline.md](timeline.md), "Each timeline keeps its place"). A file
without `loop`, written before there were loop regions, reads as none,
and a damaged one is dropped on its own.

It also holds what the browser remembers (`browser`, left out when there
is nothing): the range last picked of each clip and of each timeline's
filmstrip, in seconds into it, and the timelines whose nested timelines
the Timelines tab's tree hides (see [browser.md](browser.md),
"Selecting" and "Tabs"). A clip is keyed by its asset's ID, with `#` and
the scene's ID after it for a scene. A file without it, written before
the browser remembered anything, reads as remembering nothing.

It is kept apart from `project.json` so that moving around is never an
edit: it adds no undo step, doesn't make the project unsaved, isn't in
backups, and doesn't trigger the outside-change check (which watches only
`project.json`). The project's session writes it (`TimelineViewMemory`,
`ViewStateFile`) when a timeline is switched, when the project is saved
(to the new package on Save As) or autosaved, when the window closes and
when the app quits, and only when it changed. A second window on one
timeline keeps its own place and doesn't write it.

It is only where things were left, so a missing or damaged file, or one
of another `formatVersion`, opens the project as if it had none. The
package's `.gitignore` leaves it out: the one a new package gets lists
it, and one written before it was kept has it added the next time the
view state is written or the project saved (`ProjectStore.ignore`),
after the lines already there. A package without a `.gitignore` is left
without one. Times past a timeline shortened since
are held back to its end, and a selection of a clip no longer there is
dropped. What the browser remembers of media taken out of the project or
timelines deleted isn't written; ranges are held to their clips'
lengths now, and a damaged one is left out.

## Retention

| Folder | May the app delete it? |
| --- | --- |
| `Reference/` | No, only through an explicit "forget original" action, applied at the next save. It may be the only record of a replaced file, so Save As copies each asset's folder into the new package. |
| `Cache/` | Yes. `Renders/` has a size cap and evicts oldest-first; its entries are keyed by a hash of the exact content they render, so any upstream edit invalidates them. `References/` holds one movie per Matroska file (an index) and per animated picture (its frames, up to 2 GB), named by a hash of the file's path, size and date; opening the project deletes those no asset uses, and remakes any missing. `ViewerCopies/` holds the ProRes copies of clips, listed in its `index.json`; those no clip uses, or of a file replaced since, are deleted. Every timeline path, export included, reads them; deleted ones are made again in the background, and before the next export. |
| `Backups/` | Yes, by count: each autosave deletes all but the newest 20. |
| `Scripts/` | No: it is the person's work, like `project.json`. The app writes to it only for New Script… (through `PackageCoordinator`), and Save As and backups copy it whole. |

`Cache/` is marked excluded from backup and sync, and should be kept out of
version control. Settings to move the cache elsewhere come later.

The exception inside `Reference/` is `signature.bin` and `beats.bin`: they
describe the file the asset uses now, not the original, so they are retired
(deleted, or marked invalidated in `provenance.json`) when that file changes
or the person asks to detect again. See [scene-cuts.md](scene-cuts.md).

## Writing to the package

Every change to a package, whether a save, Save As, an analysis result, the
retirement of one, an autosave or a copy into `Media/`, goes through
`PackageCoordinator`, which runs them one at a time per package in the order
they were asked. Atomic writes keep each file whole but don't order writes
against each other: without the queue a deletion could finish before an
older write of the same file and let it come back, and Save As could copy
`Reference/` while a result was half-way in. An operation on two packages
(Save As) waits on both. Reading saved analysis results goes through the same queue, away from the
main actor, and is an explicit phase: `AssetAnalysis` decides what an asset
still needs only after its saved results have been read and checked, so what
the package already holds is never analyzed twice, and a read can't see a
result whose retirement was already asked for. A read that fails is not
taken to mean the package holds nothing: the asset is not analyzed over what
may be there, but read again after a wait of 1, 2 and 4 seconds for the
first three failures, then only when asked; changes to the project don't
read it again sooner. The browser shows "Couldn't
read saved results" for it, with a Retry Reading Results command. The scorer, reference
capture, picture capture and beat detector do their decoding and arithmetic
on background tasks or the sample-reading queue, not on the main actor.
Replacing an existing package (moving it to the Trash) and marking
backups as seen go through the queue too. Operations name their packages in
a fixed (sorted) order when they are queued, so two Save As operations in
opposite directions can't wait on each other.

## Live reload

Status: **implemented** for `project.json`. (Changes to the media files
themselves are covered in [media-replacement.md](media-replacement.md).)

The project file may be edited outside the app, and the app picks up the
change:

- The app checks the file every two seconds and whenever it becomes active,
  rather than using `NSFilePresenter`, so that a file replaced by renaming
  over it is noticed too. It remembers the size, date and hash of what it
  last read or wrote, so its own saves never trigger a reload and touching
  the file without changing it is ignored.
- If the file changed and there are no unsaved edits, the file's version
  replaces the project. Selection is kept when its clip still exists and
  cleared otherwise; the playhead is left where it is.
- If there are unsaved edits, ask which version to keep. Keeping the
  person's version leaves the next save to overwrite the file.
- The switch is an ordinary edit, so undo brings back the previous version.
  Because the file's version counts as saved, the restored version shows as
  unsaved.
- Nothing is reloaded while a save or another reload is running or while the
  replace-media dialog is open. An export already running keeps rendering the
  project as it was when it started.
- A save looks first: it waits for a reload under way and takes a change
  not yet noticed (asking as above), since saving half a second after an
  edit comes before the two-second check. A change it can't take (a file it
  can't read, or one waiting for clips the Motion Designer holds) is never
  written over by a save the app makes on its own, which shows as not
  saved; Save asks before writing over it.
- If the new file does not parse, keep the in-memory project. It is read
  again at the next check, as it may have been caught halfway through being
  written, and only if it still doesn't parse is the error shown, once. It
  isn't written over without asking (above).
- Media the new file lists that can't be opened stays in the project,
  offline, as when opening a project (see "Offline media" below).

### Offline media

A file that can't be opened when a project is opened or reloaded, as when
a drive isn't plugged in, doesn't take its asset or clips with it: dropping
them would lose them for good at the next save. Each asset in
`project.json` records what its file was (`kind`, `duration`,
`frameRate`, `codec`, `colorSpace`, `hasAudio`), and an asset whose file
is gone is rebuilt from those (`ProjectStore.offlineClip`). Files saved
before these fields existed fall back to the original's reference data,
unless the asset has since been replaced, and then to how its clips use
it; the length always covers its clips, so their trims stay valid.

While a file is offline:

- The browser says **File missing**, and opening warns once with the
  names. The file check keeps watching for it.
- The viewer plays its clips as gaps and says which files are offline, so
  the rest of the timeline can still be watched. An effect whose input is
  offline draws as if it had none.
- Export and background renders stop with the file's name instead of
  writing a gap, an offline input's too. So does an export whose file goes
  while it runs.
- Analysis waits for it rather than recording a failure.
- Saving writes the asset and its clips back unchanged.

When the file is back, the viewer rebuilds and analysis resumes on their
own. A Matroska file's reference movie is made first; until it can be, as
while the file is still being copied, the file counts as offline.

A diff engine is not needed for this. Stable IDs and deterministic output
make a structural comparison cheap. A visual diff is only useful later for a
"compare versions" screen when both sides have changes.

## Build order

Foundation first, because the other features depend on it:

1. Persist stable IDs in the model and the file, add `formatVersion`, and
   write the package layout. **Done.**
2. Undo and redo, single-writer lock, and autosave, and define how reloads
   interact with undo. **Done.**
3. Scene detection and the browser ([scene-cuts.md](scene-cuts.md)),
   including the reference data capture. **Done** but for dense reference
   frames near used ranges: detection, saved scores and edits, the
   browser, and reference capture (metadata snapshot, audio envelope,
   thumbnails at cuts and intervals).
4. Media replacement and the sync dialog
   ([media-replacement.md](media-replacement.md)). **Done**: the
   comparison, alignment suggestion, dialog, folder replacement, offset at
   playback and export, and forget original.
5. Live reload. **Done** for `project.json`.
