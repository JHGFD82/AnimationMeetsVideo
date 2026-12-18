# The beat library

**Status: built, not yet tried on screen.**

Songs beat matched in one project (see [beat-matching.md](beat-matching.md))
are kept for every other, in an open format that other music software
reads, and that the beat detection's corpus test scores against
([beat-detection.md](beat-detection.md)) without opening a project.

## Using it

- **Confirm** in the beat match panel saves the song's beats to the
  library as well as the project, over those the library had for it: the
  last Confirm wins, whichever project it was in. A song confirmed as
  having **No Beat** is saved too. Remove Beats leaves the library as it is.
- **Use Saved Beats** is offered first when the panel opens on a song the
  library has and the project has no beats for. It fills the draft, to be
  checked, changed and confirmed like any other; nothing is applied
  without Confirm.
- **File ▸ Add Beat Matched Songs…** takes projects, or folders holding
  them, and adds the songs beat matched in them to the open project:
  linked where their files are, not copied, end to end on the main
  timeline's first Music layer after the music there, with their beats
  confirmed and showing. One undo takes them out. A song the project has
  already keeps its own beats and isn't placed twice; one in the library
  comes with the library's beats, and one in several projects with those
  of the project saved last. The projects read aren't changed. An alert
  says what was added and what was skipped: a song whose file isn't where
  the project has it, or whose size has changed since.

The files are in `~/Music/Animation Meets Video/Beats/`. They are for the
app and the corpus test; nothing needs doing with them by hand.

## Which song is which

A song is known by the SHA-256 of its file's bytes
(`BeatLibrary.digest`), so a renamed or copied file is the same song, and
a song encoded again isn't: another encoder may put a different silence
at the start, which would move every beat. The digest is worked out off
the main thread as the panel opens. Tags edited in the file change its
bytes too, so such a song isn't recognized; its project still has its
beats, and confirming them again saves it anew.

## The file

One [JAMS](https://jams.readthedocs.io) file (JSON Annotated Music
Specification, 0.3.4) a song, named for it and the start of its digest:

- `file_metadata`: the title, the duration, and `identifiers.sha256`.
- `annotations`, in seconds of the file:
  - `beat`: each confirmed beat, its value its place in the measure (1 is
    the downbeat). No beats at all for a song with none.
  - `segment_open`: the sections, as `consistent`, `ramp` or `none`.
  - `tempo`: each confirmed section of one tempo, in BPM.
- `sandbox.animation_meets_video`, which only the app reads:
  `formatVersion`, the song's `path` when it was saved (from `~` in the
  person's home), when it was `saved`, `noBeat`, and `beatMap` exactly as
  `project.json` keeps it but in the file's own time: a project's is in
  the original's, so it is moved by the asset's alignment offset going in
  and back coming out (`BeatMap.shifted`).

The app takes beats only from the sandbox, checked as strictly as a
project's (`BeatLibrary.read`); a file without it, or of another format
version, isn't offered. To check that a file is still JAMS:
`JAMS_OUT=<file> swift test --filter BeatLibraryTests`, then, with the
`jams` Python package, `jams.load(file, validate=True, strict=True)`.

## Collecting

`BeatCollection` reads each project's `project.json` itself, only the
media's beats, names, paths, offsets and sizes, rather than opening the
project: projects of an older format, which the app no longer opens, give
their songs too, as long as their beat maps have today's shape. One that
doesn't is named in the alert.

## Code

`Project/BeatLibrary.swift`, `Project/JAMSFile.swift`,
`Project/BeatCollection.swift`, `Model/Beats/AddingBeatMatchedSongs.swift`,
`UI/BeatMatch/AddSongsPanel.swift` (the menu's command), `BeatMatchController.keepInLibrary` and
`BeatMatchSession.useSavedBeats`. `BeatLibrary.current` is set as the app
launches and is nil in tests, which would otherwise write to the
person's library.
