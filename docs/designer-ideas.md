# Designer ideas

Status: **ideas**. Below are ways to make the designers there are worth
more, from a look through them in December 2026; none is started. Every
designer that was listed here is built: the
[Text](text-designer.md), [Shape](shape-designer.md),
[Waveform](waveform-designer.md), [Color](color-designer.md) and
[Transition](transition-designer.md) Designers, after the Motion, Keyframe,
Mask, Beat Match and Pattern Designers. None is waiting.

A designer earns its place when the thing it makes is awkward to make in
the inspector: when it wants the picture, a curve or a sound beside its
controls, or tools of its own. An idea for another goes here with what it
would add to what the app has and what is open, and leaves the list for a
document of its own when it is taken up.

## What the ones there are lack

Each designer of an effect is one or two instruments of its own (scopes and
wheels, a sound's spectrum, a chart of letters) beside a column that is the
effects panel's own rows for the same effect. The column is there for the
keyframes, but it takes a third to half of the card, and it says again what
the instruments say: Frequencies, Floor, Attack and Release are on the
Waveform Designer's charts and in its rows, Lift, Gamma and Gain are wheels
and rows. The Mask Designer is hardly more than that column.

A designer is better than the panel where it **shows what a number does
before it is set**, or **works on several things, or moments, at once**.
In the order they seem worth doing:

1. **A strip of the shot's drawings, for the Mask Designer.** Along the
   card, one picture for each drawing rather than each frame, with the
   matte tinted over it and a mark where the picked part has a shape of its
   own. A click goes there. A slip of the mask shows without playing the
   shot, and Redraw becomes a matter of going along the strip. The drawings
   are told apart already (`MaskPicture`).
2. **Versions, for every designer.** Keep this look as 1, 2, 3 or 4, go on
   changing it, and flip between them with a key while the shot plays; Done
   keeps the one showing. The effects panel can only undo. A session has
   what it takes to hold them (`KeyframeDesignSession.Parts`).
3. **Settings once, not twice.** Rows an instrument has already fold into
   one group, "On the charts", closed until opened, with the keyframe
   button on the instrument itself; and the column drops what a list of one
   effect doesn't need (the Stack heading, the grip, the disclosure). What
   is left is what the instruments don't cover.
4. **Letters that land on beats, for the Text Designer.** On the chart of
   letters, the song's beats as lines, and a motion's length and spread
   snapping to them, or each word on a beat of its own. The beat map is
   there, and footage already snaps to it in the Motion Designer.
5. **Motions that take letters out**, each the other way round of one that
   brings them in, so that a title has both ends from one click.
6. **Mask parts as pictures.** Each part's own matte beside its name, with
   its mode between them, dragged to another place or into a region. The
   mattes are drawn one by one already (`MaskCoverage`).
7. **A shape that draws itself**: how much of its outline shows, and from
   where, as a control to keyframe. The Shape Designer edits outlines but
   has nothing about how one moves, as the Text Designer has for letters.
8. **The shots around this one, for the Color Designer.** The scopes hold
   one shot beside one reference. The clips before and after as small
   pictures, with one click to give them this grade, would do what is done
   now by copying an effect from clip to clip.

Smaller, found on the way:

- The two lists of ease presets (`KeyframeEase.Preset`,
  `TransitionCurve.Preset`) have the same names and differ in Hold alone.
- The reach and speed of an ease's handles are set by two sets of controls,
  in the graphs' Handles… and in the Motion Designer's sidebar.
- Only the Keyframe Designer has a backdrop
  ([designer-backdrops.md](designer-backdrops.md)).
