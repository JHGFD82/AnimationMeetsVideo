# The browser

Status: **built** (stages 1 to 6 of "Building it"; 2 to 6 not yet tried
on screen). Preset previews over generated test footage (stage 7) are
**planned**; presets now live in the Effects Library, so that work
belongs there (see "Previewing presets"). Replaces the library sidebar
described in [scene-cuts.md](scene-cuts.md) ("In the browser") and the
library parts of [timeline.md](timeline.md); their scene editing (merge,
split, sensitivity, Find Scenes Again) carries over unchanged.

The browser is the panel left of the viewer that holds what can go into a
timeline. It and the panel right of the viewer can each be resized by
their inner edge whatever tab is open, down to a minimum width; the
right panel keeps a width per tab. It works like Final Cut Pro's browser: every clip is a filmstrip
of thumbnails, skimming one shows it in the viewer, and a range of it can
be picked and dragged in. The main difference is that a drag's job is
set by the selection: a drag on what is selected moves it, and a drag
anywhere else picks a range.

## Names

- The **Browser** is the panel left of the viewer (formerly the
  "Library"), with the tabs **Assets** (formerly **Clips**), **Timelines** and
  **Generators**.
- The **Effects Library** is the panel at the right end of the timeline
  with the tabs **Effects**, **Transitions** and **Presets** (formerly
  the "browser", see [effects.md](effects.md)). Presets moved there from
  the browser, since like effects and transitions they go onto clips
  rather than making clips of their own.

## Tabs

The tabs sit at the top of the browser in the same tab bar as the side
panel's Inspector and Effects tabs (`PanelTabBar`). The chosen tab is
remembered; one no longer offered (a remembered Presets tab, from
before it moved) opens on Clips. In a browser too narrow for them the
tabs step down, so they stay clear of the buttons after them: smaller,
then one menu showing the chosen tab (`TabSegments`). While a pattern is
designed only Assets is offered (`BrowserTab.offered`), here and in the
View menu, since nothing in the others can go in it; the chosen tab is
back after. The side panel's
and the Effects Library's do the same, and the menu is as tall and as
wide in each.

- **Assets**: everything collected to use in the project: its media, in
  import order, and its shapes (see "Shapes"). With none yet, the
  tab says how to begin (import, or drag files from the Finder) and has
  an **Import Media…** button, as the + button and File > Import Media…
  (⌘I) do; the viewer's empty message points there too. Until its scenes are
  found, a video is **one clip**, usable as any other, with **Detecting
  scenes** and a progress bar across the top of its filmstrip while they
  are being found (shortened to "Detecting", then the bar alone, when a
  single small thumbnail has no room). Once they are found the clip is
  **replaced by its scenes**: the video's name becomes a heading with its
  info button at the line's far end, its description just before it
  (VoiceOver reads the scene count as its value), its info button (ⓘ, renaming it and setting its season,
  episode or order, see [file-info.md](file-info.md)) and its own menu
  (Add Whole Clip to Timeline, Rename, Edit Info…, Split
  Scenes, Cut Sensitivity, Find Scenes Again, Don't Detect Scenes,
  replacing the file), and **each scene
  is a clip** of its own (a "virtual clip", as in
  [scene-cuts.md](scene-cuts.md)) under it, in source order. A
  **disclosure triangle** beside the video's name (or Hide Scenes and
  Show Scenes in its menu, and for VoiceOver) hides its scenes, leaving
  the heading. A click on the video's name (anywhere on its line but
  its triangle and info button) selects the whole file,
  every scene of it listed, open or hidden (Command-click adds it to
  what is selected or takes it out, Shift-click extends the run to it),
  and the name is set in a blue box while the whole file is
  selected, as a file's name is while it is (`fileNameBox`, which also
  gives the name room around it to click); VoiceOver has a Select Whole File action. Hiding a video's
  scenes keeps them selected when all of them were, and drops a part of
  them, which nothing would show; the arrow keys pass over hidden
  scenes, Select All takes them in, and Show in Assets opens the
  video again. A series' and a season's heading (see
  [file-info.md](file-info.md)) has a triangle too, and closes and is
  picked the same way, and so have Openings and Endings, beside the
  seasons. A double-click on any of those headings opens or closes it
  too; on a video's name it opens the whole video in Split Scenes, as one
  on a scene or a clip opens that. A song's opens Beat Match, which is in
  its menu as well. A click on a triangle with Option opens or closes
  every heading of its level: all the videos, all the seasons (openings
  and endings with them) or all the series, which is in the menus of the
  last two as well. What is closed is remembered with the window's
  view state, as the Timelines tab's triangles are. Finding
  scenes again shows the whole clip until they are found. Audio files are
  clips with a waveform in place of thumbnails.
- **Timelines**: the project's timelines as a tree (`TimelinesList`): the
  main timeline first, then those no timeline embeds, each with the
  timelines it embeds under a disclosure triangle, open to start with.
  Which triangles are closed is remembered with the window's view state,
  so they stay closed across switching tabs, hiding the browser and
  opening the project again.
  Each timeline is listed once: one embedded in several timelines sits
  under the one nearest the top. Each row has its name, its duration and
  its settings (frame size, rate and colour space). The active one is
  marked **Open**. Timelines are **selected as clips are** (see
  "Selecting"): a click selects one, Command-click adds or takes one out,
  Shift-click selects the run between, and Up and Down move the selection
  (Shift extends it). A **double-click opens** a timeline in the editor;
  clicking doesn't embed it. **Embed in Active Timeline** (into the
  timeline open in the editor; to put them in another, drag them onto
  it, see "Dragging") and **Duplicate
  Timeline** act on everything selected when the row under the menu is;
  timelines embedded together go back to back on one new layer at the top,
  in the tab's order, from the timeline's start. None goes in while any of them
  would put a timeline inside itself, however deep.
  A click on the name of the only timeline selected (after a moment, so a
  double-click still opens), Return, or **Rename Timeline** in its menu
  renames it: the name
  becomes a bordered field over it, Return or clicking away keeps the new
  name, Escape puts the old one back. A timeline just made of clips by
  **Put in New Timeline** is named the same way at once: the browser goes
  to this tab, selects it and opens its name with all of it selected, so
  typing replaces "Nested 1" (`TimelineNaming`). The timeline worked in
  stays open. Its menu also has **Open**,
  **Open in New Window** (a second editor on that timeline, sharing the
  project with its window: the same undo, so ⌘Z in either undoes the last
  edit made in either, and it closes when the project's window does; its
  title names the timeline it has open, which may change; `TimelineWindow`; Project Settings, Replace Media and their notices
  open on whichever of the two was last in front, `projectDialogs`),
  **Embed in Active Timeline** (disabled where it can't be: it is empty,
  or would contain the active one) and **Duplicate Timeline**, which
  puts a copy below it ("Main copy", "Main copy 2") with new IDs
  for its layers and clips, sharing the timelines it embeds (effects that
  follow the beats or sound of its layers follow the copy's), and
  **Delete Timeline** (see "Removing").

  **Layout**, in the view options under Sort by while this tab is open
  (`TimelinesLayout`, remembered between launches; the other tabs have
  nothing to nest, so they don't offer it), shows the tab one of two
  ways:
  - **Filmstrips** (the default, `TimelineFilmstrips`): each timeline is a
    filmstrip as a clip is, in the tree's order read top to bottom, its
    name, **Open** mark and settings above it and its duration on its
    first thumbnail. The pictures are the timeline's own frames, made
    from a composition built of it (`TimelinePreview`) at the time per
    thumbnail and size the Assets tab uses, drawn by the compositor at
    that size rather than at the timeline's and shrunk (shrinking a
    full HD frame that far, AVFoundation returned some of them as
    blocks of stale memory). It is built again only when
    something it draws changes (its own clips, or the timelines it nests
    or its effects take), values included, so editing one timeline
    leaves the others' strips alone. It waits for edits to settle (half
    a second after the last) and builds once for a run of them, a build
    overtaken by a newer one is cancelled, and a strip keeps its old
    pictures until the new ones are made. Edits reach the previews from
    the editor (`TimelinePreviews.projectChanged`), since the browser
    isn't redrawn while only values change. With the tab out of sight
    no preview is kept or built. Skimming, ranges, Option-arrows, I, O and Escape work as on
    clips; a range picked of a timeline adds **Embed Range in Active
    Timeline** to its menu, which embeds only that stretch, the rest
    kept past the clip's trims for transitions to draw on. Timelines
    drag as clips do (see "Dragging").
  - **Tree**: the tree described above, each row its icon, name, duration
    and settings, with no pictures.
  A **pattern** is among the assets, not here (see "Patterns"); a timeline
  that only patterns embed is at the tree's top.
- **Generators**: **Text**, **Shape** (a click offers Rectangle, Ellipse,
  Polygon, Star and Path), **Waveform**, **Pattern** and **Solid**, one tile
  for each designer that makes something from nothing, and a Solid, which
  has none (`NewObjectTile`). A click makes one at the playhead and opens
  it in its designer. They aren't effects but clips of their own (a graphic clip,
  see [graphic-layers.md](graphic-layers.md)), so the Effects Library
  doesn't list them (`GeneratorsList`, `EffectKind.generators`).
  - **Dragged** onto the timeline's video area, one makes a five-second
    clip where it lands: on the layer under the pointer, landing as a
    clip moved there would (inside a clip it goes to the nearer edge and
    what follows moves right), or below the layers on a new one at the
    bottom. A layer that can't take it (an adjustment layer) gets a new
    layer above it (`EditingProject.addGenerator`).
  - Dropped on **footage** (or a nested timeline), it goes on a new layer
    just above that clip's, at the drop, since only a text or shape clip
    takes one in its stack. Dropped on a **text or shape clip**, it joins
    that clip, below what it draws, so text can follow the path of a
    shape above it.
  - **Clicked**, it makes a clip at the playhead: on the current layer
    where there is room, else on the next layer up with some, else on a
    new one at the top ([graphic-layers.md](graphic-layers.md), "Where a
    new one goes"). **Add to the Selected Clip** in its menu puts it in
    the selected text or shape clip instead. Both are VoiceOver actions
    too, the first the tile's default.
  - Clicked or dragged, it opens in its **designer**, which is where these
    are made. The new clip is an undo step of its own, so the designer's
    Cancel leaves it as it was made. A Solid has no designer.
  - The drag travels as an `amv-generator:` URL (`GeneratorDragPayload`),
    which no effect drop target reads as an effect.

## Shapes

After the footage, the Assets tab lists the project's objects by type, each
type under a heading of its own and only when there is one: **Shapes**,
**Text**, **Waveforms**, **Drawings** (SVG files), then **Patterns** (below).
The first four (`ShapeAssetType`) have a tile for every clip of them on the
project's timelines and in its patterns, drawn as it is (`ShapeAssets`,
`EditingProject.placedShapes(activeIn:)`). Text designed together with a
shape is a shape.
A shape is there as long as its clip is. **Every copy is a shape of its
own**, however it was made (pasted, duplicated, dragged, put in a pattern, or
copied with its layer or timeline), with a tile of its own, and nothing ties
it to what it was copied from: changing or deleting one never changes the
other. Footage and patterns are the other way round: each is listed once,
and its clips all play it. What a shape is cut into with the blade are
pieces of the one shape (`TimelineClip.splitFrom`), listed once until text
in one says something else.

- **Double-clicked**, it opens in its designer (Shape, Text or Waveform),
  on the timeline it is on, which is shown first. While a pattern is
  designed a double-click does nothing.
- **Add a Copy at the Playhead** in its menu, or Return once it is picked,
  puts a copy at the playhead of the timeline in front, as long as the
  original where there is room (five seconds at most), or in the pattern
  being designed for all of its length: the way to bring a shape into a
  pattern. The copy is selected, and when it starts with the original on
  the same timeline, which it then hides, a note says so.
- **Dragged** onto the timeline's video area, a copy goes where it lands,
  as long as the original: on the layer under the pointer, or a new one
  past the layers; dropped on a clip, on a new layer over it. In a pattern
  it is on a layer of its own for all of the pattern's length. Generators and
  files land by the same targets (`LayerMediaDropDelegate`,
  `NewLayerDropRow`). The tiles' drag is AppKit's (`ShapeDragSource`), as
  the strips' is.
- There is no Duplicate beside it: that made the same thing. (Copies in
  patterns once followed the shape they came from, and copies were listed
  and deleted as one with it.) Stills and sounds have **Duplicate**: the
  same file listed twice, each with its own name, info and keywords
  (`duplicateMedia`).
- Its picture is skimmed as a clip is (see "Skimming").
- **Find All** and **Delete** in its menu are for it alone (see
  "Finding uses" and "Removing"); Delete also deletes the one picked.
  While a pattern is designed there is no Delete.
- They are hidden while a keyword filter is on, since keywords are
  footage's, and so are the patterns.

**While the Shape Designer is open** the browser stays lit and working,
with the viewer, and has only these (`DesignerAssets`): a double-click puts
a copy of one in the design, in front of the shapes picked. The clip being
designed isn't listed, nor are clips with nothing to work on there.
Footage, patterns and timelines, which can't go in a design, are back when
it closes.

## Patterns

A **pattern** ([pattern-designer.md](pattern-designer.md)) is the last type
of the Assets tab (`PatternAssets`): a tile with its first frame, in the
browser's order. **New Pattern** (the Design menu, or the Pattern tile of
Generators) makes one. Underneath it is a timeline, and it is used as one:

- **Dragged**, it goes where a timeline dragged there would; **Embed in
  Active Timeline** in its menu, or Return, puts it on a new layer of the
  timeline in front, with a note where it can't go.
- **Double-clicked**, it opens in the Pattern Designer. The pattern being
  designed isn't listed meanwhile, and the others can't be opened or
  deleted.
- Its picture is skimmed as a clip is (see "Skimming").
- Its menu has **Open in New Window**, **Rename Pattern** (or a click on the
  name of the one picked), **Duplicate Pattern**, **Find All** and **Delete
  Pattern** (or Delete), which asks first when anything uses it.

## Rules

Faint engraved rules (`Groove.Weight.rule`, a little deeper than the
track area's layer separators; `BrowserRules.swift`) hold each tab's
contents in place:

- **Assets**, side by side: each row sits on a shelf run the well's full
  width, with a rule down between clips. A video's name has a rule over
  it; there is no shelf under the row before it, so the seam has one.
- **Assets**, as filmstrips: a rule over each clip's title, parting it
  from the clip before, but none between a video's name and its first
  scene, which belong together (`ClipsTabModel.rules`).
- **Timelines**: in the tree, a shelf under every row, the full width
  whatever its depth; as filmstrips, a rule over each timeline but the
  first.
- **Generators**: a rule down between tiles and a shelf under each, so
  the tiles sit in cells. The tab works out how many fit to a row itself
  (`GeneratorsList.columnCount`) to know which tile starts one.

No rule tops a list; the well's shading does.

## Sorting

**Sort by**, at the top of the browser's view options, orders the clips
(`BrowserSort`, remembered between launches): **Date Added** (as imported,
the default), **Name** (as the Finder sorts, so "Shot 2" before "Shot 10"),
**Duration** (the longest first), **Kind** (video, then stills, then
sound, each by name), **Keywords** (clips with keywords first, by their
first keyword; see [keywords.md](keywords.md)) or **Series** (by series, then
season, episode and order, those with none last by name; see
[file-info.md](file-info.md)). Whatever the order, once any file is in
a series the files of each series are gathered at the top under its
name, their headings set in by what they are under, the rest after them in the order chosen.
A video's scenes stay in
source order under it. Over the list, a filter bar searches names and
keywords and shows only clips with the keywords picked
([keywords.md](keywords.md#filtering)).
Sorted by name, the Timelines tab lists each level of its tree by name
too, the main timeline still first; the other orders leave timelines as
they were made.

## Filmstrips

Each clip is a filmstrip: one thumbnail for each stretch of its time, the
stretch set by **time per thumbnail** in the browser's settings. A
filmstrip wider than the browser wraps onto further rows, as in Final Cut
Pro, so a long clip takes more rows rather than a wider panel.

- **Time per thumbnail** steps, from the slider's right end to its left:
  **All** (one thumbnail per clip, its first frame, with the clips side
  by side; see below), **1 min**, **30 s**,
  **10 s**, **5 s**, **2 s**, **1 s**. Each step
  is about two to three times the next, so each notch of the slider changes
  the view by a similar amount, the way the sensitivity slider is
  exponential. 1 s is the finest: finer steps make a 10-minute clip 1,200
  thumbnails and more, and skimming already gives frame-level detail.
- Each thumbnail shows the frame at the start of its stretch. Every
  thumbnail is full size: the last one, which may cover a shorter stretch,
  and a clip (or scene) shorter than one interval, which is one thumbnail.
  A shortened thumbnail is too small to read.
- **Side by side.** At **All**, each clip is its title over its one
  thumbnail, and clips sit side by side, as many to a row as fit
  beside the indent of the name they are under, 12 points apart across and down
  (`ClipsTabModel.gridSpacing`), instead of one clip a row. Clips differ
  in width (see Thumbnail size), so a row takes them until the next
  wouldn't fit. Each takes at least 56 points across
  (`ClipsTabModel.minimumColumnWidth`), its thumbnail at its own shape
  on the left, so the name and duration of footage shot upright still
  read beside its thin picture. A video's scenes fill rows under its
  heading; the clips listed whole between headings fill rows of their
  own. Titles are cut short to that width. Left and Right go through
  clips in reading order, and Up and Down to the nearest clip in the row
  above or below. Show in Assets goes to the
  row holding the clip (`ClipsTabModel.lineID`). At other steps each
  clip's filmstrip is a row of its own, wrapping as above.
- **Scenes** have no title line: a scene's number sits in a faded tab in
  the top left corner of its first thumbnail (`SceneBadge`), with a hand
  beside it when its start was set by hand. The heading over the scenes
  already names the video, so "Scene" said nothing more. The tab doesn't
  take clicks, which go to the thumbnail under it; to VoiceOver it is
  still the scene, read as "Scene 3 of Skate.mov".
- **Thumbnail size** (in the settings): small, medium and large heights.
  Every thumbnail is that height and as wide as its footage's shape as
  shown (`FootageAspects`, read once a file: pixels that aren't square
  stretched, a turned track turned), held to 3:1 either way; sound, and
  footage whose shape isn't read yet, is 16:9.
- The **duration** sits in the bottom-left corner of the clip's first
  thumbnail, in a shaded box, as a timecode at the clip's own frame rate,
  the same size as a scene's number.
- Scenes are found once for each change to what they come from (the
  asset's edits, the sensitivity, the scores) and remembered
  (`SceneCoverageCache`), not found again on every redraw.
- The list itself (each asset's clips, what the timelines use of them,
  and the lines they are drawn as) is worked out again only when what it
  comes from changes: the media, the sort, the sensitivity, the scores,
  the timelines, the width (in 4-point steps) or the thumbnail settings
  (`ClipsTabModel`, kept by `Memo`). Picking, skimming and dragging out a
  range redraw only the rows whose clip or pick changed (`ClipTitleRow`
  and `ClipStripRow` are Equatable). A row of clips side by side is
  compared by what it shows and what its menus read
  (`ClipsTabModel.GridRowInputs`), so trimming a clip on the timeline
  redraws only the rows whose underlines it moves.
- Each layer a thumbnail is made of costs time as it scrolls into view, so
  the first thumbnail's rim and duration are drawn in one canvas
  (`FilmstripMarks`), and the rules between a row's clips as one shape
  (code-review-notes.md, F207).
- Thumbnails are made as they scroll into view, at the size drawn, and
  kept in memory. A video's are also written as small JPEGs to the user's
  Caches folder (`ThumbnailStore`), so opening the project again doesn't
  decode them all again. They were kept in memory only at first, small
  frames being thought cheap to make: they are small, but one from
  long-GOP footage takes decoding every frame since its keyframe. Nothing
  goes in the project, so the data kept per asset is as small as before,
  and it can all be made again ([README](README.md), "Shared principles").
  A file's are named for its path, size and date, so a changed file's
  aren't shown; the files least recently used go past 200 MB in all, and
  none are written while the disk is almost full. Stills (read quickly as
  they are), pictures that are see-through or have more than 8 bits a
  channel, and files in the temporary folder aren't written.
- The settings popover (a button in the browser's tab bar) holds time per
  thumbnail and thumbnail size. Both are app-wide preferences, not part of
  the project.

## Skimming

Moving the pointer over a filmstrip **skims**: the viewer shows the frame
under the pointer, following it continuously, with no click. The pointer's
position along the strip is time in the clip, row by row, on the clip's
nearest frame. Leaving the browser returns the viewer to the timeline at
its playhead, and nothing on the timeline changes. A thin line in the
playhead's colour marks the skimmed frame on the strip, and the viewer
shows the clip's name and the time skimmed to (in the asset's original
time, as the browser's ranges are).

Skimming in the browser's view options (and the Settings window's
Browser tab) turns following the pointer off. A click then shows the
frame clicked, and the arrow keys step from it; it stays shown when the
pointer leaves the browser, so it can be looked at, until the browser
loses the keyboard, another panel than the browser or viewer is clicked
(the timeline never takes the keyboard), the timeline starts playing
(`BrowserSkimEnding`), the timeline is skimmed, or the browser shows
another tab.

The browser hears the pointer leave from the window's moves as well as
from SwiftUI's hover (`onPointerLeaving`), which could miss it. Skimming
the timeline ends the browser's skim whatever the browser heard, so the
viewer never shows a clip over the timeline being skimmed.

A strip, or a tile, is told of the pointer from the moves the app gets
(`StripPointer`), not by AppKit's tracking areas alone: those could stay
quiet after a drag over the scene splitter, or once the window had lost
the keys and got them back. Only the strip a click there would go to
hears it, so nothing under a designer, a popover or a sheet is skimmed.

Nothing skims while another app is the active one, nor does anything else
in the app's windows follow the pointer, scroll or take the click that
brings the app forward (`InactiveMouse`).

- Skimming plays from the clip's file with its own player (`BrowserSkim`)
  shown over the viewer's picture, so frames follow the pointer without
  rebuilding the timeline's composition. A timeline is skimmed as the
  viewer draws one, at most 1920 pixels across. Seeks go one at a time and only
  the newest waiting move is sought next, so a fast pointer skips frames
  rather than falling behind. They are exact while the pointer moves
  slowly; while it moves fast they may land a little off, on a frame
  quicker to get to but never outside the clip or scene skimmed, and the
  exact frame follows once it rests for a tenth of a second or play
  starts. This is how the timeline is scrubbed too (`ScrubPacing`;
  [rendering.md](rendering.md), "Rough, then exact").
- Starting to skim stops the timeline if it is playing; its playhead
  stays where it was.
- Space while skimming plays the clip from the skimmed frame, in the
  viewer, to the end of its file and stops there. A scene plays on into
  the scenes after it: the line moves from scene to scene, and the list
  scrolls to keep it in view. Space again stops it, and from the file's
  end it plays the clip (or last scene) from its start. Moving the
  pointer again goes back to skimming. The scene splitter still plays
  only what it shows.
- With the browser the active panel and nothing skimmed, Space, **J** and
  **L** play the clip last clicked or stepped to with the arrows, from
  the start of its range or of the clip, as if it were skimmed there.
- **J**, **K** and **L** while skimming play the clip backward, stop it
  and play it forward, as they do the timeline (`BrowserSkim.shuttle`):
  again, twice as fast each time, up to eight times, as the file allows.
  Backward play goes on through the scenes before, to the start of the
  file. With nothing skimmed they are the timeline's. The timeline's key
  monitor hears them first and passes them on.
- The viewer shows the very frame skimmed to or stopped on: seeks aim a
  quarter of a frame into it, since frame times at 23.976 frames a second
  fall between the 600ths of a second times are kept in, and a seek
  rounded down showed the frame before.
- At a strip's very end the viewer shows, and plays the sound of, the
  clip's last frame, never the next scene's first. The skim position is
  still the end, so O there, or a range dragged there, takes in that last
  frame.
- Skimming plays a grain of the clip's own sound at each frame skimmed
  to, as moving the timeline's playhead does (docs/audio.md,
  "Scrubbing"), read from the file (the reference movie for a Matroska
  file), out of the playback device. A frame is heard once however many
  moves of the pointer cross it. Skim Audio in the browser's view
  options turns it off; it is set under Skimming, and with skimming off
  it is greyed out and frames clicked or stepped to are silent. A sound clip skims with a waveform symbol in the
  viewer.
- Dragging out a range shows its moving end in the viewer, as skimming
  does. Dragging clips out of the browser returns the viewer to the
  timeline they're dropped on.
- Opening a timeline, however it is opened, ends the skim, so the viewer
  shows the timeline opened at its playhead. A timeline opened by
  double-clicking its strip isn't skimmed again until the pointer leaves
  that strip, though it is still under the pointer.
- A **still** under the pointer is shown too, by the same rules
  (`StillPreview`). It has no time to move through, so no line or time is
  shown and there is nothing to play; picked and not pointed at, it leaves
  Space to the timeline.
- The **tiles** after the footage are skimmed across their pictures by the
  same rules (`TileSkimmer`): shapes, text, waveforms, drawings and
  patterns. The pointer's way across is time in the clip; a click with
  Skimming off shows the frame clicked; Space, J, K and L play it;
  Option-Left and Option-Right step the one picked; Escape, a drag or
  opening it ends it, and one opened isn't skimmed again until the pointer
  leaves it. They have no ranges, so I and O do nothing. A pattern with
  nothing moving is one frame, without a line.
- A shape is shown as its clip is on its timeline, in place and moving, with
  the pictures of the other layers left out
  (`EditingProject.showingAlone`). The sound around it is kept for effects
  that follow it, but isn't heard, except with a waveform, which draws it.
  It is built the first time the pointer reaches the tile and again after
  an edit to what it draws; the last eight are kept
  (`NestedTimelinePreviews.preview(ofShape:in:)`).
- While the Shape Designer is open its shapes aren't skimmed: the viewer is
  showing the design.

## Selecting

- **Click** selects the whole clip: on its strip, or anywhere on its
  title's line. A whole file selected has its name in a **blue box**
  (`fileNameBox`), drawn past the name a little each way, so a selection
  shows at a glance; a click takes the file a few points past its line
  too, into the room between lines (`onMouseDown(outset:)`). The one clip selected has a **handle
  at its left and right edge**: dragging one in selects a range of the
  clip, from the other edge. Several clips selected together have none.
- **Renaming** a clip works as in the Finder: a click on the name of a
  clip already selected (after a moment, so it isn't taken for a
  double-click) makes it a bordered field over the name, as do Return
  with the one clip selected and **Rename** in its menu or its
  heading's; Return or clicking away keeps
  the new name, Escape puts the old one back. It renames the asset, not
  its file. Scenes are numbered, so only whole clips and headings have a
  name to change.
- **Clicking off the clips** (between or below them) selects nothing.
  **Double-clicking** there, or on the empty tab of a project with no
  media, opens the import dialog.
- **Command-click** adds a clip to the selection or takes it out. A
  quick Command-click that slips into a drag before it is let go still
  adds the clip, keeping the rest, and the drag carries them all, as in
  the Finder; a Shift-press that drags extends the run the same way
  (`BrowserSelection.joinForDrag`).
- **Shift-click** selects every clip from the last one clicked to this one,
  in browser order.
- **Dragging across a clip that isn't selected** selects a **range** of
  it: an outlined span with a handle at each end. So does dragging across
  a clip that has a range, outside the range, and Option-dragging across
  any clip, selected or not. Once the mouse is let go, the handles can be
  dragged to change the range's length, snapping to frames; the pointer
  becomes the resize cursor over them. I and O set the same ends from the
  keyboard. On a narrow range the handles take a third of it each, so its
  middle can still be dragged. A drag picks within one clip or scene;
  making a range clears any other selection. A press must move a few points
  before it picks a range, so a slightly unsteady click is still a click,
  and a range dragged out shorter than a frame picks the whole clip
  instead (sound, which has no frame rate, counts thirty frames a second).
- **A range can run over several scenes** of a video, such as an opening:
  press I in the scene it starts in and O in the one it ends in. It is
  shaded on every strip it crosses, with a handle only where it starts
  and ends, and dragging or clicking any part of it, E, Add Range to
  Timeline and keywords take all of it as one piece. It is kept as the
  scene it starts in and an end that may lie past that scene's
  (`ClipsTabModel.rangePart`), so splitting or merging scenes inside it
  changes nothing of it, and scenes a filter hides in between are in it,
  as they are in playing. A handle dragged stays within the scene it is
  on; I and O move an end to another. **X** selects the whole clip and
  forgets the range, as in Final Cut.
- **Mark as Opening** and **Mark as Ending**, in a clip's menu, take the
  range or the scenes selected out of the episode's list and list them
  once for the series, as OP and ED (see [credits.md](credits.md)).
- **Clicking** a clip outside its range selects the whole clip again,
  dropping the range. Clicking inside the range keeps it.
- **Command- or Shift-clicking** another clip while one has a range
  selects whole clips: the one with the range and the one clicked (or the
  run between them), dropping the range.
- **Each clip remembers its range.** Moving the selection off a clip
  that has a range (clicking another, Command- or Shift-clicking, Up and
  Down, ⌘A, clicking off the clips) keeps the range, and coming back to
  the clip with a plain click or Up and Down picks it again, as Final
  Cut's browser does. A click on the clip outside its range, which drops
  it, forgets it; a new range replaces it. A Command- or Shift-press
  that drags a clip, and Show in Assets, take the whole clip, not
  the range it remembers. Timelines' filmstrips remember theirs the same
  way; the tree, which shows no ranges, selects whole timelines. The
  ranges outlast switching tabs and hiding the browser, and are saved
  with the window's view state, so they come back when the project opens
  again (see [project-package.md](project-package.md), "View state").
  Those of media taken out, scenes merged or found again, and timelines
  deleted are forgotten, and a file shortened since holds its ranges to
  its new length. A range over several scenes comes back with the scene it
  starts in.
- **Show in Assets** in a timeline clip's right-click menu (or
  **Shift-F** with the clip selected, as Final Cut's Reveal in Browser)
  switches the browser to its Assets tab, picks the footage the clip plays
  and points it out: the whole clip or scene when the timeline clip plays
  all of it (to within half a frame), a range of it when only part, and
  every scene from first to last when it plays across several
  (`ClipsTab.reveal` and `ClipsTabInteraction.revealSelection`, through
  the `revealInBrowser` notification). A pattern finished in the Pattern
  Designer that the timeline doesn't use yet is shown likewise, among the
  patterns.
- **The file's name stays in sight**: while anything under a file's name
  shows (its scenes, or a whole clip's filmstrip), the name is kept at the
  top of the list, until the next file's pushes it off, and works as it
  does in its place (`ClipsTabModel.sections`, drawn by
  `ClipsTabLines`). An opening's or ending's is kept likewise; a series' and a
  season's heading scrolls away. What the arrow keys, or playing, scroll
  up to goes under the name, not behind it (`ClipsTabPlace.target`).
- **Pointing a clip out**: what Show in Assets went to, a scene picked in
  the scene splitter, a freeze frame just made and a pattern just finished
  wiggle once (`PointedOut`). The list doesn't scroll there, which would draw
  every clip on the way: it goes there in one step, the clip in the middle
  of the view, and stays put when the clip is in view already
  (`ClipsTabPlace.shows`). A scene clicked in the splitter that was picked
  already isn't pointed out again. The wiggle takes 0.8 s: a picture of
  the thumbnail grows to four times its size over the whole window, turning
  quickly from side to side, and goes back into place. It is kept within
  the window, and grows less only where that has no room. It is Core
  Animation's, on a layer over the window (`WiggleView.lifted`), which
  takes no clicks, and the picture is taken again for the first half
  second while its frames may still be read. With Reduce Motion on, the
  thumbnail's rim lights up instead.

## Scrolling

**Built.** Only the lines in the Assets tab near what shows are drawn, each
where it belongs (`ClipsTabLines`): where every line is, and how long the
list is, is worked out from the lines themselves (`ClipsTabLayout`), with a
name's or a note's height measured once it is drawn and taken from others
of its kind until then. So the scroll bar counts everything listed, freeze
frames, shapes, solids, text and patterns included, and wherever it is
dragged shows what is there. A lazy stack guessed the height of what it
hadn't drawn: on a long list the bar's range jumped by a third as it went,
and the bottom stayed blank until it was scrolled again.

## Freeze frames

**Built.** Stills made by Add Freeze Frame (`MediaClip.isFreezeFrame`, saved
with the project) are listed after all other media under **Freeze Frames**,
which closes as a series' heading does, in the order the list is sorted in,
and whatever series their file info gives. One whose file is replaced is a
picture like any other, and is listed with them. One just made is picked
and pointed out there; its heading is opened for it, and the filter cleared
if it hides it.

## Dragging

Timelines drag as clips do, from either layout of the Timelines tab: a
timeline (every selected one when it is selected), or a range picked of
one, goes onto the timeline as an embedded clip at the drop, on the layer
under the pointer or a new video layer, with the same preview and
pushing aside (`MediaPiece.timeline`, through `MediaDragPayload`). A
timeline can't go into itself or into a timeline it is drawn into, so
such a drop does nothing. In the tree, and by a timeline's name in
filmstrips, the drag carries whole timelines; on a strip it follows the
rules below. Dropped on an effect that takes an input, the first timeline
dragged becomes the input. A still pattern, which has no length, goes in
as long as a still, five seconds (`EditingProject.embeddedLength(of:)`).

Dropped on **another timeline in the Timelines tab** (its row in the
tree, or its name or strip in filmstrips), the timelines dragged go into
that one, open or not, as **Embed in Active Timeline** puts them in the
open one: back to back on one new layer at its top, from its start
(`timelineDropTarget`, `EditingProject.canPlaceAll`). While the drag is
over a timeline that can take all of it, the timeline is outlined in the
accent colour; over one that can't (itself, or one inside what is
dragged) nothing lights and the drop does nothing. The first new clip is
selected when the timeline it went into is the one being edited.

- **Dragging** a selected clip drags the **whole clip**, wherever on it
  the drag starts, along with every other selected clip. A clip that
  isn't selected has to be clicked first; dragging it picks a range (see
  "Selecting"). Command- or Shift-dragging one adds it to the selection
  instead, as the click would have, and drags the lot. Only the timeline and the clip bin
  ([clip-bin.md](clip-bin.md)), which opens as a clip is dragged, take a
  drag: one let go anywhere else adds nothing.
- **Dragging from inside a range** (its middle, not its handles) drags only
  that range.
- What follows the pointer is **one thumbnail**: the first clip's picture
  at its start, or for a range the nearest picture made (a range seldom
  starts where a thumbnail does); for sound or music, a tile of its colour
  with a waveform icon. With a count when several are dragged. Over an **existing layer** that would take them, the
  thumbnail goes and the layer draws the clips where the drop would put
  them (`landing(of:onLayer:in:at:)`, the drop's own rule), outlined;
  anywhere else, the new-layer row and zone included, it stays a
  thumbnail. Clips in the way move aside as they do for a clip dragged
  within the timeline, by the same rule. The drag's contents and the layer it is over are shared
  through `MediaDragSession`, since a drop target can't read a drag before
  the drop.
- **Several clips** are dropped back to back on one layer **in browser
  order** (the order of the Assets tab, scenes in source order), whatever
  order they were selected in. Drops follow the timeline's rules for where
  a clip lands ([timeline.md](timeline.md)).
- **Add to Timeline** (context menu, or E), and **Add Whole Clip to
  Timeline** on a video's heading, add without dragging
  (`EditingProject.addAtPlayhead`). The clips go **at the playhead, on the
  bottom layer** of their area: Video for pictures, Sound for sound (never
  Music, which only a drag puts sound on). Adjustment layers, which take
  no footage, are passed over.
  - They land as a drop there would: inside a clip they go to its nearer
    edge, and the clips from there on move right to make room. Clips tied
    to the music hold still, so the new ones take a gap beside them.
  - Where that layer has no room, or the area has no layer, they go at
    the playhead on a new layer at the bottom of the area.
  - Past the end of everything they still start at the playhead, leaving
    a gap before them.
  - **Video and sound selected together** go as they do dropped together,
    since no one layer takes both: as one run from the playhead, each
    starting where the one before it ends, on a new layer at the bottom
    of each area. Nothing already there moves.
  - Layers can't be locked, so none is skipped for that. A hidden layer
    takes clips as it does dropped ones, and they stay hidden with it.
  - The playhead stays where it is, so clips added one after another
    without moving it end up with the last one first. Selected together
    they go in the browser's order.
  - The area scrolls up or down to the layer they went on, and lights up
    its row if it is new and was out of view (`NewObjects`).
  - It is one step to undo, the clips moved aside included.
  - Return never adds: it renames, as in the Timelines tab and the Finder.
- **Add to Clip Bin** (context menu) puts the same clips in the clip bin,
  to use later.
- **Change Timeline to 23.98 fps** (the video's own rate), in the menu of a
  video, its heading or a scene, gives the timeline that frame rate, as
  one undoable edit that moves what is on it onto the new frames
  (`FrameRateMenu`, `EditingProject.matchFrameRate`; see
  [timeline.md](timeline.md)). Its frame size and colour space stay. With
  several timelines it is a submenu of them with the rate each has now,
  the open one first; one already at the rate is dimmed. With several
  clips selected, the rate is that of the one under the menu. VoiceOver's
  action changes the open timeline.
- **Mute added video sound** (in the view options, and the Settings
  window's Browser tab; off by default) puts video clips that have sound
  on the timeline with it muted (`TimelineClip.soundMuted`). The sound
  stays linked, not removed: Unmute Sound in the clip's menu plays it
  again, and detaching it unmutes it on its new sound layer
  ([timeline.md](timeline.md#linked-and-detached-audio)). Video dropped
  in from the Finder follows it too; sound files are never muted.

### From the Finder

Movies, sound and still images dragged in from the Finder are imported
as **Import…** imports them (`MediaImportFlow`), copied into the project
when it copies imports (File > Project Settings), with the same question
before copying files that would use real disk space. Dropped on the
browser they go into the Clips list. Dropped on the timeline they go into
the Clips list and onto the timeline whole: on a clip, onto that clip's
layer at the drop time, landing as media from the browser would; in an
area, onto a new layer of the area's kind (below its layers, at the
bottom), or of each file's own kind when the area's doesn't suit them all. Files of other kinds are refused. SVG
files aren't media: each becomes a shape layer drawing it (see
[graphic-layers.md](graphic-layers.md#svg-drawings)), at the playhead
from Import… or a drop on the browser, and on the layer under the
pointer from a drop on the timeline.
If another timeline is opened while they import, they stay in the Clips
list only.

However they come in, files being imported are listed at the end of the
Assets tab (`MediaImports`, `ImportingClips`), each under its name with a
progress bar, until it arrives or fails. Import… and a drop on the
browser show the Assets tab as the import starts, from whichever tab was
showing. Most take a moment; a long
Matroska file takes seconds to index (see [matroska.md](matroska.md)),
and reports how far it has got. Other files' bars run until they're in.
Files that can't be read are skipped, and once the rest are in, one
Import Failed alert names each with the reason.

MP3 isn't imported (`MediaImporter.refuseMP3`): its sound plays badly
retimed (F146, F147 in `code-review-notes.md`). However MP3s come in,
one alert names them and offers **Convert to AIFF** (`MP3ImportPrompt`),
which writes each as a 24-bit AIFF (`MP3Conversion`) and imports that in
its place: into the project's `Media/` folder when the project copies
imports, otherwise beside the MP3, which is left as it is, a number
added to the name where it is taken. **Don't Import** leaves them out
and says nothing more. A movie whose sound is MP3 can't be converted
so, and is named in the Import Failed alert, as is an MP3 chosen as a
clip's replacement file.

## Used media

The part of each clip that **any timeline** in the project uses, nested
timelines included, is underlined in **red** along the bottom of its
filmstrip (`usedRanges(ofMedia:)`). It follows edits as they happen:
trimming a clip on the timeline grows or shrinks the line, and deleting the
last use removes it. A scene shows the part of the asset inside the scene.
A timeline's filmstrip in the Timelines tab is underlined where another
timeline nests it (`usedRanges(ofTimeline:)`).

## Removing

**Remove from Project**, in a clip's menu and its heading's, takes an
asset out of the project; **Delete Timeline** in a timeline's menu
deletes a timeline. Delete (or ⌘Delete) does either for what is
selected, as does Edit > Delete while the browser is the active panel,
and ⌘A selects everything listed first. Its uses go with it, so no clip
or effect is left pointing at nothing (`removeMedia`,
`deleteTimelines`):

- An asset's clips are deleted, in every timeline (their layers stay),
  effects taking it as their input let go of it, matte wipes reading it
  use noise again, and clips tied to it
  as their music are untied. Delete takes the assets wholly selected
  (every scene of one split into scenes, but for its opening and ending
  listed apart); a range or some of a video's
  scenes remove nothing. Its file stays where it was and its analysis in
  the package, so importing it again brings them back
  ([project-package.md](project-package.md)).
- Any timeline but the main one can be deleted. The clips embedding it
  are deleted and effects taking it as their input let go of it; the
  timelines it embedded stay. One deleted while open in an editor leaves
  that editor on the main timeline. **Delete Pattern** does the same for a
  pattern.
- **Delete Shape** (or Text, Waveform, Drawing) deletes the shape's clip, or
  every piece it was cut into (`deleteShapes`); its copies stay. A shape is
  there because a timeline has it, so this always asks.

What nothing uses goes at once. When the timelines use any of it, a
question comes first (`RemovalRequest`): it says how many times it is
used and in which timelines (or how many, past three), and what goes
with it, such as "It is used 3 times, in Main and Titles. Removing it
also deletes those 2 clips and takes it off the effect using it as an
input." Uses inside timelines deleted along with it aren't counted.
**Find All** there opens the list of those uses (see "Finding uses")
and removes nothing. Either removal is undone as any edit.

## Finding uses

**Find All**, in the menu of a clip, a heading, a scene, a timeline, a
pattern or a shape
(and a VoiceOver action on each), opens a floating panel listing where
the project's timelines use it (`UsesFinder`): one row per use, with the
timeline, the layer, whether it is a clip of it, the input of an
effect (named) or a matte wipe's matte, and its start, end and duration on that timeline, as
timecodes at the timeline's rate. A scene lists the uses that play some
of it; with several things picked, each has its own heading. It is
disabled when nothing uses them.

The list follows edits, undo and redo, and drops what is removed.
Double-clicking a row, or Return on it, opens its timeline in the editor
with its clip selected (`TimelineClipFocus`): the timeline zooms so the
clip fills the tracks but for a tenth of their width either side (as
close as the zoom goes for a short clip), centers it, scrolls its area
to it (showing the area if it was hidden), and lays a white light over
it that fades out in about a second and a half. With reduced motion the
light stays for that time and goes out at once. It is a table, so the arrow keys move through it
and VoiceOver reads it by row and column.

## Previewing presets

Presets are in the Effects Library's Presets tab (see
[effects.md](effects.md), "Copying and presets"). Resting the pointer on
one shows a card of what it holds (`PresetContents`), top of the stack
first: each effect's name (and its kind when renamed), whether it is
off, and the settings that differ from a new effect of its kind, with
animated ones marked. VoiceOver reads the same as the row's hint. That
card is built. The rest of this section is planned for the Presets tab
(`PresetsList`) and isn't built yet: today a preset's row shows a preset
symbol where its thumbnail would be.

A preset's tile shows a thumbnail of the preset applied to **generated test
footage**: pictures the app draws itself (colour bars, a gradient and
moving shapes), so nothing is bundled and previews work in an empty
project. Skimming a preset shows that footage with the preset in the
viewer, playing in a loop.

When the bottom effect of a preset changes how the clip combines with what
is below it (a blend mode, a matte, or another effect that draws nothing
on its own), the preview uses **two pieces of test footage**: the preset is
applied to the upper one, over a different generated pattern below, so the
effect is visible.

The test footage is a few seconds long, made once per launch at a small
size into a temporary folder, and never saved with the project.

## Keyboard and VoiceOver

Following [accessibility.md](accessibility.md):

- Home and End scroll the Assets tab to its ends, leaving the selection
  as it is, as they do in the Finder.
- Up and Down move the selection by the rows on screen, headings
  included (`ClipsTabModel.stopRows`); Shift extends it, going past open
  headings and taking all that is under a closed one. On a heading, all
  that is under it is picked, as a click there picks it. The list scrolls
  no further than it takes to show where the selection went.
- Left and Right go along clips side by side. On a heading, Right opens
  it, then goes to the first row under it, and Left closes it, then goes
  out to the heading over it: from a scene, Left again and again goes out
  through its video and season to its series. A clip with a filmstrip of
  its own has only Left, out to its heading. A clip hidden by closing its
  heading leaves the keys at the heading.
- Return renames the one clip selected; E adds the selection to the
  timeline at the playhead; ⌘A selects every clip;
  Delete removes what is selected, asking first when it is used (see
  "Removing").
- In the Timelines tab, Right and Left show and hide the timelines the
  selected one embeds, as the triangle does; Right on an open one goes to
  the first under it, and Left on a closed one, or one with none, out to
  the one it is under. Option-click a triangle to open or close them all.
  The arrow keys scroll both of its layouts too. The tree is drawn as a flat
  list with triangles of its own, so a click on a nested row is taken as
  on any other: rows in an outline view's disclosure groups had their
  clicks taken by it, and double-clicks on them often didn't open.
- With a clip selected, **Option-Left** and **Option-Right** move a skim
  position through it a frame at a time (ten with Shift), shown in the
  viewer as skimming is; it starts at the clip's range, or its start.
  **I** and **O** set the start and end of a range at the skim position,
  or at the skimmed frame under the pointer, or the frame on screen while
  it plays. The frame I is pressed on is the range's first; the one
  before the frame O is pressed on is its last. The range's other end is
  kept, in whichever scene of the file it is; when there is none, or it is
  on the wrong side (I past the range, for the next one), it is the
  clip's own. **X** selects the whole clip, dropping the range. **Escape** stops skimming, as does moving the
  selection or leaving the browser.
- Each clip is one accessibility element, read as its name, duration, how
  much of it is used, and its range when it has one, with actions for Add
  to Timeline (its range when it has one, else the selection it is in, as
  its menu does), Skim Forward and Skim Back (a second at a time; shapes and
  patterns have these too), and Set
  Range Start and Set Range End at the skim position. The viewer reads as
  skimming the clip, with the time as its value.
- A clip and a heading have Remove from Project and Find All actions
  too. A timeline, in either layout, has actions for Embed in Active
  Timeline, Rename, Duplicate, Delete and Find All, as its menu does; its
  filmstrip's title adds the skimming and range actions clips have.

## Building it

1. **Tabs and names** (done). Clips, Timelines and Presets tabs in place of
   the sections, and the Effects Library rename. Lists stay as they are.
   Presets later moved to the Effects Library, and a Generators tab (text
   and shapes) took their place.
2. **Filmstrips** (built, Assets tab; not yet tried on screen). Thumbnails,
   wrapping, the settings popover (time per thumbnail, size), duration
   boxes, scenes as clips. Rendered offscreen to check layout only.
3. **Selecting and dragging** (built, Assets tab; not yet tried on screen).
   Click, Command-click and Shift-click; whole-clip drags of several
   assets in browser order; ranges dragged across unselected clips, with
   handles; arrows,
   Shift-arrows, Return to rename and E to add. Built together with stage 2, since both
   needed the clips drawn by hand rather than in a list.
4. **Skimming** (built, Assets tab; not yet tried on screen) in the viewer,
   Space to play, Option-arrows, I and O.
5. **Used media** underlines (built, Assets tab; not yet tried on screen).
   The Timelines tab's line came with stage 6.
6. **Timelines** as filmstrips, with skimming (built; not yet tried on
   screen), or as the tree, chosen in the view options, and dragged onto
   the timeline as clips are.
7. **Preset previews** with generated test footage (not built). Since
   presets moved, this belongs to the Effects Library's Presets tab
   (`PresetsList`), not the browser; the hover card of what a preset
   holds is built.
