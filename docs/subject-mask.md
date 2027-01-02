# Subject Mask

Status: **steps 1–8 built** (the engine, mattes kept by source frame,
the effect, click to fix and the brush, hard frames, progress over the
viewer, choosing the footage followed, and viewing the matte), but for
step 5's trial of a tracking network. Cutting a drawn character
out of its background without drawing a [Path Mask](pen-tool.md) by
hand.

## Why

Cutting a character out of one two-second shot took three Path Masks and
60 keyframes. The shot is animated on threes (17 drawings in its first 48
frames) and was placed forward and backward seven times, so the same
drawings were masked again and again: a Path Mask's keyframes belong to
the timeline, not to the footage.

## The engine

`Analysis/SubjectMask/`. `SubjectMasker` takes the frames of one shot
(one scene: the colors must be one place's) and works in two passes, so it
never holds more than one picture.

1. **Survey.** For each frame, Vision's foreground instance request finds
   the subject (`SubjectDetector`; every instance it finds, so two
   characters are one mask), and the frame is counted by color, inside
   and outside (`SubjectColors`).
2. **Judge.** Starting from all frames, those whose mask the colors of
   the others within a second of it don't agree with (an overlap under
   0.94) are left out, and the colors counted again, up to four times.
   What remains is trusted. Bad frames must not teach: Vision dropping
   dark hair makes dark hair the background's color. The others are
   those near it, not the whole shot's, because a camera pulling back
   changes what is the background's color: in a shot zooming out from a
   close-up of a singer to her in a spotlight, the dark hair filling the
   close-ups is the color of the wall behind her at the end. Judged by
   the whole shot, none of the last 50 frames was trusted (0.48), and
   repaired from the close-ups' colors they took in her arm's shadow on
   the wall; judged by their neighbors, they agree (0.95) and keep
   Vision's matte. Frames are judged eight at a time, against the frames
   within a second of the eight's middle.
3. **Matte.** Each frame's palette comes from its 12 nearest trusted
   frames. A trusted frame keeps Vision's mask but for its edge, 8 pixels
   each way, which colors and ink settle, and gaps surely of the
   background's color (between hair and arm), which are opened. Any other
   frame is masked by color alone (`repaired`), but kept to what Vision
   found in it, if anything (`SubjectMasker.anchored`): the colors alone
   took in dark furniture beside dark hair, and cut eye whites and the
   inside of a mouth, which the palette hadn't seen, out of a face turned
   to the camera. So what they add beyond Vision's matte stays only where
   it joins it along 30 pixels of edge or more, as the rest of a subject
   Vision cut short does, not by a thread; and holes they open inside it
   are filled, unless surely of the background's color.
   **Tips.** Vision rounds off what is drawn to a point (locks of hair
   ending in spikes) by 20 to 40 pixels, past its edge's 8, so the
   colors take back what is surely the subject's beyond it where that
   ends within 40 pixels of Vision's matte (`SubjectMasker.tips`): in a
   trusted frame they settle it instead of Vision, and a repaired frame
   keeps it though it joins by its narrow base. What runs on further, as
   the dark edge of furniture beside dark hair does, is not a tip.
4. **Snap** (`InkSnap`). What is still unknown is a watershed from both
   sides over ink and steps in brightness. The outline goes with the
   subject. Then the points (`SubjectMasker.pointed`): where a tip
   narrows to a line its colors no longer tell, it reads as ink, so dark
   ink (24 levels over what is either side) joined to the matte and
   ending within 40 pixels of Vision's is drawn on, unless a fix made it
   the background.
5. **Plate** (`SubjectPlate`). What the shot shows of a still background
   is taken out; see below.

For footage without outlines, Snap to Ink off (below) takes the ink
away: the watershed is over steps in brightness alone, and no outline
goes with the subject, nor with a click's added area.

Where the colors can't tell the two apart (a dark room at night), no frame
is trusted, and each keeps Vision's mask, snapped (`unsure`). Lengths are
for a frame 1080 pixels high and scale with it. Mattes are hard: 0 or 255.

### The background plate

The survey also learns the shot's background: each pixel's color in the
frames where Vision is sure it is the background (16 pixels or more
outside its matte), and how much that varies. A pixel seen so in a
fifth of the frames, and at least 10, whose channels vary by a standard
deviation of 6 or less, is still set. In each frame but those the
person fixed, a pixel of the matte showing that still set, it and 2
pixels round it, within 12 levels a channel (or three deviations), is
the background, whatever the subject's colors say.

On the shot of a character turning at a window, Vision itself took in
part of a drawer handle beside her hair in the frames before its matte
was trusted, and the colors went on from it; the plate takes it out
(flicker, below, from 0.0030 of a frame to 0.0007). It took 0.004% of a
frame a frame out of Vision's own matte in the frames Vision was
trusted in. Under a moving camera no pixel stays the same, and it takes
nothing out. Where the subject stands over set of exactly its colors,
it can cut her; what it can't tell, a fix settles. It holds about 50 MB
for a 1080p scene while it is made, and costs under 0.01 s a frame.

### Steadying

Each frame's matte is made on its own, so in a shot of 278 frames but 31
drawings, every frame repeating a drawing still came out a little
different from the one before. That was 0.06% of the frame at the
median and 0.7% at worst, nearly all where the picture hadn't changed:
a lit cheek, the lit edges of furniture came and went. The maker
steadies the mattes as they come (`SubjectSteadying`):

- Each pixel is followed through the frames it stays the same in, it
  and 2 pixels round it (no channel moving 10 or more), from one frame
  to the next. Within a drawing (`SubjectMaskMaker.Drawings`), such a
  run of frames takes the side most of them were cut on. A run going on
  from the drawing before keeps the side it had there, so a still
  background keeps its side across new drawings, but only from a drawing
  as sure as this one (fixed, then agreed, then repaired, then unsure):
  carried from repaired drawings into agreed ones, the furniture the
  colors took in stayed in for the whole shot. Where the picture
  changes (a mouth that moves while the rest holds), the run ends and
  the frame keeps the engine's own.
- A drawing the person fixed is voted on alone, not carried over.
- Flecks smaller than 8 pixels square, left where neighbors' runs end
  at different frames in the grain, go over to the side round them.

On that shot, pixels flipping where the picture stayed the same fell
from 0.32 of a frame, summed over the shot, to 0.0014 (what is left is
flecks cleared in one frame and not the next, beside parts that move);
the steadied mattes differ from the engine's by 0.35% of a frame at the
median. A mistake most of a run's frames make is made steadily, not now
and then, for a fix to take out; one made only in less sure drawings
ends where a surer one starts. Steadying holds a drawing's mattes until
its last frame is made, and takes about 0.04 s a frame
(M4 Pro, 1080p, release).

### What was tried

Measured against the masks drawn by hand for that shot. They run a few
pixels loose in places, so a perfect mask doesn't score 100%.

| Method | Overlap | Edge within 2 px |
| --- | --- | --- |
| Flood fill bounded by ink alone | 0 to 32% | 1 to 14% |
| Vision's person segmentation | not scored: drawn faces come out clear | |
| macOS 27's click to segment, two fixed points | 90%, worst 56% | 21% |
| Vision's foreground instances | 98% | 22% |
| The engine | 98.7%, worst 97.3% | 70% |

The methods above the engine were scored by a prototype whose distance
was round rather than square, and with one more frame, so compare them
loosely. The engine takes about 0.15 s a frame (M2 Max, 1080p, release).

Four more shots were judged by eye: a night interior, two characters at
night, an action shot and black hair on a dark arena. Known faults:

- Motion smears lose their thinnest streaks.
- A tip touching something of its color that runs on (a lock of hair
  against a dark cabinet edge) is not taken back: the two are one area
  that ends too far out. The brush settles it.
- With no trusted frames, narrow gaps between locks of hair stay filled.
- A character who barely moves through the shot is learned by the
  still-background plate as background, so where Vision misses part of
  them (a cap's back, a shadowed neck) the colors can't add it back. A
  still subject and a still background look the same to the plate, and
  letting the colors past it brings the background's speckle back
  everywhere else. The brush settles it, and since such shots hold
  their drawings, a stroke carries to every frame of that drawing.
- What is drawn over the characters (an impact star) is part of the mask.
- A highlight of the background's color inside the subject (the white
  sparkle in an eye, in a shot whose glow and bokeh are white) is cut
  as a hole in a repaired frame: a hole is filled only where its colors
  are not surely the background's. The brush settles it.
- A shot that dissolves in from another is one scene with it, so the
  other shot's frames are masked with it; judged by their neighbors
  (above), they teach only the frames within a second of it.
- A gap Vision fills in every frame lowers every frame's agreement with
  the colors. A few percent of the subject, as between hair and arm, is
  opened; one of a tenth or more leaves no frame trusted, so every frame
  is `unsure` and keeps it filled, until a click opens it (below).

## The effect

Subject Mask is in Keying & Masks, with Feather, Expand, Keep and
Amount as Path Mask has, a Fix Point (below), and a Path. On a clip it cuts to the subject of the clip's
own footage; on an adjustment clip, to that of a clip of footage it reaches at each
moment (`SubjectMaskFollowing`): the top one, or as its Follows says
the second, third or bottom one, counted among those it reaches then,
for an adjustment over more than one character's shot. Follows does
nothing on a clip of footage. Being counted, not named, the choice
holds as layers are added or reordered, as "top" did. So an adjustment
layer over a character's shot cuts the layers it reaches as its Path
Masks did.

**View** shows what it cuts with, to judge it by: Result, the cut;
Matte, white where it keeps and black where it cuts, grown, feathered
and kept inside or outside as set; Matte Over Picture, the footage
uncut and tinted red where it would be cut. It renders and exports as
shown, so set it back to Result when done. **Snap to Ink**, on by
default, is for drawn footage; off, its footage's mattes are made
again without ink (the stretch's name says so, as for fixes). Mattes
are kept per file, so if any Subject Mask on a file has it off, the
file is made without it, rather than two masks making it in turn.

A Stroke below it outlines the subject it cuts out
([graphic-layers.md](graphic-layers.md#strokes)).

Its place in the stack counts: the matte is moved by the
moves above it, as the footage is, and on an adjustment clip by the
followed clip's own moves too.

### Mattes by source frame

`SubjectMaskStore` keeps a PNG per frame of the file, in the user's
Caches folder (`AnimationMeetsVideo/SubjectMasks/`) rather than the
package: they can be made again, and footage is often shared by
projects. A file's folder is named from its path, size, date and the
engine's version, so a replaced file, or a changed engine, makes new
ones. A frame is numbered as the compositor counts the file's frames
(as Frame Blend does), so a matte follows its clip through any speed,
reversed, trimmed or placed twice.

`SubjectMaskMaker`, beside the viewer copies in the `RenderScheduler`,
makes them in the background a scene at a time, since the subject's
colors are learned across a scene: the scenes each clip with the effect
plays, and those of each clip an adjustment with it reaches; a scene
over a minute only round the part played. They are made from the ProRes
footage that is drawn (D14): the scene's
[ProRes copy](rendering.md#prores-clip-copies-implemented), its frames numbered as the original's by
the time the copy records, or the file itself when it is ProRes. A
scene waits for its copy, and the effect's section says so. The copies
are made for it even where a long video's whole copy waits to be
agreed to (`SubjectMaskMaker.copiesWanted`); an unsaved
project, which makes no copies, makes no mattes of other footage. It
reads a scene's frame times without decoding them, then hands the
engine each frame as it is decoded, twice (survey, then matte), on
`SampleReading`'s queue, so no scene is held in memory. Nothing new
starts while playing.

Until a frame's matte is made, the effect cuts nothing. Each frame's
render key says which matte it cuts with and when it was written (0
while it isn't), so a background render drawn before it was made, or
before a fix made it again, is drawn again; while they are made, a card
over the middle of the viewer (`SubjectMaskProgress`) says in a few words
which of a scene's two parts is under way ("Studying the scene…", then
"Tracing every edge…"; `SubjectMaskMaker.Phase`), and names the file, how
far its scene is, and how many more scenes there are. The picture isn't
dimmed and the pointer goes through the card, so the timeline can be
scrubbed and the picture worked on meanwhile. The notice of a clip still
being copied, in the same place, has it to itself;
background renders wait until all whose copies are made are made, the
viewer is built again as each scene is, and an export makes those
missing first, after the viewer copies. Mattes are kept and looked up
by the clip's own file, not by what AVFoundation opens for it: a
Matroska file's are found though it is read through its reference
movie.

### Freeze frames

A [freeze frame](timeline.md#freeze-frames) is a still, but it knows the
frame of video it was read from (`FrozenFrame`), and is cut with that
frame's matte: the same one the clip it is of is cut with, so the edge
doesn't jump where the two meet, and fixes made on either show
on both. Where no clip with a Subject Mask plays that frame, the frames
round it are read for it and not its scene: the 12 either side in the
same scene (`SubjectMaskMaker.roundFreeze`), a second in all, which are
what the engine repairs a frame from when Vision misses the subject in
it. Footage that isn't ProRes has that second copied for it too, not the
scene. An adjustment clip's Subject Mask follows one as it does footage.

Other stills aren't cut, nor is a freeze frame once its picture is
replaced or its video is removed from the project, nor one added before
this was kept: add it again.

## Click to fix

With a Subject Mask selected in the effects panel and Show Handles on,
a click in the viewer makes the flat area under it, and its outline,
the subject; an Option-click makes it the background, as the brush adds
unless Option turns it (`SubjectFixHandles.clickKind`; until the brush's
change a plain click removed and Option added); a Shift-click
makes the whole thing under it the subject, as macOS's click
to segment finds it (`SubjectDetector.object`). A flat area is the
pixels joined to the one clicked without crossing an outline or a
change of color (`SubjectFixing.area`, a barrier under 20); a click on
a line takes the nearest flat pixel. Each click is a `SubjectFix` on
the effect: the footage, the frame of its file, where on the footage
(fractions of its size, so it follows any Transform), and what. Fixes
are the person's work, so they are saved in `project.json`
(`subjectFixes`) and undone like any edit. On an adjustment clip the
click is on the top footage it reaches there (`SubjectFixAiming`).

A fix holds for every frame showing the same drawing: frames that
differ from the one before by under 1.5 levels a pixel at 64×36
(`SubjectMaskMaker.Drawings`). Held drawings measured about 0.05 on a
still camera, new drawings 2.6 and more; under a camera move held
frames differ by 1.2 to 2.9, and there the place clicked moves too, so
the fix rightly stays on its own frame. A fixed frame is trusted
whatever the colors say, and its colors teach the frames round it: one
click opens a gap filled in every frame of the shot, which the colors
alone couldn't.

A fix changes its scene's name in the store, so the scene is made
again. First its fixed frames' stored mattes are patched with the fix
alone (`SubjectMaskMaker.patch`), so the click shows in a moment; then
the whole scene is made again in the background with it.

The keys and VoiceOver fix at the effect's **Fix Point**, a point
control with a handle: the arrows move it, and a click moves it to
where it was. VoiceOver's actions on it are Remove Area, Add Area,
Add Object, Add to Mask and Remove from Mask at Fix Point (the last two
a dab of the brush's size). The effect's section in the panel says how
far its mattes are made at the playhead and holds three controls, cut
down from eight buttons that didn't say which way the brush went:
**Paint in Viewer**, which picks the brush; **Fix at Fix Point**, a menu
of those same fixes, each naming the click that does it in the viewer;
and, once there are fixes, a menu that counts them ("3 Fixes") and takes
them away (Remove Fixes Here, Remove All Fixes).

Since mattes are kept per file, not per project, two projects fixing
the same footage differently make its scenes again in turn.

## The brush

What a click can't reach (a flat area that runs on into the
background, a part Vision and the colors both miss), the brush paints.
The viewer's rail has it beside the pen; the effect's section has Paint
in Viewer, which picks it with the effect selected. With a clip's
Subject Mask selected in the effects panel, **a stroke over the picture
adds what it covers to the mask**: it makes it the subject. Beside the
brush in the rail under the viewer are **⊕ and ⊖** (`plus.circle`,
`minus.circle`): ⊕, picked to begin with, adds; ⊖ makes strokes take
what they cover away into the background. **Option held as a stroke
starts turns it the other way**, whichever is picked, and the lit
circle in the rail swaps while Option is held, so it always shows what
a stroke started now would do (`ViewerCanvasState.brushPaints`). The
choice lasts for the session; each launch starts on ⊕. A circle the
brush's size follows the pointer with a plus or a minus at its middle,
and the stroke shows as it is painted, green adding and red removing,
as Matte Over Picture tints red what is cut. On an adjustment clip a
stroke, as a click, is a fix to the footage its Follows picks.

**The brush paints only where the matte shows**: with the effect's View
on Matte or Matte Over Picture. On Result what a stroke changes can't
be seen, so no circle follows the pointer and a press paints nothing;
a chip over the picture says the matte is hidden and offers **Show
Matte Over Picture**, which sets the View (an edit, undone like any).
Since the View renders and exports as shown, it isn't changed without
that click: set it back to Result when done.

In the Mask Designer a part's own View shows nothing; the designer's
does, and is never saved (`MaskDesign.view`). So it is the one the brush
goes by there, and **Paint in Viewer** sets it to Over Picture at once
(`ViewerCanvasState.paintWithBrush`), as the chip does where the brush
was picked some other way.

Click to fix with the arrow goes the same way: a click adds, an
Option-click removes. ⊕ and ⊖ are the brush's alone.

Each stroke is a fix (`SubjectFix`, kind `brushOut` or `brushIn`) to the
frame of the footage shown, saved with the others: its points as
fractions of the footage from its top left, and its radius as a
fraction of the footage's height (`SubjectStroke`), placed through the
clip's whole stack as a click is (`SubjectFixAiming.stroke`). Like a
click it holds for every frame of its drawing, and the frame is then
trusted and teaches the frames round it; its frames are patched at
once and the scene made again. Remove Fixes Here takes strokes away
with the clicks.

**What is painted in carries to the drawings round it**
(`SubjectMasker.carried`). Teaching by the shot's colors alone wasn't
enough: a frame Vision is trusted in keeps Vision's matte but for its
edge, and opens what is surely the background's color, so on a singer
over gray bokeh the gray microphone, the eyes' sparkles and streaks of
a pale costume, painted in on one drawing, were cut again on the next,
and the person painted the same things drawing after drawing. Now each
frame not fixed takes from the nearest frame painted in before it and
after it, within a second, what is near where the strokes painted (60
pixels round, a drawing or two's movement) and of the colors painted,
against the colors of the background round them there; specks are
dropped, and what is taken must join the rest of the subject. Inside
Vision's matte it fills what the colors opened; beyond it, only what
ends within 40 pixels of it, as a tip does: the camera moves between
drawings, and where a sleeve was painted in, background of its color
can come to lie beside the hair (on that shot, a gray patch 190 pixels
wide, which this keeps out). Painting out isn't carried, nor clicks.

A stroke marks a rough area, not an exact selection: the drawing's
lines decide its edges, so it needn't be painted exactly
(`SubjectFixing.brushed`). Lines and changes of color cut the stroke
into pieces of flat areas. A piece its middle, half its radius, passes
over is meant; one only its rim reaches lies across a line from what was
painted and is left to the engine. A meant area the stroke covers half
or more of is taken whole, out to its lines; one that runs on well past
the stroke, as a flat color running into the background, is taken only
where covered, as before. Painting in takes the outline round what it
takes; painting out takes lines inside the stroke only between meant
pieces, so it stops at the outline of a figure its rim went over. A
stroke whose middle crosses several things, two figures and the gap
between them, takes them all. Fixes name the version of these rules
(`SubjectFixing.brushRules`), so a change to them makes again, and
renders again, only what holds strokes.

The size is the stroke's width in the timeline frame's pixels, 2 to
400, kept between launches (`SubjectBrush`). [ makes it smaller and ]
larger, a quarter at a time, but only while the brush is picked and the
viewer is the active panel: they claim the keys from the panels'
monitors then (`KeyClaim`). With the timeline, or any other panel,
active they move the loop region's ends as always. The rail's slider
sets it too, as does VoiceOver's adjusting of the brush. From the keys,
Add to Mask and Remove from Mask at the Fix Point lay a dab of its size
there (in the section's Fix at Fix Point menu as Add a Brush Dab and
Remove a Brush Dab).

## Hard frames

The maker keeps how each frame came by its matte (`agreed`, `repaired`,
`unsure`, `fixed`) beside the mattes. The effect's section lists the
frames its clip shows that were repaired from other frames or are
unsure, as buttons that move the playhead there (the first nine, the
rest counted); a frame of the file is found on the timeline as the clip
plays it, forward, reversed or retimed (`SubjectFixAiming.time`).

What a click can't reach, a path can. The effect's own Path, drawn with
the pen, adds what it encloses to the subject, with the matte grown and
feathered together; it is in the frame's pixels at the effect's place,
as a Path Mask's is, and keyframed in the same way. A Path Mask below
it, keeping outside, cuts from the subject. Until a frame's matte is
made the path adds nothing, as the effect cuts nothing.

### Testing

`SubjectMaskerTests` draws its own shots and stands in for Vision;
`SubjectSteadyingTests` steadies drawn mattes, and `SubjectPlateTests`
learns a drawn set. `SubjectBrushTests` checks what a stroke covers and
settles, the size keys, and the brush adding unless ⊖ or Option turns
it; `SubjectBrushKeyTests` (`UI_EVENTS=1`)
presses [ and ] with the viewer active and with the timeline.
`SubjectMaskEffectTests` cuts with mattes written straight to the
store, and adds a path; `SubjectMaskMakerTests` checks what is wanted, and makes a real
movie's mattes; `SubjectFixTests` checks where a click lands and that
it is patched before its scene is made again.
`SubjectMaskBenchmark` runs real frames from a folder, which the footage's
rights keep out of the repository:
`SUBJECT_MASK_BENCH=<folder> swift test -c release -Xswiftc -enable-testing --filter SubjectMaskBenchmark`.
The folder's layout is in the suite's comment. It scores the mattes as
the maker keeps them, steadied, and every shot's flicker, so a shot with
no masks drawn for it is scored too. The shot above, turned to frames
as the maker decodes them, scored 0.0011 before repaired frames were
kept to Vision's matte and carried only from surer drawings, and 0.0030
after: what was added is one change,
at the frame Vision's matte comes to be trusted, where a drawer handle
the repaired frames took in goes. Part of it is Vision's own there; the
plate takes it out, for 0.0007.

Tips and points were tried on a second shot, 278 frames of a woman with
spiked hair turning at a window (no masks drawn for it, so judged by
eye and flicker). In its 108 repaired frames, spikes the colors found
but the 30-pixel join cut off are kept, and in every frame the hair's
points, lashes on the silhouette and the outer half of the profile's
outline are drawn on, a few hundred pixels a frame; nothing was added
away from the subject's edge. Flicker stayed 0.0017 (0.0018 before),
and a frame's matte took 0.118 s against 0.113.

## Building it

1. **The engine** (done).
2. **Mattes by source frame** (done; see above). Kept in Caches, not the
   package's `Cache/` as first planned, so projects share them.
3. **The effect** (done), on a clip or an adjustment clip, which follows
   the top footage it reaches.
4. **Click to fix** (done; see above), with macOS 27's click to segment
   as Shift-click, and the brush. The effect's section shows how far its
   mattes are made at the playhead.
5. **Hard frames** (done; see above): those repaired or unsure listed
   to go to, and a path that adds. Not yet tried: a network that tracks
   a mask through video (SAM 2, Cutie), on the benchmark's `unsure`
   shots, to add only if it does better there.
6. **Progress over the viewer** (done; see above), as well as in the
   effect's section. The viewer copies show none of their own, so it
   stands alone.
7. **Which footage an adjustment follows** (done; see above): Follows,
   counted from the top among the footage reached at each moment. Mattes
   are made for all the footage an adjustment reaches, whichever it
   follows.
8. **View** (done; see above), with Snap to Ink off for footage without
   outlines.
