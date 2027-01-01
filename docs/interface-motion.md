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
- **The change waits for nothing.** What moves is a picture over an
  interface that changes at once, so clicks, keys and VoiceOver are never
  held up.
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
   now, and Core Animation moves the two (`StageMove.run`, `glide`). A
   turn and a flight are on their way by then, set off before step 2.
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

**Built**, and tested: a tab clicked in the whole editor turns the
browser (`PanelTurnEventTests`).

Picking a tab in the browser or the Effects Library turns the panel a
quarter, as a cube whose sides are its tabs: a tab further along comes in
from the right, one before from the left. Only what is under the tab bar
turns. The bar is what was clicked, and may be clicked again.

- `PanelTurn` changes the tab and runs the move, `CubeTurn` has the
  geometry, and `PanelCube` the layers: a `CATransformLayer` with the two
  pictures on its sides, each darker the further it is turned away.
- It sets off at the click, before the tab changes. Drawing the tab
  picked is most of what a click costs and holds the main thread, while
  the render server goes on turning the cube; a turn that waited for it
  read as a click unheard. The side coming round is as plain as an empty
  panel until that tab is drawn, and its picture then comes up on it. A
  tab that takes longer than the turn is there when it is drawn.
- The side in front stands exactly where the panel is, so the picture and
  the panel line up at both ends.
- Going back to the tab it came from partway turns it back from where it
  is. Another tab picked partway starts a new turn from the tab now
  shown.
- Tabs changed by the app (Show in Assets, the Pattern Designer leaving
  only Assets) don't turn.
- The inspector and effects list don't turn: their widths differ (280 and
  640 points by default), so the viewer would have to resize as they did.

## Timelines open

**Built**, and tested: double-clicking a nested clip in the whole editor
and going back by the breadcrumb both show it
(`TimelineOpeningEventTests`). A pattern's has no such test.

Going into a nested timeline (a double-click, or Open Timeline) opens it
out of its clip: its picture grows from the clip to the whole panel while
the timeline left draws closer and fades. Going back out by the
breadcrumb closes it into the clip again. A pattern does the same in and
out of its designer, on Done or Cancel.

- `TimelineOpening` runs both, `ZoomShape` has the shapes between, and
  `ZoomCard` the layers.
- The picture keeps its proportions and always fills its frame, whatever
  the clip's.
- Out of a timeline its clip is the one selected there, else the first in
  view. One scrolled out of view is closed toward the side it is on. With
  no clip (a new pattern cancelled), the change is only there.
- Timelines opened another way (the browser, Find All) don't move: there
  is no clip they come from.

## Clips fly

**Built**, and tested: a clip picked in the whole editor and added with
E flies (`BrowserFlightEventTests`).

Something added from the browser without a drag (its menu, E, VoiceOver's
action) goes to the playhead on the bottom layer, and an embedded timeline
on a new one. Its thumbnail flies to the clip it became, cut to the clip's
shape on the way, and is seen through as it lands.

- `BrowserFlight` adds and runs the move; `FlightCard` is what flies.
- It sets off before the edit, toward the playhead on the bottom layer of
  the clip's area (`MotionStage.startPlace`), or the bottom of the area
  where a new layer will be made; an embedded timeline's, toward the top
  left of the video area. The edit and its redraw hold the main thread,
  while the render server goes on moving the card. Once the timeline has laid out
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
- A clip that lands out of view is flown to at the side it is on, while
  its area scrolls to its layer.
- Adding again meanwhile starts another flight beside the first.
- Generators, shapes, patterns, and the clip bin don't fly.

## Clips lean

**Built**, and tested: a clip dragged with real events leans the way it
goes and ends upright where it should (`ClipBlockInteractionTests`).

A clip moved along the timeline leans into the move, its top ahead of its
foot, by the pointer's speed: some 7 points over a 40-point clip dragged
at 400 points a second, and 14 at the most. It stands upright again when
the pointer rests, when its edge snaps, and when it is let go.

Media dragged out of the browser or the clip bin leans too: the picture
under the pointer, and over a layer the clip drawn where it would land.

- This one isn't on the stage: the block is drawn leaning as it is
  dragged, by a transform (`ClipLean`). It follows the same setting.
- It is a slant. It was a turn in depth to begin with, which couldn't be
  seen: a clip is so low that its near edge grew by a point or two.
- Every clip has that transform all the time, as leaving it off until a
  drag would make the block anew and end the drag. So it is the one that
  raises a clip picked up, and not one more: as one more it made a zoom
  with 1,200 clips in view take about a quarter longer on CI's Macs.
- It leans about its middle, so its edges are as far out at the top as
  they are in at the foot, 7 points at most. Where it lands is shown as
  before, by the snap line and the timecode over the pointer, and snapped
  it is upright.
- Of clips moved together only the one under the pointer leans.
- A drag the system draws says nothing of its speed, and its picture
  can't be animated: `DragLean` works out both, and the picture is drawn
  again at each whole degree.
- Shapes, generators and timelines dragged by their names don't lean.

## What it costs

- **The pictures** are the main thread's: the part of the window is
  drawn once for each. One of the browser with thirty clips took 7 to
  21 ms on CI's Macs (the middle of seven, in two runs), and about as
  long at a Retina screen's size. How long it takes with a season of
  clips hasn't been measured.
  `UI_EVENTS=1 PANEL_TURN=1` for `PanelTurnProbe`, run alone, measures
  it, in the project at `AMV_PROJECT` if that is set.
- **The move** is a few textured layers, for the render server and the
  GPU. A 400 × 900 point panel at 2x is 5.5 MB a picture, held only while
  it moves.
- **Building what the change shows** is as it was without the move, and
  is the larger part: some 100 ms from the click for the browser's
  Timelines and 200 to 260 for its Assets, on the same Macs, no longer
  with a turn than without. So a turn and a flight set
  off before it, and only a timeline opening waits for it.

## Trying it

`MotionStageTests` and `ClipPlaceTests` run with the suite. With
`SNAPSHOT_DIR` set, the moves' suites also write pictures of them partway,
drawn by `CARenderer` (`LayerPictures`), since `CALayer.render(in:)`
leaves out turns in depth.

Each move has a suite that starts it in the whole editor with real clicks
or keys (`MovingEditor`, with `UI_EVENTS=1`). CI's Macs have Reduce
Motion on, so the harness turns the stage's moves on itself: a test of a
move that doesn't is a test without it.
