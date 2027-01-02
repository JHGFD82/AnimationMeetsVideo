# Timeline view

Status: **implemented**: zooming and scrolling, the ruler, the playhead,
and moving and trimming clips on the frame grid. The placement rules, the
viewport math and the ruler and beat grouping are unit tested. The view
itself has been checked in offscreen renders, and a clip block's clicks,
drags and Escape with real events in a test window
(`ClipBlockInteractionTests`); it has not been driven on screen with a
trackpad. Looping clips (the Loop tool, and what the other tools do to a
looped clip) is built and tested, but not yet tried by hand
([clip-loop.md](clip-loop.md#left-to-do)). What is not built is listed under
[Not implemented yet](#not-implemented-yet).

The timeline sits under the browser, viewer and inspector and spans the
full width of the window: a label column on the left (layer number and
name, and its volume row when shown), and the track area on the
right with the ruler across its top. The Effects Library (effects and
transitions in tabs, [effects.md](effects.md#the-effects-panel)) takes the
right end when its button in the header is on. The inspector and the
effects list are tabs of the area beside the viewer.

The timeline is as tall as the person makes it with the grip between it and
the viewer, whatever its layers need; it remembers that height. Under the
ruler it is split into three **areas**, top to bottom:

- **Video**: layers with pictures (`LayerKind.video`).
- **Sound**: dialogue and effects (`.sound`), including sound detached from
  video.
- **Music**: the score (`.music`). Nothing goes here unless the person
  drops or drags it here: audio files go on Sound layers by default. Only
  clips on Music layers are analyzed for beats (see
  [beat-detection.md](beat-detection.md)).

Each area has a title bar with its name and layer count, and scrolls its
layers on its own. Dragging the title bar of the sound or music area moves
its boundary with the area above, trading height between the two. The grip
above the timeline resizes every area in proportion; clicked rather than
dragged, it opens the clip bin ([clip-bin.md](clip-bin.md)). Neither changes how
tall a layer is: a bigger area shows more layers. Layer height is each
area's own vertical zoom (see [Zoom and scroll](#zoom-and-scroll)).

A single layer is resized by dragging the line under it **in the layer
names column** (never in the track area, where a drag moves clips).
With **Option** every layer of that area goes to the new height, and with
**Option-Shift** every shown layer does. A layer sized on its own keeps a
scale of its area's height (`layerScales`), so zooming the area keeps it
in proportion; sizing all of an area's layers drops their scales. With
VoiceOver the line is adjustable in steps of 8 points.
**View Options** has a checkbox per area that hides or shows it, and a
layer height slider for each, and a switch for the marks of where songs
are sung ([project-music.md](project-music.md#where-the-singing-is)). The layout (`TimelineAreaLayout`) is kept in
the app's defaults. Under each area's layers, the rest of the area (at
least a slim row) is empty space, a step darker than the ground the layers
lie on, which ends in a shadow on it (`LayersGround`). It takes drops onto
a new layer of that kind (see "Past the last layer"). Under the areas is
the scrollbar (shown only while zoomed in).

Importing a file only adds it to the browser. It reaches a timeline when
dragged there (whole assets, scenes, or a range; several go back to back
in the order dragged), or from **Add to Timeline** in its menu. Dropped on
a layer that takes all of it, it lands as a clip moved there would
(`addPieces(_:intoLayer:in:at:)`, by the same `insertion` rule as a move):
inside a clip it goes to that clip's nearer edge, and the clips from there
on move right just far enough to make room, shown moving while the drag is
over the layer. Clips tied to the music never move for it: it takes a gap
beside them, and a layer without one there doesn't fit it;
dropped anywhere in an area below its layers, an empty area included, it
gets a new layer of that area's kind below the others, and dropped on an
area's title bar one above them; anywhere else, where it doesn't fit,
or on a layer of the wrong kind, it gets new layers of its own default
kinds, one per kind, so sound and pictures dragged together land as one
run across two layers (`addPieces(_:intoTimeline:at:kind:end:)`). Other
than below the layers, new ones go at the top of their area. **Add
to Timeline** acts as a drop at the playhead on the bottom layer of the
clip's area, and makes its new layers at the bottom (`addAtPlayhead`; see
[browser.md](browser.md#dragging)).

A layer made for media is scrolled to, down its area, and if it was out
of view its whole row is lit up for a moment (`NewObjects.showMediaLayer`):
a still that fit no gap went on a layer over all the others, above what was
scrolled to, and hid the edit under it with nothing to say so. The
timeline stays where it is sideways. Out of view is less than half of the
row showing (`AreaWindow`). Clips added at the playhead are scrolled to on
any layer, old or new, and a new one is lit up by the same rule
(`NewObjects.show(layerAddedTo:newTo:)`).

### Clips out of view

Where clips play on layers scrolled out of view, a thin bar runs along the
edge of the area they are past, at their times (`HiddenClipsEdge`): along
the top for layers above, the bottom for those below. So a clip covering
the edit from a layer out of sight shows, and where. Hovering names the
clip; a click selects it, scrolls its area to it and lights it up. Where
several are hidden at one time, the bar is the nearest layer's clip; going
to it leaves those further off marked.

The bars are plain: titles and effects are often above the layers in view
on purpose, and a warning that is nearly always there is no longer read.
Whether a hidden clip covers the picture isn't told apart. They mark clips
that are off and layers that are hidden too. Only the bars take clicks, in
the 8 points next to the edge.

**Playback > Go To > Clip Out of View Above** and **Below** do the same for
the clip at the playhead, and VoiceOver has an action for each of the ten
nearest.

Dragged over the layer names, media from the browser or a clip already on
the timeline lights up a translucent zone in the area's hue saying what a
drop there makes: **New Video Layer** for pictures, or for sound the column
split into **New Sound Layer** above **New Music Layer**, the half under
the pointer lit brighter. Media dropped there goes on the new layer at the
playhead. A clip dropped there keeps its time (`moveClipToNewLayer`). The
browser notes the first asset a drag carries as it begins
(`MediaDragPayload.draggedAssetID`), since the drop target can't read the
payload until the drop.

### Past the last layer

A clip dragged below an area's last layer, or above its first, goes onto a
new layer there at the time it was dragged to (`NewLayerPlace`: a kind, and
the top or bottom). Its own area does this and any other that takes it:
that is also how detached sound goes from the Sound area to Music.

An area as tall as its layers, as the Video area is to begin with, has no
room below them: there the title bar under it takes the clip instead, and
the layers move up to show the row that opens.

The edge of the layers (`LayerEdge.swift`) holds first. For about half a
row it stretches a little against the pull, the clip staying on the
outermost layer; then it gives way to a dashed row saying **New Video
Layer** (or Sound, or Music), with the clip drawn on it. Let go there, the
layer is made. Let go sooner, or brought back, the clip makes none and the
edge springs shut with a bounce. Above the first layer the pull is on the
area's title bar (for the first area, the ruler over it too), and the
layers part from the top to make the room; only with the area scrolled to
its top, since otherwise the first layer isn't there to pull.

The edge holds however far it is pulled when a new layer would change
nothing: the clip is all there is on the last layer that way
(`Timeline.gainsLayer`). An adjustment clip gets none at the bottom, where
it would have nothing to adjust. Copying with Option makes one either way,
since the clip stays. Shift keeps a clip on its own layer.

Clips picked together go past the edge together, those furthest that way
onto the new layer (`LayerShift.newLayerAt`). From the keyboard, ⌥↑ on the
first layer and ⌥↓ on the last make one. Media from the browser has no
layer to stay on, so held below the layers or over the title bar it opens
the edge at once. Text, shapes and files from the Finder dropped below the
layers get their layer at the bottom too, without the edge showing it.

The bounce is a `CASpringAnimation` on the edge's own layers
(`LayerEdgeBand`), and what follows the pointer is kept in
`LayerEdgeModel`, apart from the timeline's state, so a drag doesn't build
the timeline again at every move. With Reduce Motion the row is there and
gone at once. `LayerEdgeDragTests` drives it with real events.

## Layers

Every layer has a kind (`TimelineLayer.kind`, saved as `kind`), which is
the area it sits in. Clips with pictures only go on video layers, and clips
of sound alone (audio files and detached sound) only on sound or music
layers; moves and drops onto the wrong kind are refused. A project
whose layers have no kind won't open. Audio clips on music layers are
drawn in a greener tone than sound.

A layer is named after its kind and numbered among layers of that kind
from the top ("Video 2", "Music 1"), so the names follow the stack as it is
reordered. Double-click the name to give it a custom one, which is saved as
the layer's `customName`; clearing it brings the default back.

A layer's header menu has **Color**, which gives every clip the layer has
now one color (the layer keeps none of its own: a clip put there later
keeps whatever it has), and **Clear Layer**, above **Delete Layer**,
which deletes every clip on the layer as one undoable edit and keeps the
layer with its name, kind, height and sound. Clear Layer asks nothing,
and is held back on an empty layer and on one with a clip open in the
Motion Designer. See [bar-colors.md](bar-colors.md).

**Remove Unused Video Layers** (or Sound, or Music) deletes the empty
layers of one area as one edit, the area right-clicked: its title bar, a
layer's name or the empty space of its tracks. An empty layer that masks
another, or that an adjustment clip reaches down to, is kept, since the
picture would change without it (`Timeline.unusedLayers`).

Dragging a layer's header (its number and name) up or down reorders the
layers of its area; a line (`InsertionLine`) shows where it will land, and
it goes there on release (`moveLayer(_:in:toPositionInKind:)`). With
**Option** held the pointer shows a plus and a copy of the layer, its
clips and sound effects with new IDs and its name followed by "copy",
goes there instead, the layer staying put (`duplicateLayer`). Held near
the top or bottom of its area, the drag scrolls the area, and what it
scrolls counts toward where the layer lands. **Move Layer Up/Down** in
the header's menu step it one place among its kind. Layers of other kinds
keep their places in the stack, which still sets the order video layers
are composited in.

## Zoom and scroll

The track area scrolls itself sideways instead of sitting in a horizontal
scroll view, so a zoom can change the scale and the scroll offset in one
step. `TimelineViewport` holds both. The scale is either "fitted" or a
number of points per second. It is not stored relative to the fit, so a
drop that makes the timeline longer does not rescale the clips on screen.
The one exception: when a drop or move leaves a music clip as the only
clip on the timeline, the view fits the timeline to it, so a song dragged
into an empty timeline is shown whole. Deleting everything else around a
song does not.

- The track area spans the timeline plus a little room after its end (5%,
  at least one second) to drag clips into. The ruler shades that time.
- Clips too narrow on screen to press (under 6 points) are drawn together
  (`ClipSlivers`), so a timeline of hundreds zooms as smoothly as a short
  one. The one under the pointer, the selected one and those beside them
  are whole blocks, with all a clip does; with VoiceOver on, all are.
  Linked audio blocks are drawn together under 24 points
  (`LinkedAudioSlivers`), with their sound but no label.
- Fully zoomed out, that whole span fits the window. Fully zoomed in, one
  frame is 80 points wide.
- **Pinch** on a trackpad, or **Option-scroll**, zooms time about the
  pointer: the moment under the pointer stays under it.
- **Zoom edges.** Every zoom in the editor (the timeline's time and
  layer height, the keyframe graph's time and values, the Beat Match
  waveform) has the same edge (`RubberBandZoom`): pushed past its
  farthest or closest, the view squeezes or stretches toward the pointer
  instead, against more resistance the further it goes, up to a fifth.
  A pinch holds the stretch until it lets go; a zoom slider stops at
  the limits, and a zoom button, key, menu command or Option-scroll
  springs back a moment after
  the last push, so a hard stop still answers. Zooming back takes up the
  stretch before the view zooms again. With reduced motion it simply
  stops. The zoom sliders stop at their ends, as sliders do.
- **Scroll edges.** Scrolling past the start or end does the same on
  every axis that zooms (`RubberBandScroll`): the timeline's tracks, the
  Beat Match waveform and the keyframe graph's time slide a little way on
  against growing resistance, never more than 8% of the view (60 points at
  most), so it reads as an edge as the zoom's does. They spring back
  as the fingers lift; a swipe's glide that reaches an edge bounces once,
  at once, and the rest of the glide is let go; a mouse wheel springs back
  a moment after its last click (`ScrollInputPhase`). Axes
  that don't zoom don't bounce: Beat Match has no vertical bounce, and the
  graph's values scroll without an end. The timeline's areas scroll up and
  down in system scroll views, which bounce on their own, as layer height
  zooms.
- **Option-pinch**, or Shift-pinch, zooms **layer height** in the area
  under the pointer, and only there. Layer height is also a slider per
  area in the view options. The way the fingers lie doesn't choose the
  axis: asking for their positions (`allowedTouchTypes`) has AppKit look
  for the view under them through the whole window, which was nearly half
  of the hit testing in the app's CPU reports (`TimelineInputMonitor`).
- The timeline's header has two **zoom sliders**: time (the arrows across)
  and layer height (the arrows up and down). The height slider zooms every
  shown area's layers by the same ratio, so areas keep their heights
  relative to each other; near the ends of the range the differences
  shrink, so the slider's ends make every area shortest or tallest
  (`setShownLayerHeightFraction`).
- The **zoom buttons** in the timeline's header, the **-** and **=** keys
  and the time zoom sliders zoom about the playhead. The
  playhead stays where it is on screen, or comes to the middle if it was out
  of view. The slider moves the zoom by the same ratio for each step.
  **\\** (or **Fit to Window**) fits the timeline again.
- Sideways trackpad scrolling, Shift-scroll on a mouse wheel and the
  scrollbar under the tracks scroll in time. Plain vertical scrolling moves
  through the layers of the area under the pointer. The ruler stays at the
  top.
- Editing a clip's Time settings changes the timeline's length, and a
  fitted view would rescale with it (enormously, for a crawling clip). A
  time edit instead pins the zoom the view had; **Fit to Window** fits it
  again.
- **The names column** is resized by dragging its right edge
  (`NamesColumnHandle`): one width for the names alone (150 points to
  begin with) and one for while a layer's volume or parameter rows show
  (300), both kept between launches (`NamesColumnWidths`). Its widening
  or narrowing, by a drag or by rows showing, leaves every
  moment where it was in the window: the tracks scroll by as much as the
  column moves, and a fitted timeline keeps its scale as a zoom while the
  column is wide, so narrowing brings back the fit
  (`TimelineViewport.keepingPlace(asLeftEdgeMovesBy:)`). Widening with
  the tracks at the start puts the first moments under the column.
  Narrowing with the tracks scrolled less than the column narrows would
  need a scroll before 0:00, so the difference is left as empty room
  before the start (`leadIn`): nothing moves, and nothing is drawn there.
  It shrinks as the tracks are scrolled right and is gone once they pass
  the start; fitting, switching timelines and zooming out to the fit
  clear it. The scrollbar counts it as part of the span while it lasts.
  A timeline fitted beside a wide column that narrows is left smaller
  than the fit in the same way. A drag of the edge sets the column's width and
  the tracks' scroll in one step (`TimelineViewportModel.namesColumnMoved`),
  so no frame shows one moved without the other.
  Presses and drags are measured from the column's right edge
  (`TimelineGeometryStore.namesColumn`), whose width is noted apart from
  the areas' frame: the frame isn't reported again when only the column
  changes, and a width noted with it put the playhead 150 points off the
  pointer until something else resized the areas.
- Zoom and scroll are view state: they reset when switching timelines and
  are not saved.

### Zoom controls

**Built.** Every view with a timeline of its own zooms with the same
controls as this header, in the same order: a time zoom slider
(`ZoomSlider`: the arrows across, then a mini slider, even in ratio,
`ZoomScale`), then zoom out, zoom in and fit. The scene splitter, the
Beat Match panel and the motion designer use `ZoomControls`; the keyframe
graph editor has a value slider (the arrows up and down) and a time
slider along its bottom, with Fit. Panels that take typing (Beat Match,
the motion designer) zoom with ⌘- ⌘= ⌘0; the timeline and the scene
splitter with - = and \\.

The Tape Scrubber is the main timeline's alone: no other view has a dial
(the graph editor's zoom dials were replaced by these sliders).

### Tool tones

**Built.** The other timelines share this one's ruler, playhead and zoom
controls, and each is set apart only by a tone (`Design.ToolTone`): a
glyph at the start of its header (`ToolGlyph`) and a hairline along the
top of its time area (`toolEdge`). The tone is the clip tone of what the
tool shapes, keeping to "hue means category": the scene splitter is
video's violet, Beat Match music's green, the motion designer graphics'
amber and the graph editor adjustment's magenta. The main timeline has
none.

## Ruler

Ticks are grouped by whole frames. Every step splits a second into a whole
number of frames, or is a round number of seconds:

| Frame rate | Steps within a second, in frames |
| --- | --- |
| 24 (and 23.976) | 1, 2, 4, 6 (a quarter second), 8, 12 (a half second) |
| 25 | 1, 5 |
| 30 (and 29.97) | 1, 2, 5, 6, 10, 15 (a half second) |

Above a second the steps are 1, 2, 5, 10, 15 and 30 seconds, then minutes.
Labels go on the smallest step that is at least 80 points wide, with a
taller tick halfway and short ticks on the smallest step that divides the
label step and is at least 6 points wide. When labels are closer together
than a second, a minute or an hour, the labels on whole seconds, minutes
or hours stand out: brighter, heavier for each larger unit, and with a tick
the full height of the ruler. Labels are compact timecode
(`seconds:frames`, with minutes and hours added when needed), counted in
whole frames so NTSC rates line up with the timecode readout.

Beat markers (see [beat-detection.md](beat-detection.md)) are grouped in
the same spirit: once they would be closer than 10 points, only every 2nd,
4th, 8th… beat is drawn.

### Frame grid

Zoomed in far enough to tell frames apart, faint lines run down through
the areas on every frame (`FrameGridOverlay`, under the beat lines). They
fade in between 6 and 16 points a frame rather than appearing at once,
and lines on whole seconds are a little stronger than the rest.

A cut goes on a frame, so a beat that falls between two frames can't be
cut on exactly. The beat's line through the areas so stands on the frame
the beat goes on (see [Snapping](#snapping)), where the cut goes, and a
faint wash in the beat colour runs from it to the beat itself: it shows
which way, and by how much, a cut snapped to the beat sits off it, so one
can choose that frame or the one on the beat's other side. A beat within a thousandth of a frame of one has no
wash. Only the beats drawn at the zoom get one.

In the ruler, such a beat's tick is a triangle rather than a line
(`BeatMarkerOverlay.tickShape`): upright on the frame it goes on, its
tall side in line with the beat's line below, and its slope running down
to a point on the ruler's foot at the beat. The tall side is where to cut;
the point only says where the sound is, and is seen at any zoom where the
two are a point or more apart. A beat on a frame, or nearer one than that, keeps its straight
tick.

## Playhead

The playhead is a yellow line through the track area with a yellow tab at
its top, in the ruler, as in Final Cut Pro (`Design.playhead`). Clicking or
dragging in the ruler moves it (held near either edge of the tracks, the
timeline scrolls and the playhead goes on with it, as a dragged clip
does), and so does a click in the tracks, on a
clip or in empty space, as in Final Cut: the click still selects the clip
or nothing, and the playhead goes to where it was. Only a click moves it
there: drags on the layers (moving, trimming, a lasso) stay free for the
tools, and so do clicks with ⌘, ⇧ or ⌃ and the blade's. The press and its
release are watched by the lasso's monitor (`TimelineView.lassoMonitor`),
which takes no events. It lands on frames, snaps as scrubbing in the ruler
does, and stays within the timeline.

While playing, only the playhead line and the timeline's timecode follow
the player. The line runs on the player's own clock: it sits in an
`AVSynchronizedLayer` bound to the player's item, with one linear Core
Animation across the timeline, so it moves on every display frame and
stays with play, pause and seeks without any view being redrawn
(`PlayheadRail.Following`). The animation is replaced only when the zoom,
scroll or player item changes. While a loop plays, whose turns go on in
another player, it is placed on each display frame instead, by the time of
the player playing then (`Following.isLooping`). The rest of the editor reads the parked
playhead, which catches up when playback stops, so playback doesn't
redraw every layer on every tick. It stops on a frame, the one the viewer
shows, so the line, the timecode and where edits land agree
(`PlaybackModel.frameRest`). The
values shown in property rows and the inspector hold still while playing
for the same reason. What acts at the playhead acts where playing is,
on its frame: paste, ⌘B, easing at the playhead, a new shape, scenes
dropped on the new-layer place and a take's start
(`TimelineView.playheadTime`, from `PlayheadState.actionTime`).

Scrolling and zooming redraw only the tracks: the zoom, the scroll and
their rubber bands are kept in `TimelineViewportModel`, which only
`TimelineTrackSurface` and the views it hands the viewport to read, so the
header and the rest of `TimelineView` aren't built again for each step.
Each layer's row builds only the clips in view or nearly, and those being
moved, so a long timeline zoomed in costs what is on screen, as does a
tall stack of layers: a row scrolled out of its area's view up or down
keeps its place and builds no clips (`LayerClipRow.isNear`). A clip the
view doesn't cut isn't drawn again as the timeline scrolls. What the rows
compare and what edges snap to are worked out once per edit
(`TimelineDerivedCache`), not on every redraw.

Zoomed in, the view **follows the playhead** while playing: each time the
playhead runs off the edge of the view, the view turns a page so it is
just inside the left edge again (and starting playback with the playhead
out of view brings it into view). The player reports the playhead
reaching the right edge with a boundary time observer, and seeks with
its time-jumped notification, so following needs no per-frame check. The view options can turn this off.
The rows build only the clips in view, so turning a page would build a
whole view of them at once, and the picture stood still for as long as
that took. So the next page's are built while playing goes toward it, a
few every tenth of a second, over the first 70 % of the time left
(`TimelinePageAhead`), and the turn finds them there. Those too narrow
for a block of their own are drawn together, and aren't built ahead.
`PageTurnProbe` measures it.
Moving the playhead from the keyboard scrolls it to the middle when it
lands out of view.

Each timeline **keeps its place**. Opening another timeline (from the
browser, the header's menu, or into and out of a nested one) stops
playing, and the timeline opens as it was when it was last open:

- at the playhead it had, which the viewer shows: where playing had
  reached, if it was playing, held back to the timeline's end if an edit
  since shortened it;
- zoomed and scrolled sideways as it was, and each area of layers
  scrolled down as it was (once its layers are laid out);
- with the clip or transition selected then, so the inspector and the
  effects panel show it again, if it is still there.

A timeline not opened before starts at 0, fitted to the window, at the
top of each area, with nothing selected. Find All opening a timeline on a
clip shows that clip instead (`TimelineClipFocus`).

The editor surface keeps the playhead and selection, and the timeline its
zoom and scroll, in the window's `TimelineViewMemory`. The project window
saves it in the package, with the timeline open, as `view-state.json`
apart from `project.json` (see [project-package.md](project-package.md),
"View state"), so reopening the project comes back to the same timeline
in the same place, and moving around never counts as an edit. A second
window on one timeline, or a second display's own timeline, keeps its
own for as long as it is open.

### Skimming

While a dialog is open over the window (New Timeline, Timeline
Settings, an alert), the window behind it takes no pointer input at all:
no skimming, hovering, scrolling or clicks (`WindowInputBlock`), and a
skim under way when it opens ends.

With **Skimming** on (the default; it is switched in the timeline's
view options, the Playback menu or the Settings window's Timeline tab),
moving the pointer over the track area or the ruler while paused shows
the frame under it in the viewer, on the nearest frame, and the playhead
stays where it is parked. A red hairline with no tab, Final Cut's
skimmer (`Design.skim`, which the blade's line also uses), marks the
frame skimmed (`TimelineSkimLine`). A grain of the mix plays at each
frame, as for moving the playhead (docs/audio.md, "Scrubbing"), unless Scrub Audio
is off. Leaving the tracks, moving over the names column, turning
skimming off, or the window losing the keys (another window clicked, or
the app left) takes the viewer back to the playhead.

- The pointer is read by the timeline's input monitor
  (`TimelineInputMonitor`), which watches mouse-moved events without
  taking them; a drag sends none, so dragging clips or the playhead
  doesn't skim. Skimming waits while playing or tape scrubbing.
- `PlaybackModel.skim(to:)` seeks the player through the same queue as
  the playhead (one seek at a time, the newest move next, roughly while
  it moves fast and exactly once it rests: see rendering.md, "Rough, then
  exact") without
  touching the parked time; the player's time-jumped ticks are ignored
  until it is back at the playhead, so a skim never moves it.
- Moving the playhead (a click in the ruler, a drag, the keys) ends the
  skim. Space while skimming moves the playhead to the frame skimmed to
  and plays from there.
- Tested in the editor as the app hosts it, with mouse-moved events
  sent through the application (`TimelineSkimmingTests`), and the
  model's side on its own (`PlaybackSkimTests`).

### Moving the playhead from the keyboard

- **← / →** step one frame; with Shift, ten. Stepping pauses playback.
- **↑ / ↓** go to the previous or next edit: any clip's start or end, or
  the end of the timeline.
- **Home / End** go to the start and the end.
- **⌘B** splits the selected clip, or the clips picked together, at the
  playhead, as Final Cut's Blade; with nothing selected, every clip the
  playhead is in. **⇧⌘B** splits every clip the playhead is in, on every
  layer (Blade All). Both cut at the playhead, never at the skimmer, so
  clicking where to cut and pressing the key cuts there wherever the
  pointer has gone (`Timeline.clipsToSplit`).
- **, / .** nudge the selected clip a frame earlier or later; with Shift,
  ten. A nudge follows the same rules as dragging. Clips picked together
  are nudged together, each on its own layer.
- **⌥↑ / ⌥↓** move the selected clips up or down a layer, as in Premiere,
  keeping their times (see "Selecting several clips"), and past the last
  one onto a new layer (see "Past the last layer").

These keys are left to a list or other control that has the keyboard (the
browser's Clips list uses the arrows), and to text being typed. All of them, and
the timeline's other keys (tools, snapping, zoom, Delete), are listed in
the **Playback**, **Clip**, **Timeline** and **View** menus and in
[accessibility.md](accessibility.md). The menus show a key without Command
but don't take it, since a menu shortcut would take it from a text field
([menu-bar.md](menu-bar.md), "Keys").

The menus offer an item only when it would do something there
(`TimelineMenuState`): the nudges and Turn Off with clips selected (Earlier
not for a clip at the start), a split where the playhead is in a clip it would cut, the
steps, jumps and Go To > Start or End with somewhere to go, Zoom In short
of the closest zoom and Zoom Out and Zoom to Fit while zoomed in. Turn
Off says what it would do: **Turn Clip Off**, or **Turn Clips On** when
every clip picked is off. While playing, the menus follow the playing
time, checked once a frame, so a split or jump is offered only where it
would act then too; the menu bar is rebuilt only when an item turns on
or off.

The **Clip** menu (`ClipCommands`) also has what a clip's own menu does to
the clips selected, or picked together: mute, color, moving them across
layers, speed, frame blending, shutter, how sound plays at other speeds,
Detach Audio and Put in New Timeline (`ClipMenuState`, `ClipActions`).

The **Design** menu (`DesignMenuItems`) opens each designer on
what is selected, by the rules of the items in a clip's own menu
(`DesignTargets`): the **Motion Designer** on a clip or several on one
layer, the **Keyframe Designer** on the control selected in the effects
panel or the clip's first, the **Mask Designer** on a clip with a
picture, the **[Text Designer](text-designer.md)** on a clip with text,
the **[Shape Designer](shape-designer.md)** on one with shapes or paths,
the **[Waveform Designer](waveform-designer.md)** on one with a Waveform,
the **[Color Designer](color-designer.md)** on one with a picture,
the **[Transition Designer](transition-designer.md)** on the transition
selected or one the clip has,
**Beat Match** on a Music clip's song, and **Edit in Pattern
Designer** on a pattern's clip. **New Pattern** is there as in the File
menu. An item with nothing to open on is dimmed, its help saying what to
select, and the menu rests while a designer is open.

## VoiceOver

Clips, layers, the playhead, sections, keyframes and joined transitions
are all reachable with VoiceOver, with actions for what dragging does a
frame at a time. See [accessibility.md](accessibility.md).

## Sections

A slim lane under the ruler holds the timeline's **sections**: named
stretches of time such as "Intro" or "Epilogue" (`TimelineSection`,
`TimelineSections.swift`). They're labels for parts of the edit, and they
also set the timeline's length: it runs to the end of its last clip or
last section, whichever is later. Past the last clip a section plays and
exports as black, so a timeline can be made longer than its footage (a
hidden track holds one frame of a source stretched over that time, since a
composition otherwise ends with its last media).

- Double-click empty space in the lane to make a section five seconds
  long (dragging across empty space no longer draws one, which happened by
  accident). A new section is named "Section N" and its name opens for
  typing at once; Escape there takes the new section away again.
  Making and naming it are one undo step ("Add Section “Chorus”"), and
  one taken away with Escape leaves none, so Undo never brings back a
  section that was never kept.
- Each undo step for a section names it, so the Edit menu says which
  one Undo brings back: Delete, Rename, Move or Resize Section “Chorus”.
- Double-click a section (or use its right-click menu) to rename it, as
  with a file: the name is selected, Return or a click anywhere else saves
  it, Escape cancels, and leaving it empty keeps the old name.
- The sections button in the timeline toolbar (or the view options) shows
  or hides the whole row.
- Drag a section to move it and its edges to resize it. A line
  (`InsertionLine`) marks where a moved section will start. **Option-drag**
  a section to copy it: the pointer shows a plus, the section stays, and a
  dashed copy with its name and length shows where it will land
  (`resolvedSectionCopy`): in the stretch between sections under its start,
  or, dropped inside a section, in the stretch on the nearer side of it
  (else the other), cut short to fit. The copy is selected.
- Click a section to select it, then Delete removes it (also in its menu).
  Selecting a section clears any clip or layer selection.
- **Several sections** are picked as clips are, and with them:
  Command-click, Shift-click for the run between, or a lasso, which begins
  in the lane's empty space as in the tracks'. Dragging one of them moves
  all that is picked by as much, clips too, stopping where the first of
  them meets a section that isn't picked or the timeline's start
  (`EditingProject.moveClips`); **,** and **.** nudge them, **Delete** and
  the menu's **Delete Selection** delete them, and **Color** and **Follow
  Music** set every section picked. Each is one undo step. ⌘A picks clips
  only; Cut, Copy and Duplicate take only the clips picked, and
  Option-drag copies only the section dragged.
- A section or its edge held at the side of the tracks scrolls the
  timeline, as a clip does.
- Its menu's **Color** gives it a color of its own, or Default its
  bronze back ([bar-colors.md](bar-colors.md)); a copy keeps it.
- Its menu's **Follow Music** ties it to the song in it, so it moves when
  the song does; **All Sections Follow Music** sets every section of the
  timeline at once. Off to begin with, unlike a clip's: a section can as
  well mark a part of the edit. A new section follows where all the others
  do, and a copy as its original does. One that follows has a note before
  its name, faint while no song plays in it. See "Following the music".

Sections land on frames, are at least a frame long and never overlap:
moving or resizing one stops at its neighbors, and a new one is cut short
by the next. With snapping on their edges snap like everything else, and
other edges snap to them. Section names don't affect the picture, so
renaming doesn't rebuild playback. They're saved in `project.json` under
each timeline as `sections` (`id`, `name`, `start`, `end`, `color`
as `"#RRGGBB"` when it has one, and `followsMusic` with `music`, as a
clip's, when it follows the music), left out while a timeline has none.

## Markers

A **marker** is a moment put there to line things up with
(`TimelineMarker`, `TimelineMarkers.swift`). **M** puts one at the
playhead, while playing too, on what is selected
(`TimelineView.markerOwners`):

| Selected | What M marks |
| --- | --- |
| A clip, or one of its transitions | The clip |
| Clips picked together | Each of them the playhead is on |
| A section | The section |
| A layer, by its header | Its clip at the playhead |
| Nothing, or the loop region | The timeline |

M again on the same frame takes the marker away. With several clips, it
first fills in those without one, and only when all have one takes them
away. When the playhead isn't on what is selected, M marks nothing and a
note says why.

- **The timeline's** markers are flags along the foot of the ruler, with
  a faint line down the tracks. They stay at their time.
- **A section's** are flags in it and move with it. They are kept from the
  section's start; dragging the start edge leaves them where they are on
  the timeline.
- **A clip's** are flags along its top. They are kept in its source's
  time, as keyframes are, so they stay on their picture as the clip is
  moved, trimmed, retimed or slipped. One on footage trimmed away is kept
  and shows again once it is back. Split, both halves keep them all and
  each shows its own side's. Detached sound and freeze frames have none.

A flag clicked takes the playhead to it; dragged, it moves within what it
is on, on frames, snapping (Escape puts it back); double-clicked, it is
named. Its menu has Go to Marker, Rename and Delete. **⇧M** goes to the
next marker on anything and **⇧⌘M** to the one before. **⌥, / ⌥.** move
the marker at the playhead a frame, ten with Shift, the playhead going
along (with the Retime and Loop tools those keys are the tool's). They are
in the Timeline menu, and the jumps in Playback > Go To.

Edges and the playhead snap to every marker (see "Snapping"). The graph
editors and the Keyframe Designer show the timeline's, its sections' and
their own clip's markers in the time row and down the plot, and a dragged
keyframe snaps to them; so do the effects panel's lanes, which the Mask
Designer shows, and the Motion Designer
([motion-designer.md](motion-designer.md#beat-markers-and-snapping)).
There they are only shown: they are put, moved and named on the timeline.
The other designers show them too ([In the designers](#in-the-designers)).
Beat Match works on a song, not on the timeline, and shows none.

Markers play and draw nothing, so changing one doesn't rebuild playback
(`CompositionKey` leaves them out). They're saved as `markers` (`id`,
`time`, and `name` when there is one) under the timeline, section or clip
they are on, left out while there are none.

## In the designers

A designer shows its stretch of the timeline as the timeline does, with
the timeline's own parts (`UI/EffectDesigners`): the ruler with its
timecodes, the loop bar, the markers, the beats and the playhead, which
is the same yellow line and tab and runs on the player's clock too. It has
one such timeline and no second beside it. Under the loop bar is the clip,
with the clips either side of it on its layer faded (`DesignerClipLane`).

- **Designers with keyframe lanes**, as Text and Shape: over the lanes, at
  their zoom, so that a keyframe is under its time
  (`DesignerLaneTimeline`). Shape and Color, which have more beside the
  settings, keep it there with nothing picked too (`DesignerIdleSettings`).
- **The other designers of an effect**: a strip under the bar with the
  clip along it, and a little of the timeline either side
  (`DesignerTimeStrip`).
- **Transition**: the same over the curve, which is drawn along it, with
  at least half a second either side (`TransitionCurveChart`).
- **Keyframe, and the graph editors**: over the graph's own time row,
  which may be bent by a retimed clip, so there the playhead is placed on
  each display frame rather than by one animation (`PlacedPlayheadRail`,
  `GraphBeats`). The effects panel's lanes, which the Mask and Text
  Designers show, have it the same way.
- **Motion** has lanes of its own
  ([motion-designer.md](motion-designer.md#the-panel)).

A click or a drag along the ruler moves the playhead. With it clicked, the
left and right arrows move it a frame, ten with Shift, and VoiceOver
adjusts it as the playhead.

Each clip shown has its **render bar** along its bottom edge while some
of it is still to be rendered, as on the timeline
([rendering.md](rendering.md#render-cache-implemented)): on the row of clips, in the
Motion Designer on its footage, and in the Keyframe Designer on its clip,
in a row over the graph that is placed by the graph's own time
(`GraphClipRow`). The Pattern Designer's timeline is the
editor's, with its bars. Beat Match works on a song, which isn't
rendered.

The playhead **stays inside the clip** while a designer works on one,
however it is moved: the ruler, the arrows, Home and End, the viewer's own
controls, VoiceOver, or playing, which stops on the clip's last frame and
starts over from its first. Opening a designer brings it inside. Past the
clip there is nothing of what the designer changes to see. The player
holds it (`PlayheadHold`, `PlaybackModel.hold(playheadTo:)`), so no way of
moving it has to know, and a loop region that runs on past the clip turns
back at its end.

| Designer | Where the playhead may be |
|---|---|
| Mask, Text, Shape, Waveform, Color | The clip's frames |
| Keyframe | The clip's frames and the first one after, which its graph shows for a move that goes on into the next clip; anywhere on the timeline with [Past Clip Ends](keyframing-effects.md#past-the-clips-ends) on |
| Transition | The clip's frames and all the curve's chart shows, since a transition runs over two clips |
| Motion | The designer's window, past the clips, which can be made longer there |
| Pattern | The whole pattern, which is the timeline worked on |
| Beat Match | The whole song |

A graph editor in its own window isn't a designer and goes anywhere on
the timeline.

The beats are those of the music the timeline is cut to: at each moment,
of the song playing then (`EditingProject.musicBeats`), whatever layer's
beats the timeline shows. The Beats button turns them on or off in every
designer at once (`Preferences.designersShowBeats`). Markers and beats are
only shown there, and moved on the timeline.

## Loop region

A slim bar between the ruler and the sections, parted from them by a
groove, holds the timeline's **loop region**, a stretch that playback repeats, as Logic Pro's cycle
range (`LoopBar`, `PlaybackLoop`; the whole design is in
[loop-region.md](loop-region.md)). There is at most one per timeline,
the same in every window that shows the timeline (a timeline window,
the external display's own editor), the designers and the graph
editors: changed in one, it changes in all. It
is drawn in cyan with the loop glyph and its length, and greyed while
off.

- Drag across empty bar to draw one; it is turned on, and replaces any
  region there was (that one stays, dimmed, until the release, and
  Escape brings it back). Too short a drag, under a quarter second,
  makes nothing.
- Drag an edge to resize it, or the middle to move it. Edges snap as
  everything else does (below), and the region lands on frames, stays
  at least a quarter second long and within the timeline.
- Click it to select it, then Delete removes it (also in its
  right-click menu, which turns it on or off too, and gives it a color,
  in every window that shows it). Drawing, moving and deleting it can be
  undone, in a designer too; its color and whether it is on can't, as
  nothing about the loop is an edit. Escape, or selecting
  anything else, lets go of it.
- **C** and **Playback > Loop Playback** do the same, and with no
  region make one over the selected clips, else the whole timeline. **Set Loop Start to Playhead** and
  **Set Loop End to Playhead** in the same menu move an end (or make a
  region from the playhead to the end, or the start to the playhead),
  and **Delete Loop Region** takes it away.
- The loop button in the header, beside the sections button, shows or
  hides the bar, as does **Loop row** in the view options. The loop is
  on only while the bar shows: hiding it turns the loop off, showing it
  turns the region on again, and turning the loop on with C or the menu
  shows the bar.

While it is on, playing that reaches its end goes back to its start.
Play starts at the playhead when that is inside the region, else at its
start; turning it on while playing goes to its start at once, and
turning it off plays on. Moving the playhead by hand pauses as ever. It
doesn't change what is exported or the timeline's length, and while a
take records over the playing timeline it plays straight on. It is
where the timeline was left, not an edit: no undo step, kept in
`view-state.json` with the playhead.

## Tools

A segmented control in the timeline's header picks what dragging and
clicking clips does (`TimelineTool`); the keys switch tools while no text
is being edited.

- **Arrow (A)**: select, move and trim clips, as described below.
- **Blade (B)**: a red line follows the pointer over a clip, on the frame
  it would cut at; clicking splits the clip there (`split(…atTimelineTime:)`).
  Clips can't be moved or trimmed with it. The inspector no longer has a
  Split button.
- **Trim (T)**: one tool for the four edits of a cut and the clips beside
  it, as Final Cut Pro's. Where a clip is pressed says which: the cut
  between two clips rolls, just inside a clip's edge ripples, the middle
  slips, and with Option held the middle slides. See [Trimming with the
  Trim tool](#trimming-with-the-trim-tool). Y, which was the Slip tool's
  key, picks it too.

- **Retime (R)**: dragging a clip's edge changes how fast it plays
  instead of how much footage it plays, as Premiere's Rate Stretch does
  (`retimeClip` / `resolvedRetime`); see [Retiming with the Retime
  tool](#retiming-with-the-retime-tool). A retime moves no other clip.
  Dragging a clip's middle moves it, as with the Arrow; the pointer shows
  which of the two a press would do. Transitions aren't handles with it, so the edges under one that joins
  two clips are in reach (`reachesUnderTransitions`; with Loop too). While
  they weren't, a drag begun beside the transition moved the clip, and
  everything to its right.
- **Loop (O)**: dragging a clip's edge repeats the part of its footage it
  plays, more or fewer times, as one clip (`loopClip` /
  `resolvedLoopEdge`, `Model/ClipLooping.swift`); see
  [clip-loop.md](clip-loop.md). Dragging its middle moves it. The edge
  also snaps to where an iteration ends. Dragging a loop point, where two
  iterations meet, gives them all a new length, and the clip keeps its
  own (`setIteration` / `resolvedLoopPoint`). A clip with nothing to repeat (a
  still, shapes, text, an adjustment) is trimmed. A song on a Music layer
  is refused, with a note saying why.
  The Arrow breaks the iteration at an edge off a looped clip and trims it
  alone (`trimLoop`), a slip moves what every iteration plays, and the
  clip's menu has **Break Apart Loop** and **Remove Loop**. Retime
  changes every iteration alike, and the clip grows or shrinks at its
  other end too (`resolvedLoopRetime`, `Model/ClipLoopRetiming.swift`).

Trim is T, as in Final Cut Pro; Retime is R, as Premiere's Rate Stretch. (P,
S, R and T showed layer transforms, which moved onto clips; see
[effects.md](effects.md).)

## Trimming with the Trim tool

| Pressed | Edit | What changes |
| --- | --- | --- |
| The cut between two clips (5 points either side) | **Roll** | The cut moves; one clip gets longer by what the other loses. Nothing else moves |
| Just inside an edge (up to 12 points), or an edge that meets no clip | **Ripple** | That clip is trimmed, and every later clip on its layer moves with its end, so no gap opens, up to one tied to the music. At its start, the clip stays where it is and begins on another frame |
| The middle | **Slip** | Which part of its footage the clip plays, between the same start and end |
| The middle, with Option | **Slide** | The clip moves with its footage, and the clips that meet it get longer and shorter to go on meeting it. Beside a gap it moves into the gap |

On a narrow clip the parts at each edge keep to a quarter of it
(`TrimPart.parts`), so its middle can always be slipped. The pointer
shows the edit a press would make, and changes as Option goes down
(`TimelinePointers.modifiersChanged`); Option is read as the drag begins,
and the edit stays the same until it ends.

The model is `Model/TrimEdits.swift`: `resolvedTrimEdit` says what an edit
comes to, for the drag, and `applyTrimEdit` makes it. The slip is
`resolvedSlip` / `slipClip`.

- **A ripple moves only its own layer.** Clips on other layers stay, as
  they do with every other edit here that closes a gap.
- **How far.** Each edit stops at the end of the footage (or the scene) of
  any clip whose edge it moves, and the edge that ran out turns red. No
  clip gets shorter than the shortest a trim allows. Clips with pictures
  stay on whole frames. A transition at a cut that is touched is
  shortened to the spare footage left, and the edit stops while there is
  a frame of it.
- **A slip** drags like film under a window: to the right brings earlier
  frames in, to the left later ones. When the footage runs out at the
  file's start or end, it stops there and the clip gets shorter from its
  end instead (never below a frame), and every later clip on its layer
  moves in by as much, so no gap opens, up to one tied to the music. It stops where it would take
  footage a joint at either end of the clip plays: its lead before a cut
  the clip comes in at, the rest of it after a cut it goes out at
  (`jointSlipLimits`). The pictures along the clip slide with the footage.
- **Looped clips** can be slipped and slid, but their edges are the Loop
  tool's: a ripple or roll of one, and a slide beside one, is refused with
  a note saying so (`refusal(of:to:in:layer:)`).
- **On screen** the clips on both sides follow during the drag. The viewer
  shows the last frame before the cut and the first after it, with their
  source timecodes: of the two clips at the cut for a roll or ripple, of
  the clips either side for a slide (`clipsBeside`,
  `TrimPreviewModel.showCut`). For a slip it is the clip's own first and
  last frames. A nested timeline's come from the timeline itself, timed
  in its own frames.
- **Snapping** works for a roll, a slide (at either end of the clip) and a
  ripple of the end. A slip, and a ripple of the start, move only footage,
  so there is nothing to snap.
- In a transition's footage lane the cut line turns yellow and splits in
  two: its top half slips the outgoing clip, its bottom half the incoming
  one; the cut stays and the transition gets different footage to blend.

**Keys.** The keyboard does all that the drags do (`TimelineTrimKeys`):

- [ and ] pick the end of the clip before the cut nearest the playhead, or
  the start of the clip after it, and \ both sides. On the selected
  clip's layer, or the selected layer; else on whichever has the nearest.
  A click on an edge or a cut picks it too. A yellow bracket marks what is
  picked (`EditPointMark`), until Escape, another clip or another tool.
- , and . move it a frame, ten with Shift: a side ripples and both roll.
- With none picked they slip the selected clip, or with Option slide it.
  As with the drag, . brings earlier frames in.
- **Holding T** borrows the tool: let go after a drag, or after a third of
  a second, and the tool before it comes back (`ToolHold`). Let go during
  a drag, it comes back when the drag ends. The other tools' keys do the
  same.

While the tool is out these keys aren't the loop region's, the markers' or
Zoom to Fit's. Final Cut Pro's timecode entry (+ and −) and its switch for
the two frames in the viewer aren't here.

## Snapping

Snapping is on by default; N or the button with two arrows meeting at a
line in the header turns it off and on, and the choice is remembered.
With it on, an edge that comes within 8 points (on screen, at any zoom)
of a target lands on it (`SnapTargets` in `Snapping.swift`). The targets
are the timeline's start, the start and end of every clip on every
layer, the loop points of looped clips, every [marker](#markers), the
playhead, and the beat markers of the layer chosen in the view options, only those drawn at the
current zoom (zoomed out, every second or fourth beat is drawn, and only
those snap).

- **Moving a clip** or a section snaps by whichever of its ends, or of
  the markers on it, is nearest a target, so a marked hit can be dropped
  on a marked beat.
- **Trimming** with the arrow snaps the edge being dragged.
- **The blade** cuts at a target near the pointer, so it can cut exactly at
  the playhead or another clip's edge.
- **Scrubbing** in the ruler snaps the playhead to clip edges and beats.
- **The loop region**'s edges snap when drawn, resized or moved (a move
  by whichever end is nearer). Nothing snaps to the loop region.

What lands on frames (a clip with pictures, the blade through one, the
playhead, the loop region, sections) takes a beat as the start of the
frame it goes on (`BeatFraming`): the frame the beat falls in, on its
left, while the beat is within 80% of that frame's length, and the next
one, on its right, in the last 20%. A cut on a beat so comes up to 0.8 of
a frame early or 0.2 late, leaning early since picture after sound is
noticed far sooner than picture before it. The share is the project's
(File > Project Settings > Beats, `EditingProject.beatFraming`), for
every timeline: 50% is the nearest frame, 100% always the one before. A
beat within a thousandth of a frame of one is on it.

Everything that puts a beat on a frame asks the same rule, so they always
agree: the ruler's triangles, the frame grid's washes, snapping, the
motion designer's snapping and triangles, Beat Keys, Strobe Keys timed to
beats, and `beats` in scripts and expressions. Sound clips land on the
beat itself, and the beat tick sounds there.

A clip never snaps to its own edges, nor to its own markers as it is
moved; trimming it and the blade do snap to those, since they stay put.
While a drag has snapped, a yellow
line runs through the layers at the target. The usual placement rules still
apply after snapping: a snapped position that would overlap another clip
goes to the nearest free side, and video still lands on frames. Slipping
and transitions don't snap, and keyframes snap only to markers.

## Moving and trimming clips

Dragging the middle of a clip moves it; dragging within a few points of
either edge trims that edge without destroying anything. Where two clips
meet, or leave a gap narrower than a handle, both clips' handles lie on
the cut, so the press can't say which was meant: the first sideways move
does. Even one point left drags the left clip's end; right, the right
clip's start. The later clip's block takes the press and hands the drag
to its neighbour (`EdgeDragRelay`), which trims it, or does what the
Retime or Loop tool does, as if pressed itself; a locked neighbour
refuses, and the pressed clip keeps it. Tested with real events by
`CutEdgeDragTests`. While an edge of a video or nested timeline clip is
dragged, the viewer shows the frame at that edge (its first frame for
the left edge, its last for the right) with its source timecode, read
straight from the file, or made from the nested timeline
(`TrimPreviewSource`), so footage a lengthened edge reaches shows too
(`TrimPreviewOverlay`). It follows the pointer as the drag goes: one
frame is read at a time, and when it is done the frame where the edge is
then is read next. Holding the pointer near the left or right edge of
the tracks during either drag scrolls the timeline that way, faster the
closer to the edge (`TimelineAutoScroll`), so a clip can be taken past
what is in view. Near the top or bottom of an area, a clip moved across
layers, or media dragged in from the browser, scrolls that area up or
down the same way (`EdgeAutoScroll`, one per area, reached through
`TimelineAutoScroll`). Two fingers scroll the timeline during a drag too,
either way, and the clip, edge or playhead held stays under the pointer.

**Motion.** A moved clip is drawn where it will land the whole way: on
the frame its start snaps to and on the row of the layer it will go onto,
stepping from frame to frame rather than floating with the pointer, so
what is seen is exactly what the drop will do. The line at its start and
the clips that slide aside show the rest. Past the last layer it is held
back a little by the edge, then drawn on the row that opens there. Only
over the layer names, where the layer a drop makes has no row, does it
follow the pointer up or down;
let go there, the new layer's block takes up the motion from where it
was let go (`ClipFlights`). Clips
glide wherever an edit moves them, in whichever layer (`Motion.glide`),
but not when the view is zoomed. Reduced motion makes all of it instant.
The rules for where a clip may go are in `ClipPlacement.swift`:

- **Video and nested timelines lock to frames.** Their start and end land
  on whole frames of the timeline's rate, never between two. This uses
  exact frame counts, so it holds at 23.976 and 29.97. A source rarely
  lasts a whole number of frames, so a clip put on a timeline (a whole
  asset, a scene or a nested timeline), or retimed, is trimmed at its
  trailing edge to the nearest whole number of frames, half a frame
  rounding up (`coveringWholeFrames`). It rounds down instead where the
  footage runs out, or where a backwards clip would have to start its
  source before its in-point: its last frame would show the frame before
  it, on a scene cut one of the shot before. Otherwise its end falls
  between frames and no neighbor can meet it to make a cut.
- **Opening a project** puts any clip saved off its frames onto them the
  same way (`alignClipLengthsToFrames`), as retimed clips were before
  their lengths were exact (code-review-notes.md, F140). Each clip moved
  is logged (subsystem `com.jhgfd.animationmeetsvideo`, category
  `Project`) with its length before and after and the difference; the
  file itself changes only when next saved.
- **Changing a timeline's frame rate** moves what is on it onto the new
  frames (`alignToFrames`): clip edges with pictures, a retimed clip's
  included (its length then fitted to its footage), transition lengths,
  keyframes and sections each go to the nearest frame, so edges that met
  still meet. A backwards clip that needs a little more footage for that
  takes it at its start, later in the source, so it still ends on its in
  point. Keyframes that land on one frame merge, keeping the later.
  Rates other than whole numbers and the NTSC family (such as 12.5) are
  kept exact rather than rounded to a whole number.
- **Conform Timeline to Clip**, in the right-click menu of a clip with
  pictures, gives the timeline that clip's frame size (read from its
  file, rotation applied), frame rate and colour space (SDR Rec. 709 or
  one of the HDR spaces), as one undoable edit that moves everything onto
  the new frames as above (`EditingProject.conformTimeline`). A still
  has no frame rate, so the timeline keeps its own. To take only the
  frame rate, for any timeline, use **Change Timeline to … fps** in a
  video's menu in the browser ([browser.md](browser.md)).
- **Audio moves freely**, to 1/48000 of a second.
- Clips never start before zero and never overlap on a layer. A moved
  clip lands where it is dropped. Dropped inside another clip, it goes to
  that clip's nearer edge, which is how a clip goes before the first clip
  or between two that meet. If it doesn't fit there, every clip on the
  layer from that point on moves right by just enough to make room,
  keeping the gaps between them (rounded up to a whole frame when any of
  them has pictures). Only that layer moves: other layers, keyframes and
  sections stay put.
- **Clips tied to the music hold still.** One that follows the music (its
  music point shows where) keeps its moment of the song whatever is put on
  its layer: a clip moved, pasted, duplicated or copied there, or media, a
  generator or an SVG dropped there. Where making room would move one,
  nothing moves, and what is put down goes to the nearest gap it fits in
  (`insertion`, `gapStart`), as retiming a clip stops at its neighbors.
  The gap has to be beside the clip it was dropped in, or overlap where it
  was dropped. Without one, a clip dragged from another layer stays on its
  own, media goes on a new layer as where it doesn't fit, a paste or
  duplicate gets a new layer at the same time, and so does an
  Option-dragged copy, the names column lighting up to say so. On its own
  layer a clip always has the place it came from. Several clips dragged
  together stop beside those tied that aren't among them
  (`groupMoveDelta(_:in:toward:across:)`), and stay on their layers when
  the one they are over has no room. Clips with **Follow Music** off, and
  those with no song under them, make room as above. Edits that move what
  follows reach only as far as the first tied clip, which holds still with
  all that comes after it (`rippleRoom`): the Trim tool's ripple and a slip
  out of footage leave a gap in front of it, and a ripple outward stops
  there; so does a clip slowed down, which plays less of its footage, its
  end trimmed there. Sped up, it leaves a gap.
- **A layer holds any number of clips.** Dragging a clip up or down onto
  another layer moves it there under the same rules. A layer left empty
  stays, so other clips can be moved into it.
- **Deleting.** Selecting a clip and pressing Delete removes it from the
  timeline (or, with one of its transitions selected, just that
  transition); its layer stays. Clicking a layer's name area selects the
  layer, and Delete then removes it with all its clips. Both can be
  undone, and a layer that goes with more than one clip says how many.
- Trimming the start keeps the clip's end fixed. A trim can't reveal media
  before the source's start or after its end, can't cross a neighbor, and
  can't make a clip shorter than one frame (a twentieth of a second for
  audio).
- **A trim stops at a scene cut.** A clip's picture can't be trimmed past
  the start of the scene its first frame is in, or the end of the scene
  its last frame is in (`trimFootage(of:sceneTracks:)`), dragged, from
  the keyboard or typed into the inspector. A clip placed across several
  scenes keeps reaching all of them. Sound taken off on its own trims
  freely, having no picture edge to keep to.
- **The inspector's order** is what can be changed first, then the facts
  of the clip's source (its length, frame rate, codec and color) under
  Source, last. What a clip sets of its source comes at the top: a
  document's Page (Document) and an adjustment's Reach (Adjustment).
- **The inspector's Trim** shows a clip's in and out points as moments of
  its source, in timecode at the timeline's rate (`TrimPointRow`). Each
  can be typed, as a timecode ("1:12") or a number of frames ("36"), and
  its arrows move it one frame of the timeline. A clip playing backwards
  starts at its out point, so there In moves its end and Out its start
  (`EditingProject.setTrimPoint`, `stepTrimPoint`).
- **An edge out of footage turns red.** While an arrow trim drag holds
  an edge at the end of its footage (the start or end of its file, or of
  its scene), a red bar (`Design.footageLimit`) stands on that edge, as
  the yellow line marks where an edge snaps; it goes once the edge comes
  back in or the drag ends (`EditingProject.footageLimit`). A neighbour
  or the minimum length stopping the edge doesn't turn it red, nor does
  a retime, which keeps its footage. Visual only: VoiceOver and the
  keyboard trims are stopped by the same bound without it.

A video clip shows its footage along it once its layer leaves room for a
band of pictures at least 22 points tall: one thumbnail per tile, each the
frame played where the tile starts (retimed and reversed clips included),
under an 18-point band of the clip's colour that holds its name, so the
name keeps its contrast. Only the drawn part of a clip is tiled, and the
pictures come from the same in-memory store as the browser's. A nested
timeline's clip shows the timeline's own frames the same way, made from
a composition of it that the editor keeps (`NestedTimelinePreviews`,
apart from the browser's) and builds again once edits to what it draws
settle; until then its tiles keep the pictures they have. Tiles are
laid out from where the footage's first frame would play, not from the
clip's start, so trimming either edge cuts into the pictures rather than
shifting them, and the two halves of a split line up; a retimed or
reversed clip tiles from its start. The first tile of a trimmed clip so
usually starts before the clip does: it shows the clip's first frame, and
no tile shows one the clip doesn't play (F224). Each asks for one whole
frame of the footage, so zoomed in until a tile is a frame wide, each
shows its own.

A clip being moved is drawn picked up: raised and shadowed, at its own
size, and **where it will land** under these rules (snapped, on a frame,
at a clip's nearer edge), on whatever layer it is over, so the clip itself
shows where it will go, with an accent line (`InsertionLine`) down the
edge it will start at. Clips it pushes slide aside as the drag makes room.
Stills are the exception, since they can be any length: where there is
room but less than they last, they are cut short to it and nothing moves,
several sharing it by their lengths (`stillsCutToRoom`).
**Option-dragging** copies the clip instead: the pointer shows a plus, a
dashed outline stays where the clip is, and on release a copy lands where
the clip would have gone (`paste(_:in:onto:at:)`, or `paste(_:in:newLayer:
at:)` over the layer names), the clip itself not moving. The place is the
one a move would take, worked out as if the clip had left its own; a copy
dropped over the clip pushes it right to make room, unless it is tied
to the music. Over the layer names,
where the layer it would make has no row, it follows the pointer, and on
release settles from there; with Reduce Motion it goes there at once. A trim is still drawn where it will land. The functions that work this out
(`resolvedMove(ofMoving:…)`, `resolvedTrimStart(of:…)`,
`resolvedTrimEnd(of:…)`) do not change the project, and the editing
functions commit what they return.

- **The timecode over the pointer.** While anything on the timeline is
  dragged, a box just above the pointer shows the exact timecode it will
  land at, and beside it how far that is from where it was picked up
  ("+1:12", "−0:05", "±0:00" back where it began)
  (`DragTimecodeReadout`). For a moved clip that is its start; for a
  trim, the edge being dragged; for a keyframe (on a volume lane or in
  the effects panel), a section or either of its edges, or a clip's music
  point, that mark; in an expanded transition, its start when it is moved
  and the cut when it is rolled. It is always the timeline's time,
  snapped and placed as the drop will be, and goes away when the drag
  ends or Escape cancels it. Changing a transition's length (on a clip,
  joining two, or expanded) shows its whole length instead, with how much
  it grew or shrank. A slip, of a clip or in an expanded transition,
  shows only how far the footage moved, as its in point changes: dragging
  right brings earlier frames in, so it reads negative.
- **Shift** while moving keeps the clip on its own layer: it only moves
  in time, wherever the pointer goes up or down.
- **Escape** while moving, trimming, slipping or sliding cancels: the clip springs
  back to where it was and nothing is edited. The rest of that drag does
  nothing until the button comes up; Escape then doesn't also clear the
  selection. The same goes for every other drag in the tracks: a lasso
  (the clips picked before it are picked again), a section or its edge,
  a keyframe, a transition's side, an expanded transition, the music
  point and a layer's header. Drags follow `EscapableDrag`
  (`UI/Components/DragEscape.swift`), which new drags use too.
- While a drag runs, the keys that **edit or change the tool** (Delete,
  ⌘A, the tool keys, nudging) do nothing, so the clip being dragged can't
  be deleted from under it. A clip block that goes away mid-drag all the
  same (an undo removes its clip) takes its previews with it, as Escape
  does; one being trimmed is kept drawn while the trim scrolls it out of
  view.
- An edit let go of that the project **refuses** springs back at once,
  with the block's rim flashing in the warning colour and the alert
  sound, rather than sitting in the wrong place until it gives up.
- **The pointer says which tool is out** (`TimelinePointer`). Over the
  layers it is the arrow with the tool's symbol beside it, or the scissors
  for the blade; with the Arrow tool it is the plain arrow. Over a clip it
  is an open hand with the Arrow, the resize arrows with the film under
  them with Trim, and the tool's own with the others; a clip carried has
  the closed hand. Trim has one for each of its edits: under the arrows,
  the film for a slip, a clip for a slide, and a pair of clips with one
  side filled for a ripple or neither for a roll. Over a clip's edge it is the system's resize arrows, with
  the tool's symbol under them for Retime and Loop. Over a transition's
  side, which changes the transition's length, it is a small transition
  between two arrowheads.

  It is set at every move of the pointer (`TimelinePointers`), not with
  SwiftUI's `pointerStyle`, which changes it only on going from one style to
  another: a cursor set by anything else meanwhile stayed, so the edges
  showed the plain arrow and a crosshair could follow the pointer about.
  The views that do set one of their own, as the viewer's drawing tools
  and the designers' lanes and strips do, put the arrow back as they go
  (`hoverCursor`).
- While a clip is carried or trimmed its pictures and sound aren't read:
  the tiles keep what they show, and what is new comes in once let go.

A clip too narrow on screen to read (under 24 points) is drawn as its
fill and outline alone. One under 6 points still takes a press a little
either side of it, to select or move it, and its trim handles narrow so
its middle still moves it. A clip turned off is drawn faded and grey,
pictures included.

## Waveforms

Clips of sound alone (audio files and detached sound) draw their waveform,
faded, behind their label once their layer is at least 64 points tall,
fading in fully over the next 32: vertical zoom (an Option-pinch, or the
area's layer height slider) is what brings them up. Only the part of the
clip on screen is drawn, one mirrored bar every two points. A clip whose
speed changes along it is drawn as far into the file as it plays at each
point (`WaveformFileTimes`), not at its first speed throughout. The waveform is
a coarse envelope of each file (`Waveform`: the loudest sample in each
1/200 s window, scaled to the file's loudest; read at 48 kHz and brought
down to 8 by a `Decimator`, as the asset reader's own conversion runs
late over a long video), read the first time a clip
asks for it and kept for the session (`WaveformCache`). Replacing media
clears it.

The envelope is kept per channel: left and right for stereo, and files
with more channels are read mixed down to two. The split-square button on
a sound or music layer's header (or **Show Channels** in its menu) shows
each channel in a band of its own, left above right and labelled L and R,
at any layer height; the layer's row doubles in height (each band at least
32 points). On a video layer the button appears while its linked audio is
shown, and splits that lane the same way. Which layers show channels is
view state, not saved.

## Linked and detached audio

A video clip whose file has sound plays both, linked, and shows a speaker
badge. Its layer header gets a waveform button that expands a **linked
audio** lane under the clips, one block under each clip that carries sound.
**Detach Audio** (on a clip, on a linked audio block, on the layer header or
in the inspector) splits them: the clips keep only their picture
(`streams = .video`), and copies with the same timing and trims, playing
only the sound (`streams = .audio`), go onto a new sound layer. From
then on the two are ordinary clips: the sound is colored as audio, moves
freely off the frame grid, carries the beats, and takes only the Audio
transitions (see [transitions.md](transitions.md#sound)). The fades it
had under the picture's transitions come along as Audio transitions:
copies of two clips joined at a cut join as the pictures did; elsewhere
a copy fades over the span its sound faded over, lengthened by any
sound it played past its end into a joint that stays with the picture.
At an open end a picture transition's sound follows its curve, which an
Audio transition hasn't, so there the copy fades at equal power over the
same span: the same fade when the curve was linear.

A **nested timeline's** clip detaches the same way, from its menu, the
layer header or the inspector, when anything in it makes sound
(`EditingProject.canDetachAudio`): the clip keeps the nested timeline's
picture, drawn with its sound silenced, and a copy on the new sound layer
plays only its sound, drawing nothing (`CompositionFlattening` honors
`streams` for nested clips as for media). It has no linked audio lane,
which shows a file's waveform.

**Mute Sound** (in the clip's menu, for any clip that makes sound) keeps
the sound where it is and silences it (`soundMuted`): it is left out of
playback, the meter and exports, keeps its volume and effects, and its
badge and linked audio block show it muted. Unmute Sound, or Undo, plays
it again. Detaching a muted clip's sound unmutes it: the sound clip on
the new layer plays, and the picture has no sound left to mute. The
browser can mute video's sound as it is added
([browser.md](browser.md#dragging)).

## Transitions

Transitions are dragged from the panel onto a clip with pictures; the
nearer end of the clip gets it. Each end holds at most one, a second long
by default (shorter to fit beside the other end), and dropping another kind
on the same end keeps its length. With the arrow tool, dragging a
transition's side on the timeline changes its length: a transition joining
two clips has that end alone moved (`JointEdit.resize`), or with Option
held both, about its center (`JointEdit.widen`); one on a clip's free end keeps
its outer side at the clip's end and the inner side follows the drag.
The inspector sets the length in frames
and removes it; so does the clip's menu. A shaded wedge on the clip shows
where it plays. Splitting a clip keeps the way in on the first half and the
way out on the second. Detached sound is not affected.

While one is dragged over a clip, the layer shades the exact frames it
would play over at the nearer end, with how many there are, before it is
let go (`TransitionDropPreview`). A red line on the cut
(`Design.footageLimit`) says there isn't a frame to spare there, and one
at the clip's end that the clip takes only video transitions, or only
audio ones; let go, it does nothing. The preview and the drop are the same
`landing(ofTransition:…)`.

A transition plays inside the clip's own range, bringing it in over (or
taking it out to) whatever is underneath: lower layers, or black.

### Transitions joining two clips

Where two clips with pictures (media or nested timelines), or two of sound
alone (audio files, detached sound), both enabled, meet on a layer (within
`Timeline.abutmentTolerance`, as clips meet everywhere else, so edges a
sliver apart from rounding still count), a transition dropped at the cut,
on either clip, **joins** them: it becomes the incoming clip's
way in and is drawn as one box across the cut, over both clips. It blends
the outgoing clip into the incoming one, which needs footage beyond their
trims: before the cut the incoming clip plays the frames before its in
point, and after the cut the outgoing clip plays the frames after its out
point. A new one is centered on the cut, a second long, as far as that
spare footage allows (`fittedJoint`). Its `lead` is how much plays before
the cut. One spare frame, on either side, is enough for a one-frame
transition; with none at all it can't go there. A looped clip has footage
for any length, since its iterations go on, so a transition on one is two
seconds at most (`ClipTransition.longestOnLoop`).

**Spare footage ends at a scene cut.** A video clip's is what is left of
the scene its first picture is in before it, and of the scene its last is
in after it (`jointFootage`), as a trim keeps to; the shots around it in
the file never show. Dropping, resizing, rolling and slipping all keep to
it, so a joined clip doesn't slip out of its scenes. Any other edit that
takes a transition past them (a retime, a clip with a fade moved up to
another) is followed by shortening it to what there is, or removing it
where there is none, in the same undo step
(`keepTransitionsWithinScenes`). Cuts an edit doesn't touch are left
alone, those of a project saved before this rule among them, until they
are edited or a transition is dropped on them again. A nested timeline's
spare footage is all of it beyond its trims, and sound on its own isn't
held to scenes.

Double-clicking the box opens it in the
[Transition Designer](transition-designer.md). **Expand Transition** in its
menu expands it under the layer, as a double-click does for a sound's
crossfade, which has no designer. The **Transition video** lane shows the outgoing clip
on top and the incoming one below, each with its spare footage drawn
faintly, the transition across both and the cut as a white line. While
either clip's sound is attached to its picture, a **Transition audio**
lane follows (`TransitionSoundLane`): the outgoing sound falling and the
incoming one rising across the same span, in the shape they crossfade
with (see [audio.md](audio.md#under-transitions)). The shape is chosen in
the lane's header or its menu: the project's, or S-Curve, Equal Power or
Linear for this transition alone (`JointEdit.soundCrossfade`). Its timing
can't be changed there: it is the transition's, so lengthening, moving or
rolling it in the video lane moves the sound's crossfade too. Detach the
sound to fade it on its own.

- Drag the transition to move it across the cut, and either edge to change
  its length from there; with Option the other edge moves as much the other
  way, so its center stays. It can't need more footage than there is, nor reach into the
  clips' other transitions: the outgoing clip's way in and the incoming
  clip's way out, or the lead of a joint at its far end, so two joints
  on a short clip never overlap.
- Click another transition between two clips to open that one in the lanes
  instead. What was done to the first stays.
- Disabling either clip parts them: a disabled clip plays as a gap, so
  the transition is drawn and plays at an open end inside the incoming
  clip, as the export plays it. Enabled again, they join as before.
- Drag the cut to roll it: the outgoing clip's out point and the incoming
  clip's in point move together, so the clips still meet, nothing else
  moves, and the transition draws on different footage
  (`applyJointEdit(.roll…)`). Each clip keeps at least a frame.

Edits land on frames and are saved when a drag ends. **Done** in the
label column closes the lane. In the composition, the incoming clip's
frames before the cut go on a track above the layer's and the outgoing
clip's frames after it on a track below. A nested timeline's spare
footage is the rest of it beyond its trims: it is flattened once over its
clip and the reach of its joints, and drawn there by groups that share
those clips, one above the layer for its frames before the cut and one
below for the frames under its neighbor's transition.

There are 31 kinds of picture in five groups (dissolves, wipes, moves,
3D, stylized), and three of sound (Audio) for clips with no picture;
what each does, its settings (set in the inspector under the
transition's length) and how it is drawn are in
[transitions.md](transitions.md). A wipe or slide acts in the frame of
the timeline the clip is on, after the clip's effect stack.

The **film dissolve** shows the following picture brightest parts first:
it appears wherever it is brighter than a threshold that falls from white
to black over the transition, with a soft edge (`LumaReveal`). On a way in
the following picture is the clip itself; on a way out it is what is under
the clip. Brightness is the encoded Rec. 709 luma, so it follows how the
picture looks.

### Rendering

Transitions sit below a clip's effect stack: the compositor draws the clip
through its stack, then applies the transition. Cross dissolve, wipe,
slide, zoom and spin set the clip's opacity, transform and crop in the
frame of the timeline the clip is on (`EdgeTransitions` in
`ClipTransition.swift`, evaluated per frame). The film dissolve keys on
brightness, on the clip's picture or on what is drawn under it. The rest
are drawn from two whole pictures, what's under the clip and the clip over
it ([transitions.md](transitions.md#two-pictures)). All of it is drawn by
`LayeredCompositor` (Core Image), in preview and export alike, without
color management. A nested timeline is one picture, so a transition on it
applies to the whole; on a pass-through nested clip everything but the
wipe and the film dissolve applies: moves and fades to each layer inside,
two-picture kinds to the layers as drawn over what's under them.

### Curves

Each transition has a progress curve (`TransitionCurve`): bezier segments
from (0, 0) to (1, 1), time across, progress up. New moves and 3D kinds
get Easy Ease, everything else Linear. Presets, named as in After Effects:

| Preset | Shape |
| --- | --- |
| Linear | Steady |
| Ease In | Slows into the end (flat handle at the end, 33% influence) |
| Ease Out | Starts slowly (flat handle at the start) |
| Easy Ease | Both |

They are in the transition's right-click menu on the timeline and the
inspector's **Curve** menu. Clicking a transition's wedge selects it; the
wedge's top edge is the curve (rising for a way in, falling for a way out).
Its points and handles are worked on in the
[Transition Designer](transition-designer.md), not on the timeline, where
they were in the way of double-clicking.

## Retimed clips

A clip's speed (percent of its source's own) decides how long it lasts: the
block is as long as its source range takes at that speed, and a clock mark
shows it is retimed. A clip block no longer shows its duration. Instead a
retimed one reads its speed along the second line of the bar: a `|`, a
space and the speed at the start and at each speed keyframe, where the
keyframe plays. Between two points whose speeds differ (a ramp) a stretched
arrow runs from one to the next; between equal speeds there is none. A
speed keyframe can hold, which makes a hard step to the next speed with
no ramp, but the strip doesn't look at holds yet: it still draws an
arrow between two different speeds across a hold. Badges (effects,
sound, time, shutter, and an infinity sign with how many times a looped
clip plays) sit at the end of the name line. Dragging its end trims the source, never stretching the
clip; changing the speed moves the clips after it on the layer by as much as
its end moved, as trimming does, up to one tied to the music. Speed, frame blending, echo and the sound
choice are in the clip's menu and the effects panel's Time rows (a nested
timeline's, its speed and sound); motion blur
and trails (a camera aperture mark) are under Shutter. See
[effects.md](effects.md#time-and-shutter).

### Retiming with the Retime tool

**Built** (`resolvedRetime` and `retimeClip` in
`Model/ClipRetiming.swift`, tested by `ClipRetimingTests` and, with real
events, `RetimeToolEventTests`). With the Retime tool, a clip's edges
are handles that stretch it: the dragged edge moves, the other stays put,
and the clip keeps the footage it plays, playing it faster or slower to
fill its new length.

- **No speed keyframes:** the whole clip takes one new speed. 4 s of
  footage dragged from 4 s long to 8 s plays at 50%.
- **Speed keyframes:** only the stretch of footage from the dragged edge
  to the nearest keyframe inside the clip changes, and it plays at one
  steady speed (a hold keyframe), whatever ramp it had. Every keyframe
  keeps its value, so the rest of the clip plays as it did and stays
  where it was on the timeline. At the start of the footage the hold
  keyframe goes on the trim's first frame. At its end, the last keyframe
  inside still ends the ramp before it, so it is made to hold and the new
  speed starts 1/240000 s after it; when the keyframe before it already
  holds, its value is changed instead. With no keyframe inside the trim,
  the stretch is the whole clip. A backwards clip's leading edge is the
  end of its footage, so the stretch there runs from the last keyframe.
- **Frames:** the edge lands on the timeline's frames (the 1/48000 s grid
  for sound), and the speed is worked out from that frame, so the clip
  ends exactly on it, not a hair either side ([F164](code-review-notes.md)).
  A steady speed is the first fraction (a convergent of the ideal ratio,
  denominator at most 10 000) whose footage for the new length is within
  1/240000 s of the clip's; the trim's moving end shifts by at most that.
  A keyframed stretch's speed is narrowed until the clip's length, kept to
  1/240000 s, is the frame's. A drag let go where it began changes
  nothing.
- **Bounds:** as a trim: the clips beside it (nothing else on the layer
  moves), zero, and a frame at least; and the stretch's speed between 1%
  and 10 000% (`ClipTime.speedRange`).
- **A looped clip** has every iteration changed alike, by these rules for
  one of them. The dragged edge follows the pointer and the rest comes
  out at the other end, which other clips bound too; see
  [clip-loop.md](clip-loop.md).
- **Music:** a clip following the music is attached again where it now
  sits, as after a trim: its first frame (or the frame chosen) on the
  song's moment under it. Retiming the end leaves that where it was;
  retiming the start moves the frame onto a new moment.
- **Linked sound** is the clip's own, so it plays at the new speed in its
  Sound mode. A clip joined to its neighbour by a transition can be
  retimed and stays joined: its spare footage is measured, and plays, at
  its new speed (F165).
- **Motion Designer:** a speed it wrote loses its design; see
  [motion-designer.md](motion-designer.md#opening-on-keyframed-clips).

While dragging, the block shows the new length and speed, an outline of
where it was, and the edge's timecode; Escape drops the drag. The keyboard
path: with the Retime tool chosen, `,` and `.` retime the selected clip's
end a frame earlier or later, `⌥,` and `⌥.` its start, ten frames with
Shift. VoiceOver's actions on a clip retime either end by a frame with
any tool.

### Rounding and gaps

A clip's end is exclusive: a clip that ends at frame 50 and one that starts
at frame 50 meet; one that starts at 51 leaves a one-frame gap. At a fixed
speed a clip's length is exact: a speed that is a fraction of denominator
at most 10 000 (37.5% is 75/2, 33.333…% is 100/3) multiplies times as a
ratio of integers (`TimelineClip.scaled`); only other speeds go through a
Double, to the nanosecond. Under a speed ramp, where the source time
for a moment is found by searching and stored to 1/240000 s, a clip's end
is only known to a few microseconds, so these rules apply:

- **1 ms is the tolerance** for "the same place": about 3% of a frame at
  30 fps, far above the 4 µs of error and far below anything a person
  could mean. It is `Timeline.abutmentTolerance`.
- A clip's length is a whole number of frames exactly, at a steady speed
  or under a ramp: lengths are kept on the 1/240000 s grid every common
  rate's frames are on, and what rounding still leaves over the trim's
  end makes up, by a part of a tick (`TimelineClip.settled`), whichever
  edit moved the edge: a speed, a retime, a trim, a slip, a roll or a
  cut. An end a hair past its frame kept the next clip a frame away. A
  clip sped up to under a frame lasts one (`fillingOneFrame`). The speed decides which moment of the source each
  frame shows; the number of frames, the nearest, decides how many.
- Rounding up can carry a forwards clip's trim up to half a frame past its
  out-point. Its pictures stay inside it (its last frame starts before
  the out-point), but its sound plays that much further: a scene's clip,
  placed on a timeline of another rate, may play up to half a frame of
  the next scene's sound, which the next clip plays again.
- A composition ends on a frame: where sound runs on past the pictures,
  or an audio clip ends between frames, the black that follows the
  pictures runs to the next frame. An export writes whole frames: one of
  a composition that still ends between frames stops at its last whole
  frame and logs it (category `Export`), as the sign that something placed
  a clip off its frames.
- A clip that met a retimed clip's end before an edit still meets it after
  (it moves to the frame the end is at).
- Building a composition closes any gap between clips under 1 ms, so a
  microsecond of difference never draws a black frame.
- A gap of a frame or more is a real gap, and is never closed for you.

### Which source frame a timeline frame shows

Each timeline frame `[T, T + f)`, `f` being the timeline's frame, shows
one frame of the source file, the same in the viewer and the export.
The rules, in order:

1. **The moment of the source.** A clip played forwards shows the
   source from the moment playing at `T` on. Played backwards, it shows
   the lower end of the span the frame plays, the moment playing at
   `T + f`, so it begins on its last included frame and ends on its
   first (`TimelineClip.shownSourceTime`). That moment comes from the
   clip's trim, its start and its speed, ramps included, through the
   clip's own time map.
2. **The frame presented then.** The frame shown is the last one whose
   time stamp, as written in the file, is at or before that moment
   plus a nudge: one tick of the video track's timescale, at most a
   quarter of a frame at the file's rate (`videoReadNudge`), or, where
   a frame is a whole number of ticks and so the stamps can't have been
   rounded, 1/240000 s, the grid a ramp's times are kept on. So a
   moment exactly on a frame's stamp shows that frame, and a
   variable-rate file shows the frame on screen at that moment of the
   recording, whatever its rate.
3. **Ties and ends.** A moment within the nudge before a stamp counts as
   that frame (the nudge is what makes stamps rounded late still read
   as their frame). A source range is end-exclusive: the frame at a
   clip's out point is the next clip's, never shown by this one.
4. **Coarse stamps.** A constant-rate file whose stamps were rounded to
   a coarse timescale (1/1000 s from a Matroska file remuxed to MP4,
   1/90000 s from MPEG-TS, QuickTime's 1/600) shows the frame its maker
   meant wherever the rounding is within the nudge, which covers those.
   Rounding by more than a quarter frame (a 23.976 fps file stamped in
   1/30 s, up to 16.7 ms off a 41.7 ms frame) can show the frame before
   at some boundaries: the stamp is all the file says, and a larger
   nudge would cross a real boundary of a variable-rate file, where the
   stamps are true. The file is shown as stamped.

The composition carries these out in pieces: a clip at a steady speed
is one; a backwards clip, or one whose speed changes, a piece for every
timeline frame, so each frame starts on the clip's time map, and a
backwards piece reads only the moment it shows, so an export, which
reads the file in order, shows what the viewer does.

`FrameIdentityTests` checks these against numbered footage over equal
and differing rates, forwards and backwards, fixed and fractional
speeds, ramps, a variable rate, coarse timescales and a split, in the
viewer's composition and the export's, the expected frames worked out
from the files' own stamps rather than the app's mapping. It runs on
its own, `FRAME_IDENTITY=1 swift test --filter FrameIdentityTests`
(over 5 minutes, with looped clips): beside the rest of the suite, reading its compositions
stalled (code-review-notes.md, F138).

## Freeze frames

**Built** (`EditingProject.freezeFrameSource` and `addFreezeFrame` in
`Model/FreezeFrames.swift`, `FreezeFrameCapture` in `Project/`). Clip >
Add Freeze Frame (⌥F, as in Final Cut) keeps what the timeline shows at the
playhead as a still in Assets:

- **All that shows.** Every layer, with effects, masks, transitions, shapes,
  nested timelines and adjustments, whatever is selected and whichever tool
  or panel is in use. It is drawn as the viewer draws it, at the timeline's
  full frame size. It is off only where nothing shows.
- **Plain footage.** Where one clip of video is all that shows, with nothing
  done to it, the frame is read from its file instead, at the file's own
  size, and the still goes on knowing which frame it is. It is the frame the
  timeline shows there (`shownSourceTime`, see [Which source frame a
  timeline frame shows](#which-source-frame-a-timeline-frame-shows)), for a
  retimed, backwards or looped clip too.
- **One clip.** Add Freeze Frame of Clip, in the menu of a clip, keeps that
  clip alone at the playhead, without its effects or the other layers: the
  frame of its video, all that a nested timeline shows, or its shapes and
  text over nothing. With the playhead off the clip, a note says so.
- **In the scene splitter** ⌥F keeps the frame its picture shows
  ([scene-cuts.md](scene-cuts.md)).
- **A still.** The frame is written to a PNG, 16 bits a channel, in the
  footage's or timeline's own encoding (Rec. 709, PQ or HLG), and imported
  as a still ([graphic-layers.md](graphic-layers.md#stills)), so it draws,
  exports, trims and is replaced as any still. It is named for its asset or
  timeline and the moment, "interview Freeze 00.01.02.03.png", and kept in
  the package's `Media/`, or for a project not saved yet in
  `~/Pictures/Animation Meets Video/Freeze Frames`, as recordings are kept
  in `~/Music`. The image generator tags SDR frames with CoreMedia's own
  Rec. 709 space, whose curve isn't CoreGraphics'; the values are kept as
  they are and tagged as the timeline's encoding, since the compositor draws
  encoded values. Converting them drew a frame at 45 as 64. HDR frames are
  read with the generator matching the source; that path has no test with
  HDR footage yet.
- **Where it goes.** Into the project's assets, under Freeze Frames
  ([browser.md](browser.md#freeze-frames)), where the browser picks it and
  scrolls to it, ready to be dragged in. The timeline stays as it is. It
  used to go in at the playhead for 2 seconds, which moved everything after
  it on the layer later.
- **Its subject.** A still of plain footage remembers which frame of which
  video it is (`MediaClip.frozenFrom`, saved with the project), so a Subject
  Mask on it cuts as it does on the clip
  ([subject-mask.md](subject-mask.md#freeze-frames)).
- **Undo** names it "Add Freeze Frame of …". The frame is read before the
  edit is made; if the video has left the project by then, nothing is added,
  the picture is deleted and an alert says so.

## Following the music

Music layers are the same in every timeline, and footage in a nested
timeline is carried by the clip playing it: see
[project-music.md](project-music.md).

Clips on video and sound layers are attached to the song under their
first frame, and move with it when it moves; footage in their way is
pushed later. Where each is tied shows as its **music point**, a green
line with a point at its foot; the selected clip's can be dragged to
another frame, and is marked on its song too. A clip's menu turns this off
(**Follow Music**) or ties another frame (**Attach to Music at
Playhead**). See [motion-designer.md](motion-designer.md#clips-attached-to-the-music).

Sections set to follow the music move with the song too, on the drop, in
the same undo step (`Timeline.sectionsFollowingMusic(from:)`). Each is
tied by its start, or, where the song begins inside it, as in an intro,
by that moment, and keeps its length. All of one song's sections go the
same number of frames, so those that met still do. One taken past 0:00 is
cut off there. Sections that don't follow make room for those that do
(`makingRoom(for:among:)`): each is cut back to its longest stretch still
free, or, covered whole, goes to the next room after it. A section moved
or resized by hand is tied again where it now is.

## Adjustment layers

The adjustment button in the timeline's header adds an **adjustment layer**
at the top of the stack. It lives in the Video area, holds adjustment clips
and nothing else, and is named "Adjustment 1" and so on. An adjustment clip
has no picture: its effect stack (edited in the effects panel, like any
clip's) is applied to the layers below it while it plays. Its layer's header
menu has **Reach**: all layers below, or down to a chosen one. A bracket
along the layer's left edge shows the layers it reaches, faded when it reaches
none. See [effects.md](effects.md#adjustment-layers).

## Clip badges and menus

A clip with effects shows a small badge with how many, and a nested clip
that passes through shows a mark. Dragging an effect from the effects panel
onto a clip adds it to the end of the clip's stack. The clip's menu has
**Cut**, **Copy**, **Paste** and **Duplicate** at its top, and **Pass
Through** for nested clips. Its **Color** menu gives the clip, and every
clip picked with it, one of 64 colors or any other from the Mac's color
picker, or its tone by kind back (Default); the name on a pale color is
drawn in black so it stays readable. A clip's color is saved with it and
kept by its copies. See [bar-colors.md](bar-colors.md).

## Turning clips off

**V** turns the selected clip off, or every clip picked together; if all
of them are off already it turns them on again. The clip's menu has
**Turn Off** / **Turn On** for that clip, and the Clip menu the same
as V, named for what it would do. A clip that is off stays where it is and can still be moved,
trimmed and edited, but it is drawn faded and without colour and plays
as a gap: it is left out of the picture, the sound, renders and exports.
The timeline keeps its length when the clip that is off is the last one.
VoiceOver reads it as turned off and has Turn on / Turn off among its
actions.

### Hiding a layer

A video layer's header has an eye (**Hide Layer** / **Show Layer** in its
menu, and among its VoiceOver actions). A hidden layer plays as if every
clip on it were turned off: its pictures, and the sound linked to them,
are left out of the viewer, renders and exports
(`Timeline.withoutDisabledClips`), and its clips are faded in the
timeline, but each keeps its own switch, so showing the layer again
plays them as they were. The eye is struck through in the accent color
while it is hidden, and VoiceOver reads the layer as hidden. It is one
undoable edit ("Hide “Video 1”"), saved as `hidden: true` on the layer.
An adjustment layer can be hidden too, and adjusts nothing while it is;
a hidden layer an adjustment reaches down to still stops its reach.
The viewer's handles and the pen don't act on a hidden layer's clips,
and Waveform and Audio Keys don't hear them. Sound and Music layers
have no eye: their sound has a volume of its own. Scripts read it as
`layer.is_hidden`.

A video layer's menu also has **Masked By**, which cuts it with another
layer's picture; see [layer-masks.md](layer-masks.md).

## Copy, paste and duplicate

The Edit menu's **Cut** (⌘X), **Copy** (⌘C), **Paste** (⌘V),
**Duplicate** (⌘D) and **Delete** work on whatever is selected, as
everywhere on the Mac (`EditCommands`). Text being typed in has them
first (it has no Duplicate, so ⌘D there only says so); then Beat Match while it is open, then the effects panel, then the
timeline, each command going to the first that offers it. So with an
effect selected, ⌘C copies the effect; with only a clip selected, the
clip.

- **A clip comes along whole**: its trim, effects, keyframes,
  transitions, time and shutter (`ClipBundle`, `TimelineClip.duplicated`).
  The copy gets new IDs for itself, its effects and their controls, and
  what pointed between its effects (Against, a Keyframing effect's target
  and the keyframes it wrote) points at the copies.
- **Between projects**: what was copied is the app's, not one window's
  (`EditorClipboard`), so a clip or clips copied in one project's window
  paste into another's. A copy carries what it needs from its project
  (`PasteSources`): the media it plays, the timelines it embeds with
  everything they play, and its effects' inputs. Pasting adds what the
  other project lacks, by ID, so pasting in the same project adds
  nothing. At the next save, pasted media whose file is inside the other
  project's package is copied into this one's `Media/` (an instant clone
  on the same APFS volume), and its reference data is copied from that
  package, so this project doesn't depend on the other; media the other
  project referenced in place stays where it is.
- **Paste** puts the clip at the playhead, landing as a clip moved there
  would: inside a clip it goes to the nearer edge, and later clips on the
  layer move right to make room, but for clips tied to the music. It goes
  onto the selected clip's layer or
  the selected layer when that takes it and has room there, else back onto the layer it came
  from, else onto a new layer of its kind at the top. The pasted clip is
  selected and the playhead moves to its end, so pasting again lays the
  next copy after it. Clips paste into other timelines too, but a nested
  timeline never into itself or a timeline it contains, however deep; an
  effect input that would do that is taken off the pasted clip, which
  pastes without it.
- **Duplicate** puts a copy right after the clip on its layer, or on a
  new layer where clips tied to the music leave no room for it.
- **One clipboard.** Paste pastes what was copied last: copying effects
  after a clip makes ⌘V paste the effects, and the other way round
  (`EditorClipboard`). A copied clip also fills **Paste Effects**, which
  adds its effects to another clip's, and gives it the copied clip's time
  and shutter if they differ.

## Selecting several clips

Picking several things works the same in every editor that has them: the
timeline, the graph editor, the motion designer and the effects panel
(`SelectClick`, `SelectionSet`). A click counts the keys held when the
button went down, not when the click is handled, so Shift let go just
after a Shift-click still extends (`ClickKeys`).

Drag in empty space in the tracks (between a layer's clips, under the
last layer, in the lanes under a layer where it has no clip, or between
sections) to draw a **lasso**: every clip and section it touches is
picked, and they draw as selected. Hold Shift or Command to add to what is picked. A lasso that touches
one clip selects it as a click does; one that touches none selects nothing.
Held at the left or right edge of the tracks, or the top or bottom of an
area with more layers past it, it scrolls that way while there is more to
show (`EdgeStepper`, `EdgeAutoScroll`): the lasso's start goes along with
the content, so what has scrolled out of view stays picked. It scrolls
only the way it is drawn, so one begun beside an edge doesn't set off.

- **Command-click** a clip to add it to what is picked, or take it out.
  One left is selected as a clip is.
- **Shift-click** a clip to pick the run from the clip last clicked (or
  Command-clicked) to it, in place of what was picked: on the layers from
  the one to the other, every clip that overlaps the time from the earlier
  start to the later end (`Timeline.clipRange`).
Only the Arrow tool lassos. A clip's trim handles reach a few points past
its edges, and a press there trims rather than starting a lasso.

The lasso's rectangle fades out when the button comes up.

- **Right-click a clip** to select it as its menu opens, unless it is
  already selected or picked with others, which stay as they are so the
  menu acts on them all.
- **Click empty space or press Escape** to select nothing: no clip, layer,
  section or lasso. Any tool does this, and empty space is wherever there
  is nothing to click (`TimelineGeometryStore.emptySpace`): between a
  layer's clips and under the last layer, in the lanes under a layer
  where it has no clip, on an area's title bar and between sections. All
  but the title bar begin a lasso, and a click in the first two moves the
  playhead. **⌘A** picks every clip of the timeline
  together, which is also how to do it without a pointer.
- Clips picked together have no one clip for the Inspector to show. The
  effects panel shows one of them, the one clicked last, and its edits go
  to all of them (see [effects.md](effects.md), "Several clips at once").
  What is done to one of them is done to them all: **Cut,
  Copy, Duplicate, Delete**, **Put Selection in New Timeline**, moving and
  nudging, **V**, ⌘B, and from the right-click menu of any of them
  **Delete Selection** (**Delete** on a clip alone), **Turn Off**, **Mute Sound**, **Detach Audio**, **Pass Through**, **Follow
  Music**, **Paste Effects**, **Speed**, **After Its End** (animated
  pictures), **Frame Blending**, **Echo**,
  **Sound at Other Speeds** and **Shutter** (each to those of them it
  applies to; a toggle sets them all to the opposite of the clip clicked).
  Items about one clip are greyed out: the reach of an adjustment, removing
  a transition, **Beat Match**, **Remove Beats**, **Singing**, **Open Timeline**,
  **Attach to Music at Playhead**, **Show in Assets** and
  **Conform Timeline to Clip**. **Motion Designer for Selection** opens on
  them when they are all on one layer, and is greyed out when they aren't.
- **Put Selection in New Timeline** (`nestClips`) keeps where they sit in
  time and across layers, and puts the new timeline's clip where the
  first of them started. It goes on the lowest of their layers with
  nothing left in its way, else the next one up; with room on none, on a
  new layer just over the topmost of them. A layer that is hidden, masked
  or a mask does something to all that is on it, so it takes the clip
  only when all the clips were on it. Layers between theirs come into the
  new timeline blank, so theirs stay as far apart; those above the topmost
  and below the lowest don't. Pictures and sound are taken apart in this:
  what is between the two isn't kept.
- **Copy** keeps where they sit relative to each other, in time and across
  layers (`ClipGroupBundle`); the clipboard holds that group until
  something else is copied. **Paste** puts the earliest at the playhead
  with the rest keeping their offsets, each as a single clip would land:
  clips from one layer go back onto it in the timeline they came from, else
  onto one new layer made for them, and the clips after move right to make
  room. The pasted clips are picked together and the playhead moves to
  their end. **Duplicate** pastes right after the group. With only
  effects copied (from the effects panel), **Paste** puts them on each of
  the clips picked, or on the clip selected, as **Paste Effects** does.
- An effect or preset dropped from the Effects Library on one of them,
  or double-clicked in the library, goes on each of them that can take
  it.
- **Put Selection in New Timeline** (also on one clip's menu, as **Put in
  New Timeline**) takes the clips out into a new timeline named Nested 1,
  Nested 2 and so on, with the same frame size, rate and colors, their
  layers and places kept and the start at zero, and puts that timeline
  where they were as one clip on a new layer at the top, starting where the
  earliest did. It is a nested timeline like any other (see
  [effects.md](effects.md)), so it can be opened from the browser, given
  effects, or retimed as one.
- **Dragging** one of them moves them all by as much, in whole frames and
  no earlier than the earliest can go (`EditingProject.moveClips`).
  Dragged **onto another layer**, they all go as many layers up or down
  as it does, keeping their places among themselves, and stop where the
  first of them runs out of layers (`LayerShift`). Only the picked clips
  on the same sort of layer go with it: dragging video up leaves picked
  sound, songs and adjustment clips on their layers, and a layer of
  another sort under the pointer isn't counted. Shift keeps them all on
  their own layers. The dragged clip snaps as one moved alone
  does; clips not picked that are in the way are pushed later, but for those
  tied to the music, which hold still. A song
  among them carries every clip attached to it, picked or not, since the
  music ties them (see "Following the music"); copying, deleting and the
  rest still act only on what is picked. **Option-dragging** one of them
  copies them all there instead and leaves them where they were
  (`EditingProject.copyClips`): each copy lands as a pasted clip does,
  making room on its layer, and the copies are picked together. Dragged
  past the last layer they get a new one (see "Past the last layer").
- Trimming, and all the Trim tool does, still act on the one clip dragged.

## Double-clicking a clip

A double-click opens the designer of what is under it (`ClipDoubleClick`):

| Double-clicked | Opens |
| --- | --- |
| A shape, or shapes with text | Shape Designer |
| Text | Text Designer |
| A waveform | Waveform Designer |
| A pattern | Pattern Designer |
| A nested timeline | That timeline |
| A song on a Music layer | Beat Match |
| Any other clip with a picture | Color Designer |
| A transition, on one clip or joining two | Transition Designer |
| Any clip but a song, with the Retime tool | Motion Designer |
| The name of a parameter's row | Keyframe Designer |

Footage opens in the Color Designer whatever text or shapes are over it.
On a pattern's timeline, in the Pattern Designer, a double-click opens
nothing: the designers open from the menus there. With Command or Shift
held, a double-click goes on picking clips, and the Blade, Trim and Loop tools open nothing. Everything here is in the clips'
menus and the Design menu too.

## Going into a nested timeline

A **pattern** ([pattern-designer.md](pattern-designer.md)) opens in
its designer, by a double-click or Edit in Pattern Designer in its menu.

**Double-click a nested timeline's clip** (Arrow tool) to go into the
timeline it plays (except on one of its transitions, which opens that, as
on any clip); **Open Timeline** in its right-click menu and its
VoiceOver action do the same. The header bar then shows a **breadcrumb**
before the timeline's name: the timelines gone through to get here,
outermost first, each a button that goes back out to it (`trail` in
`TimelineEditorSurface`, a `TimelineTrail`). Opening a timeline another way, from the
browser's Timelines tab, starts the trail over at the timelines it is
inside, as the tab lists it (`EditingProject.containingTimelines`), so a
nested timeline always has a way back out to the one that holds it.

Beside the project's name, at the start of the path, the header shows
how much the project takes on disk, in gigabytes (`ProjectSizeLabel`,
measured by `PackageSize` off the main thread every 10 seconds): the
whole package, with the media copied into it, the ProRes copies of its
clips, renders and analysis; media left where it was imported from isn't
counted. An asset's pictures in `Reference/`, over a thousand an episode,
are gone through again only when their folder changes. It is quiet tertiary text in the timebase's type, and it goes
before the project's name is cut short when the bar runs out of room.

The header only shows the open timeline's name: timelines are opened
(double-click) and renamed in the Timelines tab (see docs/browser.md). A
second display's own timeline, when it is independent, keeps its own
trail.

## Preview background

Timeline Settings has a **Background**: a checkbox and a color well. On,
the viewer shows that color wherever nothing is drawn, instead of black,
to see what is transparent: a title over nothing, the edges of a key, a
fade from nothing. It is the viewer's alone (`Timeline.previewBackground`,
saved as `previewBackground`, red, green and blue in the timeline's
encoded values, only while it is on). Exports, renders and the timeline
nested in another draw over black as before.

In the viewer the frame is drawn over transparency and then put over the
color (`LayeredInstruction.background`), as After Effects shows a
composition's background: it shows where export shows black, and no
blend mode or transition mixes with it. Renders are drawn over black for
export, so a timeline with a background plays in the viewer from its
clips, never its renders (`ViewerSource.playsRenders`); they are still
planned and made for export, and a stretch heavy enough to need one plays
as it would before it was rendered.

## Dithering

A slow gradient, a glow or a fade has more tones than the 8 bits most
video is watched at, and rounded to them it shows bands. Timeline
Settings has **Dithering: Smooth gradients** (`Timeline.dithers`, off for
a new timeline, saved as `dithers` only while it is on). On, the last
step of each frame sets every value to one of the two levels beside it,
the nearer one more often, so the eye reads the tones between
(`OutputDither`).

- **To 8 bits in SDR, 10 in HDR**, whatever the export's own depth: a
  ProRes export holds the levels exactly, so an upload made from it at 8
  bits rounds nothing off. It costs the finer steps a ProRes file could
  have held, so leave it off for a master that will be graded further.
- **What is on a level stays there**: black, white, flat colors and
  letterbox bars take no noise. The pattern is the same on every frame,
  so a held drawing stays still, and a frame drawn after a seek is the
  one drawn in order.
- **The viewer, renders and exports alike.** The viewer draws such a
  timeline in half floats, as it does HDR ones, since 8-bit frames leave
  nothing between two levels; that is a little heavier to play. It is
  part of a render's key, and an export draws every frame rather than
  passing a clip's own through.
- **It doesn't take away bands the footage has already**; Surface Blur
  smooths those ([effects-blur.md](effects-blur.md)), and dithering then
  keeps them from coming back.
- A timeline nested in another is drawn as the outer one says. The Dither
  effect is something else: a look of a few visible tones.

Tested in `OutputDitherTests`.

## Not implemented yet

- A larger graph editor for curves on short transitions.
- Thumbnails of the frames in the transition footage lane.
- Trimming at a joined cut from the clips themselves (the transition box
  covers the edges; roll the cut instead).
