# Project music

Status: **built and tested; not yet tried by hand in the running app.**

The Music layers belong to the whole project. Main keeps them, and every
other timeline shows, plays and edits the same ones, so an edit made in
one is made in all. Sound layers stay each timeline's own.

## Where the music lies

Music lines up with Main: a timeline nested at 0:30 shows and plays the
song from 0:30. A song that began earlier runs on from before the
timeline's start.

| The open timeline | Its music |
| --- | --- |
| Nested once, however deep | The stretch playing over it in Main. Past the timeline's end it is dimmed, and it never makes the timeline longer. |
| Nested several times | The use it was opened from, or the first in Main when opened from the browser. A menu beside its name in the header picks another. |
| Not nested anywhere, such as an alternate cut | As in Main, from 0:00. It sets the length, and footage follows it. |
| Holding Main | Shown where Main plays, and heard only through Main. |
| A pattern | None: it repeats wherever it is placed ([pattern-designer.md](pattern-designer.md)). |

- **Footage** in a nested timeline isn't tied to the song itself: the clip
  playing the timeline is, and carries it. So moving a song inside a
  nested timeline moves that clip in Main too, the song settles back in
  that view, and a notice says why.
- **Exporting** a timeline includes its stretch of the music, lined up as
  the editor has it. Browser previews have no music added.
- **Remove Vocals**, in a Music layer's header, applies in every timeline
  ([audio.md](audio.md#vocal-removal)).
- **Duplicate Timeline** copies no music, and putting clips in a new
  timeline leaves songs in Main. A Music layer made, pasted or scripted
  in another timeline goes to Main.
- **Effects** that follow a layer or clip can follow the project's music
  in any timeline. They always hear the first use in Main, so a picture
  never depends on how its timeline was opened. The whole mix of a nested
  timeline is still only its own sound.

## How it works

`EditingProject.subscript(musicIn:)` (`Model/ProjectMusic.swift`) is the
project with Main's Music layers copied into one timeline, moved by how
far Main's time is from its own. It is a plain shift: in a timeline whose
clip is retimed, the music lies as it does at the clip's in point and
plays on at its own speed, so it drifts from what Main plays there. Written back, what changed goes to Main. Layers that
weren't edited are kept exactly as they were, not shifted there and back.

`TimelineEditorSurface` reads and writes the project only through it, so
editing code needs no case for shared music. The copies are marked with
`TimelineLayer.shared`, which is never saved. `MusicUses` holds which use
each timeline is open on, per window; the toolbar's export reads the same.

## Projects from before

Each timeline used to have Music layers of its own. Opening such a
project (`EditingProject.convertMusicToProject`) goes by these, in order:

1. Main has no songs and one other timeline does: they move to Main,
   when they sound the same there. From a nested timeline only the part
   Main played goes.
2. Main plays the same file at the same moment and speed: the other copy
   is taken out, and effects following it follow Main's.
3. Anything else becomes a Sound layer where it is.

The file is first copied to `before-project-music.json` in the package's
`Backups` folder, and a project whose copy can't be written isn't opened.
An alert says what changed. Nothing is written to `project.json` until
the next save.
