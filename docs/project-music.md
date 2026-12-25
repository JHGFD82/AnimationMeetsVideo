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

## Where the singing is

A clip on a Music layer has a dark strip along its foot with a light bar
wherever the song is sung, so dialogue can be put in the gaps and Vocal
Removal keyframed only where it is needed. The bars follow the clip's
trims, loops and speed. A strip with no bars is a song with no singing;
no strip is a song not listened to yet. **View Options > Music > Mark
where songs are sung** turns them off, and says how far the listening is.

**What is heard** comes from macOS 27's Music Understanding
(`SungRanges.find`): on an earlier macOS nothing is found. It takes the
song alone and gives the stretches with vocals in them. `SungRangesCache`
keeps them by file in the caches folder, one song listened to at a time;
they aren't in the project. Measured by `SungRangesBenchmark` on
2026-12-25 (macOS 27, 272 seconds of MUSDB18 excerpts whose vocals are
known): 92% of moments right, 88% of what is marked is sung, and 96% of
what is sung is marked. Breaks of up to about a second are mostly bridged,
an end can be some 0.7 s off, and one instrumental of 20 was marked
sung. No full songs were scored.

**Correcting it.** With one Music clip selected and the arrow tool, its
strip is taller and takes drags (`ClipSungEditor`, `SungStroke`):

| Drag | Does |
| --- | --- |
| An end of a bar | Moves it. Past the bar's other end takes the bar away; into another bar joins them. |
| Across a gap | Marks what it covers as sung |
| Across a bar | Clears what it covers |

Escape cancels a drag. At the very ends of the clip its trim handles win.
Without dragging, **Singing** in the clip's right-click menu, and the same
VoiceOver actions, work at the playhead (`SingingCommand`):

| Item | Over singing | In a gap |
| --- | --- | --- |
| **Start Singing at Playhead** | It starts here | A new second of it starts here |
| **End Singing at Playhead** | It ends here | The singing before goes on to here |
| **Break in Singing at Playhead** | A second's break starts here | |
| **Not Sung at Playhead** | The whole stretch is cleared | |

They beep when there is nothing for them to do. **Use Detected Singing**
goes back to what is heard.

The first correction copies all that was heard, and the song then has the
person's version (`MediaClip.sungEdits`): in every clip of the song and
every timeline, undone like any edit, and saved in `project.json` as the
asset's `sung`, each stretch with a `start` and `end` in the asset's
original time, so that an aligned replacement keeps them. An empty list
is a song they say isn't sung; none is one never corrected. Corrections
show on any macOS, but a song nothing was found out about can't be
corrected, having no strip.

The marks are only marks: they change nothing that is heard.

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
