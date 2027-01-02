# Time Machine and versions

Status: **planned, nothing built** in the app. A trial of the system's
browser, apart from the app, has answered most of [step 0](#step-0-try-it):
the browser works the way this plan needs. Whether it shows copies from the
backup disk is still open, and needs a Mac with one.

File > Revert To > Browse All Versions…, as in Pages and Keynote: the
project as it is on the left, its past versions receding on the right, the
system's own timeline of dates beside them. From there:

- **look** at any timeline of any past version, scrub it and select in it;
- **copy** clips, or a whole timeline, from the past and **paste** into the
  project as it is now;
- **Restore** the whole project to that version, as one step that undoes;
- **Restore a Copy** (Option), a new project beside this one.

## Two stores, one window

What people call Time Machine in Pages is two things:

| | Versions | Time Machine |
| --- | --- | --- |
| Where | A hidden store on the project's own disk | The backup disk, and local snapshots |
| Made by | The app, at moments it chooses (`NSFileVersion`) | The system |
| Without a backup disk | Works | Nothing but local snapshots |
| If the disk fails | Gone | Still there |
| Shown by | The version browser (`NSDocument.browseVersions`) | Time Machine in the Finder; in the version browser too, **to be confirmed** |

Sources disagree on that last cell. One says local snapshots are included in
the version browser, others that versions have nothing to do with Time
Machine, and Apple's pages don't say. It is question 1 of step 0, with
what to do for either answer.

Time Machine already backs projects up: `Media/`, `Reference/`, `Scripts/`
and `project.json`, leaving out `Cache/`. This plan doesn't change that.

## What stands in the way

The browser can't be opened for just any file. It belongs to `NSDocument`,
and this app isn't built on it: `ProjectSession` does its own saving,
locking, live reload and following of moved packages, in SwiftUI windows.

| Way | Verdict |
| --- | --- |
| SwiftUI's `DocumentGroup` and `Document` | No. SwiftUI would do the writing, its pages say nothing of versions, and an app using it is [reported to hang for good](https://developer.apple.com/forums/thread/845923) on macOS 27.0 when another process changes the open file, which our live reload exists to allow. |
| Rebuild projects on `NSDocument` | No. It replaces saving, closing, autosave and window handling, where most of the data-safety findings were fixed (F67, F68, F123, F217, F221), to gain one window. |
| A browser of our own that looks like it | Only if step 0 fails. It wouldn't be the standard interface. |
| **A small `NSDocument` that exists only while browsing** | **Yes.** The session goes on owning the project and every write. |

## Design

### The document is `project.json`, not the package

The browsing document's file is the package's `project.json`. This is what
makes the rest cheap:

- A version is one JSON file. With the whole package as the document, each
  version would take in `Media/` and `Cache/`, many gigabytes, and Apple's
  pages don't say how versions treat packages.
- The app can already open one against the live package:
  `ProjectStore.load(from: package, projectFile: version)`, as restoring an
  autosave does. Paths in it lead to the package's media, which the app
  doesn't delete when a clip is taken out of the project.
- Time Machine's copies of `project.json` are found at the same path.

So a version holds all of the edit: timelines, clips, effects, keyframes,
music, markers, keywords, credits, the clip bin and project settings. It
doesn't hold `Scripts/`, the media files, analysis or where the windows
were left. Restoring leaves those as they are now.

### When versions are kept

`project.json` is written half a second after every edit, so each save can't
be a version. New: `Project/ProjectVersions.swift`, which adds one
(`NSFileVersion.addOfItem`, inside a coordinated write, in the package's
`PackageCoordinator` turn) when the file differs from the last version, and

- the project was just **opened**, before its first edit;
- **Save** (⌘S) is chosen, which gives ⌘S a purpose while saving after
  every change is on;
- an **hour** of editing has passed since the last;
- something big is about to happen: a restore, a script's run, Replace
  Media, a reload of a file changed outside the app.

A version that can't be made never holds up or fails a save. On a disk with
no version store none is kept, and the menu item says so.

Kept: all from the last day, one a day for a month, one a week before that.
The app thins its own (`NSFileVersion.remove`) rather than counting on the
system, whose rules aren't documented.

The `.amvbackup` backups beside the project stay. They bring back a package
that was deleted, with its media; versions can't. Versions don't follow a
project to another disk, nor Save As.

### The windows

`App/VersionBrowsing.swift` makes a `ProjectVersionDocument` for the session,
opens its window exactly over the editor's, and calls `browseVersions`. When
the browser closes, so do that window and the document. AppKit makes one
more document for each past version it shows.

The editor's own window isn't handed over. SwiftUI owns it and its delegate,
which `WindowCloseGuard` and `SharedUndoWindow` already sit in front of, and
tried in the trial, the browser never opened in such a window. A
second window on one session is proven by `TimelineWindow`.

Both sides show the same compact view, `UI/Versions/VersionView.swift`, since
the editor needs 1,100 points of width and the browser puts two windows side
by side:

- a header with the timeline's name as a menu of all of that version's
  timelines, and **Copy Timeline**;
- the picture at the playhead, from `TimelinePreview`, which the browser
  panel already uses to draw and skim a timeline without a full player;
- the timeline itself: `TimelineView`, with a `TimelineHost` that carries
  out scrubbing, selecting and opening nested timelines and refuses the
  rest. The left side's host also pastes, deletes and undoes, writing to
  the live project. Everything else waits for Done.

Both sides open on the timeline and playhead the editor was showing, when
the version has it.

Three rules for past versions:

- **They are not sessions.** No `ProjectSession`, lock, analysis, renderer or
  entry in `ProjectWindows`, which would take them for open projects.
- **They open no media files.** `load` takes an `importMedia` closure; given
  one that returns the live project's `MediaClip` for a file unchanged since,
  only media the project no longer has is read from disk.
- **Only the front one draws.** The others show their last picture. An open
  timeline costs about two threads a sound clip (F223), so a stack of them
  must not each hold a player.

### Restore

AppKit puts the version in `project.json`'s place itself, and only then asks
the document to revert, naming `project.json` and not the version (step 0,
question 4). The document passes that on to the session, which still has the
project as it was, and:

1. keeps a version of the project as it was;
2. loads what `project.json` now says against the package;
3. puts it in place as one undo step, "Restore Version", and saves.

Before that, if the document counts as edited, AppKit has it write the
project as it is to a temporary file, and keeps that as a version. So the
document's `write(to:)` has to give the live project.

Four things that would go wrong if done the obvious way:

- **Music.** Written like an ordinary edit, or as live reload does it, the
  restored project goes through `followMusic(from:)`, which moves clips
  whose song is somewhere else than a moment ago. A restored clip could land
  where neither version had it. So `ProjectHistory` gets `restoreVersion`,
  which sets the baseline first, as undo does, and nothing follows.
- **A false alarm.** AppKit replaces `project.json` itself, and the session
  would take it for a change from outside and ask which version to keep. The
  watch is held during the restore and takes the new file as its baseline.
- **Replaced media.** Replacing a file is one way
  ([media-replacement.md](media-replacement.md)), and undo keeps the new
  file. Restoring does the same: an asset whose earlier paths include the
  version's takes the file it has now (`MediaClip.takeFile`).
- **Something holding the project.** Browse All Versions is dimmed while a
  designer is open, a script runs, a take records, a drag is held or the
  Replace Media dialog is up. Exports go on; they keep the project they
  started with.

**Restore a Copy** makes a whole new package the way opening a backup does:
media cloned, the version as its `project.json`, its own ID, named "Name from
version 2026-10-24 14.30". AppKit's own copy would be a lone JSON file.

**Revert To > Last Opened** uses the same path without the browser.

### Copy and paste from the past

**Clips** nearly work already: `EditorClipboard` is shared by every window,
and a copied clip brings the media and nested timelines it needs. One thing
is wrong for versions. Pasting adds only what the project lacks, by ID, and a
past version's nested timelines have the IDs of today's. So an old clip of
"Intro" would play today's "Intro". The note that warns of this
(`differing(from:copiedIn:)`) stays silent too, since it takes a timeline ID
it knows to mean the clip was copied here.

So a copy made in a version is marked with the version's date, and a nested
timeline that has changed since comes in as a new one, "Intro (24 Oct
14.30)", generalizing what Paste as New Pattern does. One that hasn't changed
is shared as usual.

**A whole timeline** can't be copied today; Select All and Copy leaves out
layer names, order and settings, masks, sections and markers. New:
`TimelineBundle` in `EditorClipboard`, from Copy Timeline in the version's
header, or ⌘C with no clip selected. In the project it offers:

- **Paste**: added as a new timeline, "Main (24 Oct 14.30)", with new IDs
  (`Timeline.duplicated`), and opened. Nothing there now is touched.
- **Replace Timeline**: today's timeline of the same ID takes its contents,
  so every clip playing it shows the old edit. One undo step.

Music belongs to Main alone ([project-music.md](project-music.md)). A
timeline pasted as new leaves its Music layers behind, as Duplicate Timeline
does; otherwise `gatherMusic` would pour an old Main's songs in on top of
today's. Replacing Main brings them, since there they belong.

### Reaching back to the Time Machine disk

- **Media that's gone.** A version can name a file no longer in `Media/`.
  It shows offline, as now. If the version came from a backup, the same
  package there has the file, and after Restore or Paste the "File missing"
  notice offers **Copy from Backup**.
- **A package restored in the Finder while it is open.** The lock is then on
  a package that is no longer there, and saving says the project was deleted
  though one sits in its place. The session should notice, and offer to open
  the restored one or keep the edits with Save As.
- **Versions of another `formatVersion`** aren't migrated. They show the
  usual message in place of the timeline, with Restore refused.

## Building it

Each step ends with something that can be used or tested.

### Step 0: try it

A throwaway app, `scripts/version-browser-trial/run.sh`, works on a made-up
project of its own and writes what it sees to a report. These are its
questions:

| # | Question | If the answer is no |
| --- | --- | --- |
| 1 | Does the browser show copies from the backup disk and local snapshots, for `project.json` inside an `.amv` package? | Copy the backups' `project.json` files into the version store before browsing, so the same window shows them. Needs Full Disk Access, and their dates to survive; try that here too. |
| 2 | Does `browseVersions` work for a document made by hand, whose window hosts SwiftUI, in an app with a SwiftUI life cycle? | Stop, and decide between a full `NSDocument` app and a browser of our own. |
| 3 | Do versions survive our atomic save, which puts a new file in the old one's place, and a rename of the package? | Save with `FileManager.replaceItemAt`. |
| 4 | What does AppKit call for Restore and for Restore a Copy, and does it write the file itself? | (Decides how the session hooks in.) |
| 5 | Which documents and windows does it make for past versions, how many at once, and at what size? | (Decides what is drawn, and the compact layout.) |
| 6 | Do ⌘C, ⌘V and ⌘Z reach the two windows, when the Edit menu follows SwiftUI's focused values? | The Edit commands ask `VersionBrowsing` while it is open. |

**Questions 1 and 2 decide whether this plan stands.**

What CI's Mac said (macOS 27.0.1, a 1,024 × 768 screen, 2027-01-02), from
`VersionBrowserTrialTests`, which runs the trial with nobody there:

1. **Not known yet.** That Mac has no backup disk and couldn't make a local
   snapshot. What the way round a no needs does hold: a month-old file added
   as a version keeps its date. To be answered by hand, with a backup disk.
2. **Yes**, in a window of the document's own over the editor's, opened twice
   in one run. **Not in the editor's window**, which SwiftUI made: AppKit said
   it was entering the browser and never did, and a sample of the process
   shows that it had swallowed an exception. The plan's way is the one that
   works.
3. **Yes** to all: the atomic save, `replaceItemAt`, and renaming the package.
4. Restore writes `project.json` itself, then calls
   `revert(toContentsOf:ofType:)` with `project.json`'s own URL. An edited
   document is first asked to write itself to a temporary file, which becomes
   a version. Restore a Copy hasn't been tried: it takes the Option key.
5. One document for each version, made as it is stepped to rather than all at
   the start, with `isInViewingMode` true. Each stays until the browser
   closes, so looking at forty versions holds forty. AppKit asks
   `NSDocumentController.documentClass(forType:)` which class to make, so
   Info.plist needn't name one. Windows were offered 292 × 578 points, up to
   912 × 648, below the window's own minimum of 420: the compact view has to
   stand being that narrow. A larger screen will offer more.
6. The keys arrive, and ⌘V and ⌘Z worked on the left. But SwiftUI's focused
   values aren't to be relied on: with a past version in front they were
   missing or another window's. So the Edit commands ask `VersionBrowsing`,
   which goes by the key window.

### Steps 1 to 6

1. **Keep versions.** `ProjectVersions`: adding, when, thinning. No
   interface, but history starts to build up from here on.
2. **Restore.** Loading a version, `restoreVersion`, replaced media, Restore
   a Copy. Revert To > Last Opened ships with it.
3. **The version view**, tried first in an ordinary window on an autosave.
4. **The browser.** `ProjectVersionDocument`, `VersionBrowsing`, Browse All
   Versions… in File > Revert To ([menu-bar.md](menu-bar.md)). Whole-project
   restore and copying clips work from here.
5. **Paste from the past.** Changed nested timelines, `TimelineBundle`, Copy
   Timeline, Replace Timeline.
6. **The backup disk.** Copy from Backup, and a package restored in the
   Finder while open.

Steps 1, 2 and the model half of 5 don't depend on the browser, so they hold
whatever step 0 says about question 2.

### Tests

- `ProjectVersionsTests`: when one is added and when not, thinning with a
  `ManualClock`, a failure leaving the save alone, a renamed package.
- `RestoreVersionTests`: the project equals the version exactly, with a song
  moved since; one undo brings today's back; no question about an outside
  change; replaced media kept; refused under a lock.
- `PasteFromVersionTests`: a changed nested timeline comes in as new, an
  unchanged one is shared; an old Main pasted adds no music; Replace
  Timeline is one step.
- `VersionViewEventTests`, in `EventSuites`: nothing typed or dragged changes
  a past version. `UISnapshots`: both sides, offline media, another format.
- `VersionBrowserProbe`, gated and run alone, as `MenuBarProbe` is: opens the
  real browser, restores and pastes, and reports memory and threads for a
  1,200-clip project with many versions.
- By hand, since no test has a backup disk: everything in step 6.

The version view follows [accessibility.md](accessibility.md): past clips are
announced as read-only, with their version's date.

## Risks

- **The browser is old and thinly documented.** Apple's guide to it dates
  from 2012. Keeping the document short-lived limits what a system change
  can break to this one window.
- **Heavy past versions.** AppKit opens one for each version looked at and
  keeps them all until the browser closes. The three rules for past versions
  are there for this; the probe checks it.
- **Versions aren't a backup.** They share the project's disk. The help text
  should say so.

## Decisions wanted

Each has a default that the plan assumes.

1. **How often, and how long?** Hourly while editing, and thinned to daily
   after a day and weekly after a month.
2. **Changed nested timelines** pasted from the past come in as new ones,
   rather than using today's.
3. **Replaced media** stays replaced in a restored version.
