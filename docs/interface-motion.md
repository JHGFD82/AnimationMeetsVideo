# Interface motion

Status: **the stage is built**, and tested in the whole editor with real
clicks, but nobody has watched it on a screen yet: its timing and feel are
still to be judged. Each move below says whether it is built.

Short moves that show what a change did to the window: which way a tab
went, which clip a timeline was opened from, where a clip added from the
browser landed. They follow the rules in `Design.Motion`: nothing moves
that the person didn't cause, and nothing waits for a move to end.

## The moves

| Move | Shows |
| --- | --- |
| Panels turn | Which way a tab is from the one before, in the browser and the Effects Library |
| Timelines open | Which clip a nested timeline or pattern was gone into from, and back out to |
| Clips fly | Where a clip added from the browser without a drag went |
| Clips lean | That a dragged clip is picked up, and which way it goes |

## Rules

- **Under a third of a second** (`Design.Motion.stageDuration`).
- **The change comes first.** What moves is a picture over an interface
  that has already changed, so clicks, keys and VoiceOver are never held
  up.
- **Off with Reduce Motion**, and with **Show where things go** off in
  Settings, under Layout (`Design.Motion.allowsMoves`). The change is
  then there at once.
- **Only for what was asked by hand.** What the app does by itself
  (opening a tab to reveal something, undo) doesn't move.

## The stage

`MotionStage`, one for each editor window and in its environment, shows
the first three. Its view lies over the editor and under the designers'
cards, and takes no clicks. A move goes like this:

1. The action takes a **picture** of the part that will change
   (`picture(of:)`, AppKit's `cacheDisplay`) and begins a move with it
   (`begin(in:)`), so the window looks as it did.
2. It makes the change, which SwiftUI draws under the picture.
3. After that update (`afterUpdate`) it takes a picture of what is there
   now, and Core Animation moves the two (`StageMove.run`, `glide`).
4. The move ends, and the interface is there as it is.

A move that never gets to its end goes by itself after 1.5 seconds, so a
picture can't be left over the window.

Pictures rather than the views themselves, for two reasons. The system's
render server moves layers on its own, so a move stays smooth while the
main thread builds a timeline or loads thumbnails. And SwiftUI's
`rotation3DEffect` on a panel would turn lists, fields and scroll views
that are AppKit's underneath.

`TimelineView` tells the stage where its clips are (`clipPlace`), from
the frames it keeps for drags (`TimelineGeometryStore`). A clip scrolled
out of view has a landing at the side it is on (`ClipPlace.landing`).

## Panels turn

**Planned.**

## Timelines open

**Planned.**

## Clips fly

**Built**, and tested: a clip picked in the whole editor and added with
E flies (`BrowserFlightEventTests`).

Something added from the browser without a drag (its menu, E, VoiceOver's
action) goes on a new layer. Its thumbnail flies to the clip it became,
cut to the clip's shape on the way, and is seen through as it lands.

- `BrowserFlight` adds and runs the move; `FlightCard` is what flies.
- It sets off before the edit, toward the top of the video area, where
  new layers go: the edit and its redraw hold the main thread, while the
  render server goes on moving the card. Once the timeline has laid out
  the clip and scrolled to it, the card is steered there from wherever
  it has got to.
- What flies is a thumbnail made already, or without one (sound, a
  timeline) a card of the clip's tone. It was a picture of the strip,
  drawn from the window, which held the move back, as did waiting for
  the redraws.
- The strip is found by what it is of (`FilmstripMouseView.item`), its
  first row in view when it has several. With none in view, nothing
  flies.
- Of several clips added at once the first flies, to the first new clip.
- A clip that lands out of view is flown to at the side it is on.
- Adding again meanwhile starts another flight beside the first.
- Generators, shapes, patterns, and the clip bin don't fly.

## Clips lean

**Planned.**

## What it costs

- **The pictures** are the main thread's: the part of the window is
  drawn once for each. How long that takes hasn't been measured on a
  laptop.
- **The move** is a few textured layers, for the render server and the
  GPU. A 400 × 900 point panel at 2x is 5.5 MB a picture, held only while
  it moves.
- **Building what the change shows** is as it was without the move, and
  is the larger part: a move starts after it.

## Trying it

`MotionStageTests` and `ClipPlaceTests` run with the suite. With
`SNAPSHOT_DIR` set, the moves' suites also write pictures of them partway,
drawn by `CARenderer` (`LayerPictures`), since `CALayer.render(in:)`
leaves out turns in depth.

Each move has a suite that starts it in the whole editor with real clicks
or keys (`MovingEditor`, with `UI_EVENTS=1`). CI's Macs have Reduce
Motion on, so the harness turns the stage's moves on itself: a test of a
move that doesn't is a test without it.
