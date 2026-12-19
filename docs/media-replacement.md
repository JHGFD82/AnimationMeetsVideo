# Media replacement ("bait and switch")

Status: **implemented, apart from the items under "Not yet implemented"
at the end.** Replacement, the comparison tiers, the alignment suggestion,
the sync dialog, folder replacement, the offset applied at playback and
export, and forgetting the original all work.

Editors often cut with one version of a file and finish with another, for
example a lower-quality copy for speed and the full-quality original for the
final render. The app supports this by letting a media file be **replaced**.
Replacement is the person's way to swap versions of a file; it is separate
from the ProRes copies the app makes on its own of the clips timelines use
([rendering.md](rendering.md#prores-clip-copies-implemented)).
Those are made from the file, thrown away when it is replaced, and made
again from the new file; export reads them, so it reads the replacement
through its new copies.

## Model

- A media asset has a stable ID. Timeline clips, scenes, and trims refer to
  the asset ID, never to a file path.
- Replacing media changes only the file behind the asset. Nothing that
  refers to the asset needs to change.
- The asset records its previous file paths, only paths, no files
  copied, as the record that it was replaced (`wasReplaced`). They aren't
  offered back: replacing is one way.
- **Replacing can't be undone.** It is no undo step, and undoing or
  redoing the edits around it keeps the new file, its length and its
  alignment (`ProjectHistory.adoptReplacement`, kept in each restored
  snapshot as a save's moves are). The open panels that start a
  replacement say so, since a file that matches is replaced without a
  dialog, and so does the sync dialog. To go back, replace the file
  again with the earlier one, through the same checks. One way also
  keeps the project from offering files it no longer guards, such as an
  earlier file an export could be saved over (code-review-notes.md,
  F174).
- The person is responsible for choosing the right footage. The app compares
  the old and new file, adjusts what it safely can, and flags the rest.

## Why reference data is required

After a replacement the old file is assumed to be gone, so it cannot be
read to compare against. The app therefore saves a small **reference record**
of every asset at import time, while the original still exists. This is the
same data described in [scene-cuts.md](scene-cuts.md): thumbnails at cuts,
sparse interval thumbnails, the per-frame change scores that serve as a
picture signature, an audio envelope, and a metadata snapshot.

Because it is the only record of the original, it is kept separately from
the render cache and is never evicted automatically. See
[project-package.md](project-package.md).

If a file is replaced before its reference record finished generating,
there is nothing to compare against. The dialog says so, asks the person to
judge the alignment, and does not suggest an offset.

## What happens when a file is replaced

The app reads the new file's metadata, audio and (when needed) picture
changes and compares them with the saved reference. Differences fall into
three tiers. A replacement with no differences in tiers 2 and 3 that
aligns at the offset already in effect is applied without opening a
dialog, which keeps folder replacement quiet for the files that match.

Stills (see [graphic-layers.md](graphic-layers.md)) have no time to fall
out of sync, so another picture replaces a still without anything being
compared or asked. A still can't replace footage or sound, nor they a
still; the replacement is refused with a message saying so.

### 1. Adjusted silently

| Difference | Handling |
| --- | --- |
| Resolution | Ignored. The new file is scaled to occupy the same frame as the old one, preserving aspect ratio. |
| Frame rate | Ignored. Times are stored as rational seconds, so the new file is sampled at the nearest frame for the project's frame rate. |
| Color space, SDR to SDR | Not yet converted; the project's color space is only a label today (see Decisions). |

### 2. Confirmed with the person

| Difference | Why |
| --- | --- |
| Aspect ratio | Keeping the framing and cropping or letterboxing it is an editorial choice. |
| SDR to HDR (PQ or HLG) or the reverse | The look changes significantly and tone mapping is required. |
| Untagged or incompletely tagged color | The app can only guess, so it asks. A per-asset color override is not built yet. |

Each confirmation is a checkbox in the dialog; Replace stays disabled until
all are ticked.

### 3. Blocking: sync must be confirmed

The one hard requirement is that every range the project uses exists in the
new file and **lines up with the same content as before.** Equal duration is
neither necessary nor sufficient: two files can be the same length and still
be offset, and a differently trimmed file can be a different length and still
match. When the new file does not obviously line up, the app opens the sync
dialog.

The blocking differences are: the new file has no picture or no sound where
the original had one (the person can tick "Replace anyway"), and any used
range that falls outside the new file at the chosen offset. The last one
cannot be overridden; change the offset or choose another file.

The used ranges are what every clip shows, what effects' inputs play, and
the footage past a cut that a transition there plays
(`EditingProject.neededRanges`). They are read again when the analysis
ends, since another window's edits go on meanwhile.

## The sync dialog

The dialog shows the saved picture of the original nearest a chosen moment
next to the new file's frame at the matching time. A slider moves the
chosen moment (it starts at the first used range).

1. The app computes a **suggested alignment**. Audio is tried first: the
   loudness envelope (about 100 values a second, so accurate to roughly
   10 ms) of each file is cross-correlated (with an original imported
   before envelopes kept exact time, `AudioEnvelope.keepsTime`, the new
   file is measured as that one was), and the confidence is how far
   the best match stands above the runner-up. When audio is missing or not
   confident, the files' scene cuts are compared instead, which means
   scoring every frame of the new file and is slower. A suggestion with
   confidence below 0.25 is shown as weak. When the new file has pictures,
   the suggestion is moved to the nearest whole frame of its frame rate
   (exactly, at NTSC rates too): sound alone would find a file one frame
   late at 24 fps (41.7 ms) as 40 ms late, and every cut would then show
   the frame before. The replacement goes ahead without the dialog only
   when a confident suggestion is within half a frame of the offset in
   effect, so a file one frame out always asks; for sound alone, within
   one envelope step (10 ms).

   The cuts are compared with **the original's own scores**
   (`original-signature.bin`), never with the scores of whatever file the
   asset uses now. The offset found is the candidate's cut time minus the
   original's, that is from original time to the candidate's file, so a
   second replacement is aligned to the original and not to the first
   replacement. The original's scores are set aside when the asset's first
   file is scored (or just before it is replaced, if they are still the
   current ones), are reference data that re-detecting does not change, and
   are never made from a replacement file. When they are not available, the
   dialog says why (forgotten, never saved, damaged, made another way, or not
   shown to be the original's) and nothing is made up from the replacement.
   If both files had sound, it was compared and the dialog says the sync
   was judged by sound alone; if not, it says the alignment could not be
   established and the offset is set by hand. Assets replaced before this was kept have no
   original scores.
2. The person can accept it, nudge the offset by a frame or a second until
   the two pictures show the same moment, use the suggestion again, or set
   the offset to zero.
3. The result is stored as an **alignment on the asset**: a single time
   offset, the file time minus the original time. Differences in speed
   between versions are not corrected.

Alignment is stored on the asset, not by rewriting timeline clips or
keyframes. Trims, scenes, cuts, beats and future keyframes all stay in the
original's time; a clip reading original time `t` reads the file at
`t + offset`. Re-aligning later changes one value.

After a replacement the asset's `duration` is the **new file's** duration,
and the used ranges are checked against it.

Limits: the original side can only show pictures that were saved, which are
sparse (at cuts and intervals), so the nearest saved picture can be a
little off the chosen moment. Footage with no cuts and no audio falls back
to a manual offset.

## Bulk replacement

**Replace Media from Folder…** matches the files in a folder (including
subfolders) to the project's media by name. An asset matches by its current
file name, then by the original's name, ignoring case; failing that, a
single file with the same name apart from the extension is accepted, since a
stand-in is often a different container. A name that more than one file
could match is skipped rather than guessed, and one file is never given to
two assets. Each match goes through the same checks; only the ones that need
a decision open the dialog, and a summary lists what was not replaced.
While more files are to come, the dialog offers **Skip**, which leaves
that one file as it is and goes on (the default for a file that can't be
read), and **Cancel All**, which stops the batch; with none to come it
offers Cancel as before.

## Files changed outside the app

Each asset remembers the size and modification time of the file it last
accepted (set at import, save, or replacement). The app compares these when
a project opens, when the app becomes active, and every few seconds while it
runs. A file that no longer matches is flagged once, with a message naming
it, and the caches that might hold its old contents are dropped. The clip's
context menu then offers **File Changed — Check Sync…**, which runs the same
analysis on the file already in place and stores the result as the new
accepted state. A file that matches again is unflagged.

A file that goes missing or can't be read is reported once, the browser
says **File missing**, and its clip's context menu says **File Is
Missing**. Its clips play as gaps in the viewer, and export stops with its
name, until it is back (see "Offline media" in
[project-package.md](project-package.md)). It is not flagged as changed, since
there is nothing to check sync against; when it comes back it is compared
as usual. **Replace Media…** points the asset at another file.

The message that reports changed or missing files (on opening, or while
the app runs) offers **Check Sync…**, which checks every changed file in
turn, and **Locate…**, which asks for the one missing file or, with several,
for a folder to match them in by name (as **Replace Media from Folder…**
does, for the missing ones only); **Later** puts it off. Until they are
dealt with, a bar over the Clips list (`MediaProblemsBar`) says how many
files are missing or changed, with the same two buttons.

The file reads run off the main thread, so a slow or sleeping network volume
does not stall the editor. Their result is applied to the project as it is
when they finish, and a reading of a path the asset no longer uses is
ignored.

Until the change is reviewed, playback and export keep using the file as it
is on disk, at the old offset. Accepting is final, as a replacement is:
undo keeps the accepted state.

Checking is by polling rather than by file-system events, so that a file
replaced by renaming over it is noticed too.

## Forgetting the original

**Forget Original…** in the clip's context menu deletes what was captured of
the original file: its metadata snapshot, audio envelope and reference
pictures. It asks for confirmation first. Without that data a replacement can
no longer be compared with the original or aligned automatically. That
includes the original's scores. The change scores of the file in use stay,
because scene detection uses them, and clips and trims are untouched.

Forgetting marks the asset `referenceForgotten`, an ordinary edit that undo
reverses. The data is deleted from `Reference/` when the project is next
saved with the mark set, and dropped from memory then; until that save the
app just stops using it. A capture still running when the original is
forgotten can't write it back, because saving never writes reference data
for a forgotten asset.

Reference data is never captured from a file that replaced the original
(an asset with earlier paths or a non-zero offset). So undoing a forget after
the save, or opening a project whose reference data is missing, leaves the
asset without a reference rather than describing the replacement as the
original.

## Not yet implemented

- A per-asset color override and actual SDR/HDR conversion.
- Dense reference frames near cuts and used ranges, which would allow
  frame-exact matching on the original's side.
- Variable-frame-rate warnings.
