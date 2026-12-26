# Ease templates

Status: **implemented**: 30 templates, in every keyframe's menu, the graph
editors, the Motion Designer and transitions' curves. Not yet: templates of
one's own, and bounces (see the end).

An ease preset (Ease In, Easy Ease) is about one keyframe. A **template** is
about the whole stretch from one keyframe to the next: how the value leaves
the first and arrives at the second. So it can be steeper than Easy Ease,
go past its end and come back, or be slow in the middle, without shaping
two handles by hand.

## What there is

| | |
|---|---|
| Sine, Quad, Cubic, Quart, Quint, Expo, Circ, Back | The usual curves, from the gentlest to the steepest; Back goes past its ends. Each as **Speed Up** (slow start), **Slow Down** (slow end) and **Both** |
| Character | Swift, Glide, Linger, Nudge, Pop, Wind Up |

They say which end is slow in words, since "ease in" is the start of a move
on the web and the end of one in After Effects and here.

Each is one cubic bezier (`EaseTemplate`), so putting one on adds no
keyframes and leaves two ordinary eases, which the graph's handles shape
further. Nothing remembers which template they came from, and the project's
format is unchanged.

## Where it goes

- On **one keyframe**, the stretch after it. With Option held, the one
  before. Where there is nothing on that side, the other.
- With **several picked**, the stretches between those next to each other,
  whichever side is asked for. With none next to another, each one's own.

A template ends a hold at the start of its stretch, and leaves the eases
outside its stretches alone (`EaseSide.stretches`,
`AnimatedValue.applyEase(_:at:)`). It is one undo step.

In the Motion Designer it goes on the footage between markers
(`ClipTimeMap.apply`). Back, Nudge, Pop and Wind Up aren't offered there,
since footage can't run backwards (`EaseTemplate.between`). On a transition
it is the whole curve (`TransitionCurve.init(_:)`).

## The browser

**Ease Templates** is a submenu of a keyframe's right-click menu, on the
timeline's volume and parameter rows, in the effects panel's lanes, on
graphs and on the Motion Designer's markers. Transitions have **Curve
Templates**. The submenu opens as a grid of tiles (`EaseTemplateGrid`):

- the curve, with a dot running along it;
- under it a mark that travels as a value on screen would, over ticks at
  even times, close together where it is slow, as an animator's spacing
  chart has them.

All the tiles play once, together, as they appear, and the one under the
pointer goes on playing. They are Core Animation layers, moved by samples of
the same math that eases a keyframe, so the preview can't differ from the
result. With Reduce Motion nothing moves, and the ticks say how each goes.

SwiftUI's menus can't hold a view, so the submenu is made of plain items by
name, and `EaseTemplateSubmenu`, installed at launch, swaps in a menu whose
item holds the grid as the menu opens, and puts the list back as it closes.
A tile performs the list's own item. The list is under the grid as **By
Name**.

## Without a pointer

A view in a menu gets no keys. So:

- **By Name** is reached with the arrow keys, Option as with a click;
- with VoiceOver on the submenu stays the list of names, and Option, one of
  VoiceOver's own keys, isn't read;
- **Templates…**, beside the graphs' Ease and Handles…, or a button with a
  grid on it, in the Motion Designer's sidebar and under the Transition
  Designer's curve, opens the
  same grid as a popover (`EaseTemplatePopover`), which asks for the side,
  takes Tab, the arrows and Return, and stays open to try several;
- a lane's keyframe has the action "Choose an ease template", which opens
  that popover.

## Not yet

- **Bounce and elastic**: they need keyframes of their own between the two,
  which one bezier can't make. The Keyframe Designer's Overshoot covers a
  spring's.
- **Saving an ease as a template of one's own**, beside these.
