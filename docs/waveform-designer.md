# The Waveform Designer

Status: **built**, not yet tried by hand.

A [Waveform](waveform-effect.md) has some thirty settings, most of which
only make sense seen moving with the sound they draw. The designer puts
that sound beside them.

It is a card along the bottom of the editor, under the viewer, which goes
on working (`UI/WaveformDesigner`). It opens on a clip with a Waveform:
from the Design menu, the clip's menu ("Waveform Designer…"), VoiceOver's
actions or the effect's ⋯ menu. Everything done in it is one undo step once
Done, and Cancel puts it all back.

## Along the top

Play, the time and a loop of the clip, over its stretch of the timeline
([timeline.md](timeline.md#in-the-designers)), as every designer of an
effect has them, then:

- **Listen To**: what it draws, as the inspector has it.
- **Loop Loudest** and **Loop Quietest**: a loop of the two seconds under
  the clip that are the loudest, or the quietest with no silence in them
  (below −60 dB), with the playhead at its start. What suits one often
  fails in the other: a Height that clips, or a Floor that hides
  everything. Levels are measured a tenth of a second apart, or 1,500
  across a long clip (`WaveformListening.find`, `WaveformStretch`).

## The sound

The sound is shown both ways it can be looked at, each under its name:
**Over Time**, its loudness over the last four seconds up to the playhead,
and **Bass to Treble**, how loud each frequency is at the playhead. The one
the graph's settings belong to is large, to drag them on; the other is a
strip above it (`WaveformOverviewChart`), left out when the card is short.

The large chart (`WaveformSoundChart`) is the sound as it is heard at the
playhead, measured as the Waveform measures it (`WaveformListening`) and
following along while it plays. What the Waveform draws of it is in the
tool's color, the rest grey.

- In **Wave**, **Spectrum** and **Spectrogram** it is the spectrum, 20 Hz
  to 20 kHz by octave and 0 to −100 dB. Two posts are the **Frequencies**,
  dragged alone or, from between them, together; they stay a third of an
  octave apart. In Wave they are the range the sound is filtered to, a
  setting the inspector and effects panel now list there too.
- In **Level** it is how loud the sound was over the last four seconds.
- The line is the **Floor**, in all but Wave, which has none. One set
  below −100 dB sits on the bottom.

With the chart focused, Tab goes through the posts and the line; Left and
Right move a post by a semitone, an octave with Shift; Up and Down move the
line by a decibel, six with Shift.

The lower chart (`WaveformResponseChart`), in Spectrum and Level, is **how
its points follow the sound**: a burst of sound, grey, and what the Attack,
Release and Peak Hold make of it, worked out by the drawing's own
`WaveformDrawing.envelope`. Each has a handle on the curve: the Attack's
where a point is most of the way up (63%), the Release's where it is most
of the way down, the Peak Hold's where the held peak ends. Dragged or moved
with the arrows (a hundredth of a second, a tenth with Shift; Tab goes to
the next).

Time across it keeps its scale while a handle is dragged and fits the
result after. A drag in either chart is held out of the project until let
go (`DesignerDrag`), with the viewer following it, and Escape puts it back.
Where a setting is keyframed, an edit sets a keyframe at the playhead.

## Graphs and styles

Tiles of the eleven graphs (`WaveformGraph`), and of the sixteen preset
styles (`LookRecipes.waveformStyles`), each **drawn from the sound listened
to** at the playhead, by the Waveform's own drawing
(`WaveformPreview.picture`), twice a second while it plays. A wave is drawn
with the Gain that fills its tile, so that a loud sound doesn't run off it
and a quiet one shows, and a spectrogram over a second at most. Only the
tab that shows is drawn.

A **graph** sets the few choices that make it one, as in the inspector. A
**style** sets everything but where the waveform is and how big
(`Effect.takeWaveformStyle`): its line or ring, radius, sweep and Height
stay, as do its name and what it listens to. Keyframes on what a style sets
go. Your own presets are applied from the Effects Library as before.

## Along a path

Besides Line and Radial, a Waveform's Shape can be **Path**: it is drawn
along the outline of the **last shape above it** in the clip's stack, as
text on a path follows one ([graphic-layers.md](graphic-layers.md)). It
rises to the left of the way the path goes: up from one drawn left to
right, out of a closed one that goes round clockwise, as the shapes do.
Side turns it over.

- **Draw a Path** adds a Path right above the waveform, with no fill or
  stroke, since it is there to be followed, and picks the
  [pen](pen-tool.md) to draw it.
- **Follow** puts a shape the clip already has right above the waveform.
- **Edit Path** switches the handles on the picture between the
  waveform's and the shape's.

Picking Path in the segments with nothing to follow draws one too. Only a
clip of shapes can hold a path, so in a footage clip's stack the card says
to make the Waveform a generator instead. Graphs and styles leave a
waveform on its path. In the inspector, a Path with no shape above says so.

## Drawing it all off the main thread

The charts and tiles are worked out by `LatestWork`: one at a time on a
queue of its own, and when one ends, for the moment wanted by then. Starting
again with every frame would never finish one, and the first look at a file
reads all of it.

## Testing

- `WaveformDesignTests`: styles leave a waveform's place, name and sound;
  every style that draws lines has one; every tile drawn within itself,
  from music and from a tone at full scale and quiet; graphs and styles stay on a path;
  which shape is followed, and one put above it; bars standing out of a
  square followed; the loudest and quietest stretches; the levels heard;
  the overview's heights; and the response's handles on its curve.
- `WaveformDesignerInteractionTests` (`UI_EVENTS=1`): the posts, the Floor
  and the Release dragged and moved with keys.
- `MaskDesignerMenuTests`, `DesignMenuTests` and `DesignTargetsTests`: it
  opens from the menus on the clip clicked, and Draw a Path picks the pen.
- `UISnapshots.waveformDesigner`.
