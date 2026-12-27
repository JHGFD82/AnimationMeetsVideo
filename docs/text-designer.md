# Text Designer

Status: **built**, but for what [Left out](#left-out) lists; not yet tried
by hand. A designer for a text: its words and all their settings, and how
its letters move, which of them, how, and in what pattern, worked on
beside the picture rather than in a column of numbers. What it makes are the Text Behaviors and Text Animators of
[graphic-layers.md](graphic-layers.md), ordinary effects that go on
working without it.

## What the person sees

**Text Designer…** in the menu of a clip with text, in the Design menu, or
in the ⋯ menu of a Text effect or one of its motions, opens a card along
the bottom of the editor (`DraftCard`). As with the
[Mask Designer](mask-designer.md#the-designer), the viewer above it goes
on working and the rest of the editor waits. With several texts on the
clip it opens on the one picked in the effects panel, or the one the
effect picked there animates, and otherwise on the first.

Along the top are Play, the time, a loop of the clip, its two pages, and
on Motion the text's motions, **Add Motion** and **Remove**. Undo, Redo,
Cancel (⌘.) and Done (⌘Return) are in the card's title strip, as in the
other designers: a run is one step in the editor's history, and Cancel
puts the clip back. Under the bar is the clip's
stretch of the timeline, with the playhead, the loop bar, the markers and
the beats ([timeline.md](timeline.md#in-the-designers)).

**Text** has the words, typed in place, and what the inspector has for
them (Character, Paragraph, Path, OpenType, and Fill & Stroke; letters
selected are styled apart) at the left, and at the right every setting of
the text with its keyframes, as the effects panel lists them. The text's
own handles are on the picture. It is the page a text without motions, or
one opened from its own row in the effects panel, opens on.

**Motion** has how the letters move, under the words, which can be typed
there too.

A **motion** here is a Text Behavior or a Text Animator under the text.
They apply in order, top to bottom, and the designer shows one at a time:
its [chart](#the-chart) at the left, its settings at the right, which are
the effects panel's own rows with their keyframes.

### The chart

The text's letters (or words or lines, by Based On) in a row, each with a
stem as high as the motion takes it: for a Text Behavior, how far it is
from First to Last; for a Text Animator, how much of it is selected. The
pattern between the letters is a curve through them, broken where a Ramp
starts over. Random has no curve, each letter having a number of its own.
It moves as the clip plays.

- The two **flags** are the range's Start and End. Dragged, they stop
  between letters, or anywhere with Option.
- Dragging anywhere else **slides the pattern** along: a Behavior's Offset
  in passes, an Animator's in percent.
- With the chart focused, the arrows move the flag picked by a letter, ten
  with Shift, and Tab goes to the other flag.

A drag is held out of the project until it is let go
(`DesignerDrag`, `ProjectState.hold`), the viewer following it, and is one
undo step; Escape puts it back. Where a control is keyframed, an edit sets
a keyframe at the playhead, as in the panel.

### On the picture

The motion picked has handles in the viewer (`TextRangeHandles`), in the
designer and out of it, in place of the transform's:

- **Start** (at the foot of its letter) and **End** (at the top), dragged
  from gap to gap along the letters and onto another line, anywhere across
  a letter with Option or in the loupe. The letters in the range are
  boxed.
- A Behavior's **First Pivot** and **Last Pivot**, each on its letter, in
  whole percents of it, along one axis with Shift and in tenths with
  Option.

They are where the block sets the letters, not where the motion has moved
them, so a handle keeps still while its letter swings. Text on a path has
none, since its letters aren't on lines. In the designer they show even
with Show Handles off.

### Motions

On Motion, a text without motions is met by a page of ready-made ones,
each drawn on a few letters and moving while the pointer is over it (not with Reduce
Motion). Add Motion has the same ones later, with a plain Behavior and a
plain Animator. Each is set up for the text's size and is ordinary
settings from then on (`TextMotion`).

| Keep moving (Text Behaviors) | What they do |
| --- | --- |
| Wave | Letters rise and fall in turn |
| Sway | They swing from their feet |
| Pulse | They grow and shrink in turn |
| Shimmer | A dimness passes through them |
| Jitter | Each shakes on its own, twelve times a second |
| Fan | They lean from left to right, and hold still |

| Bring in (Text Animators) | What they do |
| --- | --- |
| Type On | Letters appear one after another |
| Rise In, Drop In | They come up, or fall, into place |
| Pop In | They grow from nothing |
| Spin In | They turn into place |

One that brings letters in keyframes the Animator's Offset from 0 to 100
over the clip's first second, or its first half when that is shorter.

## How it is built

- `EffectDesignerKind` (`UI/EffectDesigners/`) lists the designers that
  work on one effect with the viewer: what each opens on, its card and its
  tone. The Design menu, clips' menus and VoiceOver actions and the effects
  panel list them from it. `KeyframeGraphHUDs.showEffectDesigner` opens
  one with a session of its own, and `TimelineEditorSurface` answers what
  the menus ask for, so the clip is looked up in the project shown now.
- `EffectDesignerBar` and `DesignerDrag` are its top bar and its drags,
  for the designers after it too.
- `TextMotionPlot` is what the chart draws, worked out from the renderer's
  own `TextOutline.Animator` and `TextBehavior`, so it can't disagree with
  the picture. `TextUnits` says where letters, words and lines are in a
  laid-out block.

## Tests

`TextMotionTests` (each motion, where it goes, sliding, the chart's
numbers), `TextRangeHandlesTests`, the Behaviors and Units in `TextTests`,
`DesignTargetsTests`, and with `UI_EVENTS=1` `DesignMenuTests` and
`MaskDesignerMenuTests`, which open it from its menu items. The snapshots
are `text-designer-*`.

## Left out

- Handles on text that follows a path.
- A motion that takes letters out at the clip's end: an arriving one's
  Offset keyframed from 100 back to 0 there is one, but isn't ready-made.
- Saving a motion of one's own among the tiles; an effect preset keeps
  one.
