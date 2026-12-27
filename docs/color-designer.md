# The Color Designer

Status: **built**, not yet tried by hand.

Correcting color by eye alone goes wrong: the eye gets used to a cast, and
no two shots can be seen at once. The designer puts scopes beside the
picture, balances a shot from something in it that should be gray, and
matches one shot to another, over the corrections the app already has
([effects-correction.md](effects-correction.md)).

It is a card along the bottom of the editor, under the viewer, which goes
on working (`UI/ColorDesigner`). It opens on any clip with a picture: from
the Design menu, the clip's menu ("Color Designer…"), VoiceOver's actions
or a correction's ⋯ menu. A clip with no Color effect gets one, taken away
again if it closes with nothing changed. Everything done in it is one undo
step once Done, and Cancel puts it all back.

## Along the top

Play, the time and a loop of the clip, over its stretch of the timeline
([timeline.md](timeline.md#in-the-designers)), as every designer of an
effect has them, then the [eyedropper](#the-eyedropper), and Reference and Match
([Matching a shot](#matching-a-shot)).

## The scopes

The viewer's picture, as it is after everything, at the playhead and
following along while it plays or is scrubbed (`ScopeFeed`, 20 times a
second at most, worked out off the main thread by `LatestWork`). It reads
the frames the viewer shows (`ViewerDisplay.watch`), at 256 pixels across,
so nothing is drawn twice.

- **Waveform**: how bright each column of the picture is, 0 at the bottom
  to 100% of the timeline's signal.
- **RGB Parade**: the same for red, green and blue side by side. Level with
  each other where the picture is gray.
- **Vectorscope**: which way colors lean and how strongly, with grays in
  the middle, the six hues marked where color bars at 75% have them, and
  the line that skin leans along.
- **Histogram**: how much of the picture there is of each brightness, for
  each channel. What is clipped at either end doesn't flatten the rest.

Beside the choice it says the darkest and brightest of the picture, but for
a fiftieth at each end, and which color it leans to; VoiceOver reads the
same (`ColorSummary`). The scope picked is remembered. A reference is drawn
on it too, in gray under the picture's trace, or as dashed lines over a
histogram.

## The wheels

Color's Lift, Gamma and Gain, each a wheel laid out as the vectorscope is:
dragging the dot leans the shadows, middle tones or highlights toward that
hue, and the slider under it moves all channels at once. The dot goes as
far as the pointer does from where it was, so a click doesn't move it. A
double-click takes the lean out, and the arrow beside the name puts the
control back.

The three channels' numbers stay in the effect's settings. A wheel shows
only what differs between them (`WheelBalance`): what they share stays as
it was. At its edge a channel is 0.2 away for Lift and 0.5 for the others;
numbers typed beyond that show the dot at the edge.

With a wheel focused, the arrows lean it by a fiftieth, a tenth with Shift,
and Delete takes the lean out. A drag is held out of the project until let
go (`DesignerDrag`), and Escape puts it back. Where a control is keyframed,
an edit sets a keyframe at the playhead.

## The corrections

On the right, the settings of one of the clip's corrections, as the effects
panel has them: Color, Curves, Levels and the rest, with a graph across
the whole of it for those that have one. The menu goes between those on the clip, and + adds another after the last. The wheels work on
the Color picked, or else on the one the designer opened on.

## The eyedropper

A click on the picture, or the arrows and Return, or Escape to give up
(`ColorPickOverlay`). What it sets goes by the correction showing:

- **White Balance**: Color's Temperature and Tint, so that what was clicked
  is gray. It takes the light there as it is when it reaches them, after
  Color's Exposure, Contrast and Saturation and any effect before it, and what comes after is left
  alone. A color too far from gray takes them as far as they go, and one
  too dark is refused, saying why.
- **Pick Gray**, with Gray Point showing: its Make Gray.
- **Pick Hue**, with Hue Range showing: its Hue.

The color is read from the picture that reaches the effect, not the one on
screen, which has the effect on it already (`MaskPicture`, over the clip
placed where the viewer has it). It is the average of five pixels by five.

## Matching a shot

**Reference** is the picture to compare by: the **Shot Before**'s last
frame, the **Shot After**'s first, from the clips next to this one on its
layer, or the **Picture Shown Now**, for any other: go to it, take it, and
come back.

**Match** sets Lift, Gamma and Gain so that this shot's shadows, middle and
highlights are the reference's, in each channel (`ShotMatch`). The three
marks are the tones that 3%, 50% and 97% of the picture are under, on
ACEScct's log curve, where the effect works. What takes one picture's marks
to the other's is found by Levenberg and Marquardt's method, held close to
no change, so that a flat picture doesn't get a wild answer. It starts from
what Color's earlier steps make of the shot, and replaces what the three
controls had.

The math is the Color kernel's, on the CPU for a few colors (`ColorMath`),
and `ColorTests` holds the two together.

## What it doesn't do

- Match works on the shot as Color has it, so corrections after Color are
  on top of the match. Two shots of very different things match in tone,
  not in what they show.
- The eyedropper and Match read a picture of 8 bits a channel, which in an
  HDR timeline is coarser than what the viewer has.
- Scopes read the signal in percent. They have no scale in nits.
- A click's color comes from this clip alone. Clicking where it doesn't
  show says so.

## Testing

- `ColorTests`: the CPU's math against the kernel's reference, in every
  color space.
- `ShotMatchTests`: a graded shot matched both ways, in every color space;
  steps ahead counted; a flat and an empty picture; the white balance.
- `ColorScopeTests`: each scope of pictures whose colors are known, the
  words, and a frame read upright.
- `ColorDesignTests`: which Color is worked on, a color picked from a drawn
  picture made gray, the shots beside, and the wheels' numbers.
- `ColorDesignerInteractionTests` (`UI_EVENTS=1`): the wheels dragged,
  moved with keys and put back, and the eyedropper.
- `MaskDesignerMenuTests`, `DesignMenuTests` and `DesignTargetsTests`: it
  opens from the menus on the clip clicked, and the Color it adds.
- `UISnapshots.colorDesigner`.
