# The Transition Designer

Status: **built**, not yet tried by hand.

A transition is chosen by what it does to two particular pictures, which a
list of names doesn't show, and it opens or zooms from a place in the
frame, which two sliders don't say. The designer draws every kind on the
pictures of the cut itself, puts that place on the viewer's picture, and
has the transition's curve at a size it can be worked on. It changes
nothing about what a transition is ([transitions.md](transitions.md)) or
how one is placed ([timeline.md](timeline.md#transitions)).

It is a card along the bottom of the editor, under the viewer, which goes
on working (`UI/TransitionDesigner`). It opens on a transition of pictures:
by double-clicking it on the timeline, from the Design menu with a clip or
a transition selected, from the clip's menu, the transition's own or a joined transition's ("Transition
Designer…"), VoiceOver's actions, or the button beside the transition in
the inspector. From a clip's menu it is the transition the menu was opened
over, or the nearest to it, one joining the next clip included
(`designedTransition(at:onClip:in:)`), so a clip with one at each end opens
on the one meant. Elsewhere a clip's way in is taken first when neither is
selected.
The transition is selected, and the playhead goes to its middle unless it
is in it already. Everything done in the designer is one undo step once
Done, and Cancel puts it all back. While it is open the designer's own undo
covers the clip's transitions as well as its effects
(`KeyframeDesignSession.Parts.transitions`).

## Along the top

Play, the time and a loop of the clip, as every designer of an effect has
them, then which transition it is on, with a choice between the two when
the clip has both. **Loop Transition** plays the transition round, with
half a second before and after it, over whatever clips those are in.

## The kinds

Down the left, two across, so that the curve has the rest of the width:
every kind of picture transition as a small picture of it partway through,
under the names of the panel's categories, with the one there now raised.
With the pointer on one it plays, in two seconds a time and with the
transition's own curve (`TransitionKindGallery`). A click changes the kind
where it is and keeps the length, the curve, the place on the cut and the
settings both kinds have (`EditingProject.setTransitionKind`). Dropping a
kind from the panel can instead move a way out to the clip after it.

The two pictures are read from the timeline (`TransitionPreview.pair`):

- joining two clips, the frames just before and just after the transition;
- at an open end, the timeline halfway through it, without the clip and
  with all of it.

They are read again when the transition's place or length changes. The
kinds are drawn from them at 176 pixels across, by what draws them in the
viewer and the export (`EdgeTransitions`, `TransitionRenderer`), with the
settings the transition has, and off the main thread (`LatestWork`). A
strip of 25 is drawn for the one that plays.

## The curve

The transition's curve along its own stretch of the timeline, up being more
of the clip shown, so that a way out falls, as it does on the timeline
(`TransitionCurveChart`). Over it are the timeline's ruler, loop bar,
markers, beats and playhead
([timeline.md](timeline.md#in-the-designers)), with half a
second shown either side of it, up to a second for a long one: all that
Loop Transition plays. The cut is a dashed line, and a dot is
where the playhead has the curve.

- A drag of the start or the end moves that end of the transition itself,
  the other staying where it is (`EditingProject.moveTransitionEnd`). At a
  clip's open end only the inner one moves. The chart keeps its scale until
  the drag ends, so the end stays under the pointer.
- A drag moves a point between them, or a handle.
- An Option-drag of any point pulls a handle out of it, on the side it is
  dragged to. A handle stops level with its point, where the curve is
  still, unless ⌘ is held.
- A press on the line adds a point, which goes on with the drag; one step
  with it.
- A press beside the line moves the playhead there, before or after the
  transition too.
- An Option-click makes a point a corner or smooth, and on the line makes
  its stretch straight.
- Tab goes along the points and handles, the arrows move the one picked by
  a hundredth, a tenth with Shift, and the start or the end by a frame, ten
  with Shift. Option with the arrows pulls a handle out of the point. Return adds a point after it, and Delete
  takes it off. Escape puts a drag back.

Below it are the four ready-made curves, a grid button with thirty more
([ease-templates.md](ease-templates.md)), and Add Point, Make Corner or Make
Smooth, and Remove Point for the point picked.

## The settings

- **Length**, in frames, as far as the clips and the footage past the cut
  let it.
- **On the Cut**, for one joining two clips: it ends, is centered or starts
  there. A place that the footage leaves no room for at this length is
  dimmed, and its help says so.
- What the kind can be set to, the same controls as the inspector's
  (`TransitionSettingsControls`), scrolling where a kind has many, as
  Glitch does. The die beside **Seed** tries another pattern.

## The center

A kind that opens or zooms from somewhere has that place as a ring on the
viewer's picture (`PointHandleOverlay`, by `ViewerCanvasState.pointHandle`).
It is dragged there, and stops at the frame's middle, or on the lines
through it, unless ⌘ is held. Focused, the arrows move it by half a percent
of the frame, five with Shift. It is hidden while the viewer plays or shows
another picture. The sliders for it stay in the settings.

## What it doesn't do

- The kinds' pictures are read when the transition's place or length
  changes. An edit to another clip made while the designer is open doesn't
  change them.
- A Matte Wipe that uses a video for its matte is drawn in its tile with
  the noise it has without one. The viewer has the real one.
- Transitions of sound have no picture to show, and keep to the timeline
  and the inspector.
- It doesn't add a transition: the panel does.

## Testing

- `TransitionDesignTests`: which transition is worked on, its span,
  changing its kind in place, its placements, the parts of a curve, and
  the designer's undo.
- `TransitionPreviewTests`: previews against the timeline drawn as the
  viewer has it, at both ends of a clip; the pictures read; and every kind
  from start to end.
- `TransitionDesignerInteractionTests` (`UI_EVENTS=1`): the curve and the
  center with real drags and keys.
- `MaskDesignerMenuTests`, `DesignMenuTests` and `DesignTargetsTests`: it
  opens from the menus on the transition picked.
- `UISnapshots.transitionDesigner`.
