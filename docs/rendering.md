# Rendering and smooth playback

Status: **implemented**: viewer quality, the render cache, export
reusing renders, clips' pictures kept between frames and drawn ahead of
the playhead, and for scrubbing on laptops rough-then-exact seeks, the
scrub cache, thumbnails while catching up, and ProRes copies of whole
clips, which every timeline path reads, the viewer, renders and export
alike (see [ProRes clip copies](#prores-clip-copies-implemented);
decoding at the viewer's size isn't possible with the player; see
below). The scrubbing steps haven't been measured on a laptop yet.

Transitions, effect stacks and adjustment layers make some stretches of
a timeline too expensive to draw live at full size. The approach has two
halves: draw live at a reduced size when needed, and render full-size
frames in the background when the timeline is idle.

## Viewer quality (implemented)

The viewer and export both draw through `LayeredCompositor`, which
composites with Core Image on a Metal context; the built-in AVFoundation
compositor is no longer used. Its instructions keep the timeline's frame
size and scale into whatever size the player asks for, so the viewer can
draw at full, half or quarter size (a quarter of the pixels per step) by
swapping the player item's video composition for a scaled copy. Every
picture, and every nested timeline, is drawn straight to that size.
A reduced size has each side rounded to an even pixel, which every pixel
format accepts, so it can be a pixel off the frame's shape each way (a
320×181 timeline is 80×46 at Quarter, 1.6% narrower); the whole frame is
drawn into it all the same, and the viewer stretches it back to the
frame's box, so the picture lands under the handles drawn round it.

Each stretch's instruction holds a tree (`DrawClip`): the clips of the
timeline's layers from the top down, where a nested timeline is a group
holding the clips of its own layers. A group is drawn on its own over
transparency and placed as one picture, which is what makes it closed; one
set to Pass Through has its layers drawn straight into the timeline above,
placed as the group's Position, Scale, Rotation, Opacity and dissolve
would place them (wipes and the film dissolve need one picture and are
skipped).

One exception to drawing: a stretch of a single picture with nothing done
to it and no fitting needed (the media is the frame's size, upright) is a
passthrough instruction in export, so its frames go through as they are.
The viewer always draws, since it may draw smaller, and so does the export
of a timeline that dithers ([timeline.md](timeline.md#dithering)).

The setting is in the viewer's transport bar and remembered per Mac, not
per project:

- **Full / Half / Quarter** always draw at that size, paused or playing.
- **Auto** shows paused frames at full size. While playing, it measures
  twice a second how many frames the compositor finishes. Two
  measurements in a row under 90% of the frame rate step down a level.
  Stepping back up waits until playback has kept up for five seconds and
  drawing a frame takes so little time that four times the pixels would
  still fit in under 40% of a frame, and then happens at the next pause:
  changing size during playback freezes the picture for 350–600 ms on the
  test project, which only a step down (after a stutter anyway) is worth.
  The player stays at the level it
  settled on when paused, so pressing play doesn't swap the composition
  and throw away what the player had buffered. Instead, once a paused
  player has settled on a frame, that frame is drawn again at full size
  from the frames the player decoded for it (`FrameRedrawer`, see "The
  viewer's picture" below), and the smaller one is never shown. A stretch
  that plays from its render is drawn again too, the render as it is: a
  render plays only while it holds the values there are now, and only an
  edit needs the clips instead. Scrubbing shows the smaller size until it
  stops, but for a picture that holds still (see "Over a still" below).
  While Auto is below full, the menu shows ½ or ¼.

Within a size, what a playing frame draws follows how heavy frames are:
the compositor tells `RenderMeter` how long each playing frame took
against how long it is on screen, and `DrawingOptions` moves the motion
blur samples it draws by that smoothed load (see effects.md, "Time and
Shutter"). That needs no new composition, so it can go both ways while
playing, and it gives way before the size does.

Starting playback: whenever the player is paused (after a pause, a new
item or a size change, and once the playhead has rested for 250 ms after
a seek) it is prerolled, so its pipeline is already full when play is
pressed, and it doesn't wait to judge its buffer full enough
(`automaticallyWaitsToMinimizeStalling` is off; media is local). A seek
drops a preroll under way or waiting: a preroll decodes ahead of the
playhead, and a drag's next seek waited behind it. On a timeline nesting
another over long-GOP HEVC that held the viewer to 3 to 5 frames a
second; waiting for the playhead to rest brought it to about 50.
On the test project that cut the wait for the first moving frame from
about 920 ms to about 310 ms. What remains is AVPlayer holding the
picture back to keep it in sync with the sound device, which takes longer
on Bluetooth output (160 ms of latency on AirPods); without sound the
first frame moves after about 45 ms.

A preroll has the player let go of the paused frame if it is still being
drawn, and the player never hands that one over. So it waits while the
compositor draws it (`SourceCapture.isUnderWay`), however long that is:
without the wait, a frame that took over a quarter of a second, as heavy
looks at 4K do, left the viewer on the one before (F193 in
`code-review-notes.md`). A frame the player hasn't asked for isn't waited
for, as now and then it doesn't until it is prerolled.

A new item is prerolled once its first picture is on screen, or after
250 ms without one. Prerolled sooner, while that frame is being decoded,
AVFoundation can hand it over half decoded, and the paused viewer would
keep it (F209).

A seek after a preroll now and then never finishes, unless another is
asked for (AVFoundation's doing, F212). `PlaybackModel.seekPlayer` waits
half a second, or four times what the last seek took, then asks again or
goes on to the newest move, so the viewer can't stand still behind it.

Measured with `PlaybackBenchmark` (`PLAYBACK_BENCHMARK=all`, release, M2
Max, 2026-12-17; 24 fps long-GOP H.264 at 1080p and HEVC at 4K, no copies
or renders made, the heavy looks Glow, Light Rays and Surface Blur).
Steps and jumps are from asking for a frame to that frame on screen:

| Case | Step, median | Jump, median | Pictures a second in a fast drag | Frames shown playing at Auto |
| --- | --- | --- | --- | --- |
| 1080p, no looks | 18 ms | 42 ms | 51 | all, at Full |
| 1080p, heavy looks | 49 ms | 67 ms | 34 | all, at Full |
| 1080p, three such layers | 114 ms | 183 ms | 11 | 94%; all from ½, after 1.5 s |
| 4K, no looks | 33 ms | 83 ms | 45 | all, at Full |
| 4K, heavy looks | 264 ms | 261 ms | 10 | 90%; all from ½, after 1.5 s |
| 4K, three such layers | 730 ms | 865 ms | 7 | 69%; all from ¼, after 3 s |

A drag lands on its exact frame 350 to 500 ms after it stops (about 1.1 s
in the last case): 100 ms of rest, then the seek and the drawing. Auto
keeps the size it settled on, so playing again shows every frame from the
start.

Opening a project, from asking until the viewer is handed its first
picture, with the whole editor on screen (`OpeningBenchmark`, release, M2
Max, 2026-12-17, files already in the disk's cache):

| Project | First opening after launch | Again |
| --- | --- | --- |
| 1 file | 0.35 s | 0.15 s |
| 100 files | 0.55 s | 0.37 s |
| 100 files that don't name their colors | 1.0 s | 0.38 s |
| 400 files | 1.5 s | 1.0 s |
| the dense edit (321 clips, 60 s) | 1.0 s | 0.65 s |

Files are read four at once (`severalAtOnce`), as the package loads and
before the first build. Most of what is left with many clips is SwiftUI
making their blocks, 0.5 to 0.7 s in one go on the main thread.

Limits:

- A smaller size makes compositing cheaper, not decoding: every source is
  still decoded at full size. To keep that cheap, the viewer decodes SDR
  (Rec. 709) timelines into 8-bit BGRA (`SDRLayeredCompositor`), half the
  memory traffic of the half floats HDR timelines, ones that dither and
  export use. A stack
  of 4K sources can still stutter at quarter size; renders fix that.
- The external display shows the same player, so it drops size too.
- Changing size during playback swaps the composition, which can cause a
  brief hitch. Auto changes size during playback only to step down, and
  never on play.

## Source colors (implemented)

The compositor works on encoded values without color management, in its
timeline's encoding: Rec. 709, or Rec. 2020 with PQ or HLG. Every frame
of footage is converted into that encoding first, before anything else
is done to it (`ColorConform`, `LayeredCompositor`'s `Drawing.picture`),
so a clip from another color space is drawn as it looks rather than
with its values read as the timeline's.

- **What a source's colors are.** Those its track is tagged with
  (primaries: Rec. 709, Rec. 2020, P3, SMPTE C, EBU 3213; transfer:
  Rec. 709's curve, PQ, HLG, sRGB, linear, a gamma). For an untagged
  track, those the decoder tags its first frame with, read once per file
  (`MediaTrackInfo.colors`): an untagged SD file is read as SMPTE C with
  the 601 matrix. The frames' own tags can't be used: the video
  composition names the timeline's colors, so an export is tagged as
  them, and the source frames a custom compositor is handed are tagged
  as those too.
- **Only the compositor converts.** Naming the timeline's colors also has
  AVFoundation convert a source in others, measured on macOS 27.0.1: all
  frames of a read but the first, so they were converted twice (F235 in
  [code-review-notes.md](code-review-notes.md)). Each composition track
  therefore says its footage is in the timeline's colors already
  (`declareFootage`), its matrix kept, and every frame is handed over as
  it was decoded. `SourceFrameProbe` (`DECODER_PROBE=1`) shows what is
  handed over each way.
- **How.** Each frame is decoded to linear light with its own curve,
  scaled as the Color kernel scales it (1.0 at reference white: 100% in
  Rec. 709, 203 nits in PQ, 75% in HLG, after BT.2408), taken to the
  timeline's primaries by a 3×3 matrix, and encoded with the timeline's
  curve. So SDR white lands at 203 nits in an HDR timeline. HDR into an
  SDR timeline keeps everything below 90% of reference white as it is and
  rolls brighter values off toward white by the largest channel, so hues
  hold and nothing clips hard; reference white lands at 95%. Colors
  outside the timeline's gamut are kept as they come out (negative or
  over 1) and are clipped only where the export encodes them.
- **Passing through.** A lone clip with nothing done to it passes
  straight through only when its colors are its timeline's; any other is
  drawn and converted. On a 10 s 1080p clip, drawing and converting
  cost no measurable time over passing it through (within run-to-run
  noise, 0.28 to 0.35 s for the export on an M-series Mac).
- **Stills** are converted once, when decoded (see
  [graphic-layers.md](graphic-layers.md)).
- **The scrub stand-in** (see "Thumbnails while catching up") is matched
  by Core Graphics, from the colors its thumbnail carries into Rec. 709,
  when it is drawn.
- **Not converted:** a nested timeline in another color space than the
  one it is drawn in, which is drawn as one picture in its own encoding.

## The viewer's picture (implemented)

One thing draws the viewer's picture, paused or playing: `ViewerDisplay`,
a pixel buffer shown by a plain layer (and by the synced external
display's, the same buffer). There is no `AVPlayerLayer` and nothing drawn
over it, so nothing can show through, be handed over to, or differ from
it. A picture stays until a newer one replaces it: a new player item, an
emptied timeline or a slow frame never shows black in between.

- **Which source frame is shown.** A frame is shown from its time stamp
  on, and many files stamp their frames on a coarse timescale (1 ms in an
  MP4 remuxed from Matroska, 90 kHz from MPEG-TS, QuickTime's 600), so a
  frame can begin a hair after its frame time. The composition reads each
  file's pictures one tick of its track's timescale late, at most a
  quarter of a frame (`MediaTrackInfo.videoReadNudge`), so each frame time
  falls inside its own frame, in the viewer and the export alike; sound,
  and the source time effects are evaluated at, are not moved.
- **Where frames come from.** Every player item gets an
  `AVPlayerItemVideoOutput` asking for the compositor's own pixel format
  (8-bit BGRA for SDR timelines that don't dither, half floats otherwise,
  `ComposedTimeline.viewerPixelFormat`), so the frames it hands over are the
  compositor's, unconverted, tagged with the timeline's colors. A display
  link pulls the frame for each refresh while playing; paused, it looks for
  a frame for a moment after a seek, a new item or a changed composition,
  and otherwise waits for the output to say it has one.
- **Frames drawn again.** The viewer's compositions keep the frames the
  paused frame was drawn from (`SourceCapture`), armed for the paused time
  only, since a paused player draws the next frames ahead and a playing one
  needs none. `FrameRedrawer` composes that frame again from them with the
  same Core Image options, into the same pixel format, tagged the same way,
  so its picture is the compositor's: a value edit (see "Values without a
  build") and the full-size paused frame under Auto are drawn this way and
  put on screen in place of the output's frame with nothing else changing.
- **Swapping the item.** The new item is seeked to the playhead, or where
  it was last sent if the player hasn't got there or it moves meanwhile
  (F211), and put in the player, and the viewer keeps its picture until the new item's output
  has a frame (`PlaybackModel.swap`); an output only gets frames from its
  player's current item, so the item goes in first and the picture changes
  once its frame is there. A paused player holds back a new item's first
  picture until its sound is ready, which prerolling usually ends at once;
  if it hasn't drawn after two seconds it is seeked where it is and
  prerolled again (logged). Playing, the new item is seeked to where the
  last one was before it goes in, and the playhead stays there until it is
  ready, since its clock says 0 until then; then it is started at an exact
  host time (`setRate(_:time:atHostTime:)`) at the time the timeline has
  reached by then, so the playhead neither falls behind nor jumps, and its
  first frame fades in over the last one in 80 ms.
- **When items are built and swapped.** `ViewerPipeline`, outside any
  view, takes everything the viewer follows as events, in order, on one
  loop. An edit that leaves the `StructureKey` the same never builds (see
  "Values without a build"). One of structure asks for a build of the
  latest project: there is one request, which a newer edit overwrites, and
  one build at a time. A build is never cancelled by a newer edit, so
  something always finishes; a result whose key is no longer the latest is
  dropped and the latest built, so a burst of edits builds at most the
  first and the last. A 75 ms pause before a build lets a burst land; it
  only saves work. A build is swapped in only while no value drag is under
  way, and one for renders alone only while paused. Another timeline
  stops the build under way (`CompositionExporter` checks for cancellation
  between its stages and clips) and builds the new one at once, unless it
  is one shown before: the pipeline keeps the last build and picture of
  the three timelines left most recently. Going back to one (out of a
  nested timeline, typically) whose structure hasn't changed swaps its
  kept build in at the kept playhead without building (a timeline nesting
  many others took over 3 s to build), and if nothing it draws changed,
  its kept picture is on screen at once while the item seeks. Values
  edited meanwhile (in the nested timeline) are drawn from the clips, its
  renders left out until it is built again, paused; renders finished
  meanwhile are built in the same way. The editor
  only tells it what it shows (`ViewerPipeline.show`), once per edit; it
  works out the keys itself, skips an edit the picture doesn't show (a
  rename, a volume), and follows renders finishing, the package, motion
  blur in the viewer, play and pause and value drags on its own. The
  timeline below compares what it shows by edit stamps (`EditStamp`: every
  write to `ProjectState` gets a number never given out before, and so does
  each timeline it changed), so it isn't redrawn for a tick of the
  playhead, and an edit of another timeline's values costs one comparison
  of the project's structure rather than a redraw.
- **An emptied timeline** lets go of the player's item, and the viewer
  says there are no clips over its last picture, so emptying and filling a
  timeline again (an undo) shows no black.

### Rough, then exact

Moving the playhead, skimming and the tape scrubber seek the paused
player through one queue (`PlaybackModel.show`, `drainSeeks`): one seek
in flight, the newest move next. H.264 and HEVC are long-GOP, so an
exact seek decodes from the keyframe before the target, often a second
or more back, and a fast scrub paid for a whole group of pictures at
every step. So, as Final Cut and Premiere scrub:

- **Fast moves seek roughly.** `ScrubPacing` looks back over the moves
  of the last 100 ms. Faster than twice normal speed (the distance they
  covered, back and forth, over the time they took), a seek may land as
  far off either way as the moves go in a tenth of a second, at most two
  seconds, which lets the player land on a nearby keyframe. Slower moves
  (an arrow key held, a slow drag hunting for a frame) and a move on its
  own after a rest (a click in the ruler, a step) stay exact.
- **A rough seek that strays isn't shown.** Past where a timeline's top
  layer ends, AVFoundation landed every rough seek on that layer's last
  frame, seconds outside the tolerance (seen with ProRes, the viewer's
  copies): a flash of another clip at every move. A frame farther from
  the seek and the latest move than the tolerance allows is dropped
  (`isFarFromWhereSent`), the last picture stays, and from then on that
  item's seeks are all exact, the latest move first; exact seeks into
  ProRes are quick enough to scrub with.
- **Pictures go the way the moves go.** A rough seek lands near its
  target and some time after, and a stand-in (below) may be seconds off.
  Shown as they came, an older one after a newer one, footage jumped back
  and forth under a steady drag. Each picture now has its moment of the
  timeline, and replaces the one on screen only when it is nearer the
  latest move and doesn't go against the drag (`ScrubOrder`, tested in
  `ScrubOrderTests`). So does the frame of a drag's first move, which
  seeks exactly, when faster moves came before it.
- **It lands exactly once they rest.** 100 ms after the last rough move,
  the player is seeked exactly where it stopped; only then does the
  frame settle (drawn again at full size under Auto, and prerolled 250 ms
  later), as after an exact seek.
- **The playhead is exact throughout.** It goes where it was moved; the
  player's ticks are ignored until it lands exactly, as during a skim,
  so a rough seek's time never moves it, and its frame isn't kept as the
  playhead's picture (`shownFrame`).
- **Play starts exactly.** Space, J or L straight after a fast drag, or
  from a skim, seeks exactly first, so play never starts from near the
  frame; the tape scrubber comes to rest on its frame exactly too.
  Showing another timeline or emptying the player forgets the moves.
- Tested on its own (`ScrubPacingTests`) and with a player
  (`PlaybackSkimTests`: a fast drag lands exactly, play after one starts
  exactly).

### Over a still

A freeze frame, a title or a shape that isn't changing is one picture for
as long as it lasts, drawn without decoding any footage. Treated as
footage under a fast drag, it went soft for as long as the drag lasted:
a kept frame of the scrub cache (640 pixels across) or, with Auto below
full, one drawn at ½ or ¼, then sharp again 100 ms after the drag. On
moving footage the same softening goes by unseen; on a still nothing else
changes, so it was all there was to see. So `PlaybackModel.show` asks the
stretch under the playhead (`HeldPicture.swift`):

- **`holdsStill(at:)`**: nothing in the frame is read from a track, and
  none of it is animated then. Its first move seeks exactly however fast
  the drag, and at a smaller size the frame is drawn again at full size
  before it is shown.
- **`showsOnePicture(at:and:)`**: both moments draw the same picture. A
  move to another moment of the picture on screen seeks and draws
  nothing, and that picture stays; the player catches up once the moves
  rest. So a drag over a still costs less than it did, not more: nothing
  is rendered over and over to keep it sharp.
- In doubt the answer is no (footage under the still, a keyframe, an
  effect that changes with time, trails), and the drag goes as over
  footage.
- An edit, a new item, playing or another preview size lets go of the
  picture kept. Tested in `StillScrubTests`.

### Scrub cache

Long-GOP footage seeks slowly but reads quickly in order. So once the
paused player rests (when it is prerolled, after `prerollRest`), the
frames around the playhead are read in order into memory
(`ScrubCache`): from it to 6 s after, then from 3 s before it, only what
isn't kept already, through the item's own
video composition (`AVAssetReaderVideoCompositionOutput`, drawn by the
same compositor, renders included), at most 640 pixels across, in the
viewer's pixel format. It keeps at most 384 MB, about seven seconds of
16:9 at 60 fps (less on a Mac with under 12 GB), letting go of the frames furthest from where it rested
first, and waits while the Mac is hot or in Low Power Mode.

- **Fast moves show kept frames.** A move fast enough to seek roughly
  (`ScrubPacing`) that lands on a kept frame shows it at once and seeks
  nothing; the player stays where it was, and its frames don't replace
  the kept one. 100 ms after the moves rest it lands exactly, as after
  rough seeks, and its full-size frame replaces the smaller one. Slow
  moves (an arrow key, a slow drag) seek exactly as before, so stepping
  never shows a smaller frame first.
- **What lets go.** A move stops the reading and keeps what was read; it
  reads again around where the playhead next rests. Playing stops it. A
  new item, a value edit or an emptied player lets go of every frame,
  since what they show changed.
- Tested with a player (`ScrubCacheTests`): it reads the frames around
  the playhead, a fast drag over them shows them and lands exactly, and
  an edit lets go of them.

### Thumbnails while catching up

A fast move that misses the scrub cache while a seek is still under way
(the player is behind) shows a stand-in at once (`ScrubStandIn`): where
the frame is one file drawn plainly over the whole frame (no step, no
transition, not a still, fitted to the frame, in an SDR timeline), the
picture of that file nearest the moment, before or after, that the
timeline's filmstrips keep in memory (`FrameThumbnails.nearestKept`, the
largest of those equally near), if it is nearer than the picture on
screen (`ScrubOrder`): a zoomed-out filmstrip has one only every few
seconds. The player's frame replaces it once one arrives that is nearer
still, so it only ever shows while catching up; anything drawn otherwise, or a file
with no picture kept, shows the last frame as before. It is drawn in the
Rec. 709 the viewer reads its tags as, which isn't CoreGraphics' own, so
it is as light as the frames around it. Tested in `ScrubStandInTests`.

### Decoding at the viewer's size (not possible here)

Drawing at Half or Quarter makes compositing cheaper but not decoding:
the player decodes each source at its own size for the compositor. The
only say the compositor has is its `sourcePixelBufferAttributes`, which
AVFoundation reads once per compositor and never again, and which can
name one fixed width and height for every source, not a share of each.
A fixed size would stretch sources of other shapes and could be scaled
after decoding rather than in it, costing more, not less; and the
compositor places a source by its own size. So the player can't be made
to decode smaller, and the scrub cache decodes at full size too, reading
in order instead. ProRes copies of the footage are what make decoding
cheap on a laptop (see below).

### ProRes clip copies (implemented)

Decided 2026-12-04 (D14 in code-review-notes.md): every timeline path
reads footage from ProRes copies (proxies) of whole clips rather than
from the original file. That covers the viewer, the scrub cache, background
renders and export, the mattes Subject Mask cuts with
([subject-mask.md](subject-mask.md)), and the small pictures drawn of a
timeline. Playing a clip in the browser
still reads the original. Built in `ViewerCopies` (owned by `RenderScheduler`; the name
is older than the decision) and tested in `ViewerCopiesTests`.

Decoding H.264 and HEVC (long-GOP footage, where most frames are
rebuilt from others) is the bottleneck wherever the timeline plays,
scrubs or renders. ProRes decodes each frame on its own. So footage is
copied to ProRes once, when it goes into a timeline, and everything
after that works on the copy.

- **No setting.** Copies are always made. The Settings and Project
  Settings toggles are gone; a project saved with the old
  `makesViewerCopies` key still opens, and the key is ignored.
- **What is copied: the whole clip.** A browser clip is a scene of a
  file ([scene-cuts.md](scene-cuts.md)), or the whole file when it has
  no scenes yet. When any timeline clip's trim overlaps a scene, the
  whole scene is copied, not only the part used
  (`ViewerCopies.stretches`). If 2 s of a 10 s clip are placed, all
  10 s are copied, so lengthening the trim, slipping or retiming it
  finds frames already copied. Each scene is a copy of its own, so
  placing the scene beside one already copied copies only the new one.
  A trim that overlaps two scenes copies both.
- **Before scenes are known.** A clip placed before detection finishes
  starts a copy of the whole file. When the scores arrive, what is
  wanted becomes the clip's scene, and a whole-file copy still under
  way is stopped for it.
- **What Subject Masks need is copied too.** The stretches a Subject
  Mask makes its mattes from (`SubjectMaskMaker.copiesWanted`) are
  wanted beside the clips' scenes, and never wait to be agreed to: a
  scene's copy holds its stretch anyway, but a long video with no
  scenes found has the part played, and five seconds each side, copied
  on its own ([subject-mask.md](subject-mask.md)).
- **Long videos without scenes wait to be agreed to.** A whole-file
  copy longer than three minutes (`ViewerCopies.wholeCopyLimit`) of a
  video with no detected scenes can be many gigabytes (ProRes 422 is
  about 1 GB a minute at 1080p), so it isn't started on its own. The
  parts its clips play are copied instead (`playedParts`), each with
  five seconds either side and out to whole tens of seconds, so nudging
  a trim wants the same copy. Parts adding up to three minutes or less
  are copied without asking. With more, the asset is listed in
  `awaitingAgreement`, its clips are read from the original meanwhile,
  and renders don't wait for it; a movie export of a timeline playing it
  copies the parts anyway, however long, and they are kept up for the
  rest of the session. Scenes cut by hand that leave every copied stretch under three
  minutes need no agreement. A copy already made is kept and not asked
  about. While detection is still to run (or its scores are being read
  from the package) nothing is asked: the whole copy waits for the scenes.
  When detection is off (Don't Detect Scenes) or has failed, the editor
  asks (`LongVideoCopyPrompt`), as the project opens with such a video
  in a timeline and when one is placed later: **Detect Scenes** turns
  detection on (an undoable edit) or tries it again, so only the scenes
  used are copied; **Copy Whole Video** lets the whole copy go ahead
  (`allowWholeCopies`, for the session); **Not Now** leaves it read from
  the original. Each video is asked about once per opening of the
  project. Only the window whose manager makes the package's copies
  asks.
- **Scenes that change.** A scene that grows (two merged, or a lower
  sensitivity) is no longer held by one copy, so it is copied again
  whole, and the copies it then holds are deleted. A split scene is
  still held by the copy of the whole.
- **What is copied: every codec but ProRes.** H.264, HEVC and anything
  else the app reads (Matroska through its reference movie included)
  are copied (`needsCopy`). Footage that is already ProRes is read as
  it is. A copy is ProRes 422, 422 HQ for footage deeper than 8 bits or
  HDR, or 4444 for footage tagged as having transparency. It is written
  at the file's own size, with its color tags, pixel shape and
  orientation. Only the picture is copied: sound is still read from the
  original file.
- **When.** Copying starts as soon as a clip is placed, one copy at a
  time in the background, at utility priority as renders and analysis
  are. There is no wait for quiet, mains power or a cool Mac. Playing holds
  the copy under way where it is, and it goes on from there when
  playback stops, unless an export waits for it. (Stopped and started
  over, a copy longer than the pauses between plays was never made.)
  A copy no longer wanted, after an edit, is stopped
  and the next one started.
- **Used by every build.** Given the copies (`viewerCopies` on
  `buildComposedTimeline`), a build reads each piece of a clip's
  picture from the copies holding it, split where they start and end
  (`ViewerCopyIndex.parts`), and from the original where none does. The
  viewer's build, the scrub cache through it, background renders
  (`RenderScheduler.exportComposition`) and movie exports all pass
  them, so effects, retiming, transforms and transitions are drawn on
  the copy. So do the pictures drawn beside the viewer: timelines'
  filmstrips and nested clips' (`TimelinePreview`, made again when a copy
  of what it shows is), the effects panel's (`EffectThumbnails`), what a
  mask is traced on and stepped through by drawing (`MaskPicture`), and a
  pattern's art as it is measured (`PatternMeasuring`). Tested in
  `PicturesFromCopiesTests`. Audio-only exports don't.
- **Where one copy meets the next.** Each file is read a tick late
  (`MediaTrackInfo.videoReadNudge`), so one copy takes over from another
  a tick early. A slowed clip across two scenes showed the last frame of
  the first for one frame too many where the join was rounded a hair
  past its frame (F228).
- **While a file is read without its copy**, it must look the same.
  H.264 and HEVC store some frames (B-frames) after the frame that
  follows them, and with footage before it on its track AVFoundation
  gives a moment of such a frame as that later one. A clip that starts
  on a moment, as a backwards clip and a pattern held past its end do,
  then has a track of its own (`CompositionExporter.needsOwnTrack`; F225,
  F226). ProRes stores frames in order and needs none.
  `CopiesAgainstFilesTests` makes 32 kinds of edit from the file and from
  its copies and compares every frame, in the viewer too with
  `COPIES_IN_VIEWER=1`.
- **Render keys.** A picture read from copies names them in its render
  key (`MediaDraw.copiesRead`), so a render drawn from the original
  before its copy was made doesn't match, and is drawn again from the
  copy.
- **Before a copy is ready.** The viewer draws that clip from the
  original, and is built again once the copy is made, waiting for a
  pause. Background renders wait until every wanted copy is made or has
  failed (`ViewerCopies.isSettled`), so they aren't drawn twice.
  Scrubbing a long-GOP original is slow, and the viewer kept the last
  frame it drew, often another clip's, on screen meanwhile. So while
  the viewer shows a clip it doesn't draw from its copy yet (where the
  pointer skims the timeline while it does, else at the playhead),
  the viewer is covered by a notice naming it and how far its copy is
  (`ProcessingNotice`). That is from the moment the viewer is asked to
  show the clip (`RenderScheduler.noteRequested`, which also starts its
  copy), before the viewer has built it from the original, which can
  take longer than the copy, until the viewer's item is one built with
  the copy (`noteShown`), not merely until the copy is made: the copy
  of a few seconds can be done in a fraction of one, while the original
  is still on screen. The copies waited for are those not made
  (`ViewerCopies.unmade`) and those made that the item doesn't read
  (`ViewerCopies.unshown`, at 100%), mapped to the timeline's clips by
  `FootageProcessing`; a nested timeline's clip while anything in it
  waits. The clip it covers is copied next, ahead of those before it in
  the project (`ViewerCopies.showing`). The notice sits over the clip's
  first frame read from the original, blurred and darkened to 40% so it
  can't pass for the picture (black until it is read). Only the frame of
  the clip covered is read, and the last eight are held while their clips
  wait (`ProcessingPosters`). And a violet strip
  above the render strip marks those clips on the ruler
  (`CopyStatusStrip`), each going as the viewer reads its copy. Not while playing: the original plays
  in order, and copying waits for the pause. A long video held back for
  agreement isn't marked, since nothing is being copied for it.
- **Export.** A movie export first makes every copy its timeline needs
  that is still missing (`ViewerCopies.makeAll`), at once and even
  while playing. The progress bar shows the copying, then starts again
  for the export. No compressed footage is exported from but a stretch
  that can't be copied, for want of room or because copying failed. It
  is read from the original, and the finished export names its clip
  (`ComposedTimeline.originalsRead`, `ExportWindow.compressedNote`).
  What fills time past the last clip is a frame of a copy too, and the
  black frame under stills is ProRes (`BlankFrame`). Audio-only exports
  read only sound and don't wait.
- **In tests** footage is ProRes unless a test is of what meets a file
  as imported: `writeMovie` and `DrawingFixture.addClip` write ProRes,
  `writeCompressedMovie` H.264, and the pre-commit hook refuses new
  lines asking for H.264 or HEVC without saying why.
- **Read from the original, on purpose.** The browser plays a clip from
  its original file, and thumbnails of files (the browser's and those
  along timeline clips) and the trim preview are read from it, as is a
  freeze frame, for its full quality. Analysis (scene detection, audio
  envelopes, beats) reads the original too. A picture read straight from
  a file is read a tick late, as builds read it
  (`MediaTrackCache.readTime`; F227).
- **Transition footage.** Footage a transition plays from past a
  clip's trim stays inside the clip's scene, since a trim or a
  transition can't reach into a neighbouring one (scenes are joined in
  the browser, which makes the joined clip one copy), so it is always
  read from the clip's copy.
- **Exact timing**: the writer starts a copy's movie at its first
  frame, so a frame's time in the copy is its time in the original less
  the first frame's, which the copy records exactly. A copy is only
  kept once every frame read back from it, plus that offset, is at the
  time it was written, which was the original's. It is written on the
  original's own timescale: on the writer's default, 600, a Matroska
  file's reference movie (24,000,000ths) came back off by up to a tenth
  of a millisecond, and none of its copies was kept. A copy that fails is
  deleted, and the stretch is read from the original until the copy is
  tried again.
- **Storage.** Copies are kept in `Cache/ViewerCopies/`, listed in its
  `index.json` with the original's path, size and date and the range
  each holds, its ends exactly as times. They are made from the
  original and can be made again, so deleting them loses nothing but
  time. A copy no clip uses any more, or of a file whose size or date
  changed (a replaced file), is deleted, and a replaced file's scenes
  are copied again from the new file. The files are looked at as the
  package opens, by an export, and in the background after each edit
  (`ViewerCopies.checkFiles`). Project Settings shows how much
  space they take. With the project open in more than one window, the
  first window's editor makes and deletes copies and the others only
  read its index.
- **Room on the disk.** Copies and background renders are written to the
  disk the project is saved on, and leave 2 GB of it free
  (`CacheSpace.reserve`), so a save always has room. A copy looks as it
  starts and every 24 frames, and one that would go under is stopped and
  deleted; its clips are read from the original, and it is tried again
  after an edit only once the disk has room for about the size it would
  take whole. A background render looks before it starts, and the
  stretches still to do show as failed (red) until the next build or
  Render Now finds room. The editor says so in a note
  (`RenderScheduler.isShortOfSpace`). An export doesn't stop for the
  reserve, but makes no copy that goes under it. Sound copies and Subject
  Mask mattes, far smaller, don't look.
- **Cost.** ProRes 422 at 1080p is about 1 GB a minute and 4K about
  four times that, so a project's copies can take far more space than
  its originals. Copying whole scenes rather than whole files limits
  that to the scenes a project uses.
- **Tested** in `ViewerCopiesTests`:
  - a copy is ProRes at the original's frame times;
  - the stretch wanted is the whole file before scenes are known, and
    each scene a trim overlaps after;
  - ProRes isn't copied and every other codec is;
  - the viewer's and export's builds draw from a copy, and a clip
    across two scenes reads each scene's copy in turn with the same
    frames as the original;
  - render keys name the copies read;
  - the short parts played of a long video are copied without asking,
    and an export copies them however long;
  - an export names the compressed files it read, and none once their
    copies are made;
  - an export's `makeAll` makes copies while playback holds copying
    back, a second window only reads them, and one no clip uses is
    deleted;
  - a project saved with the old setting opens.

## Looks that repeat (implemented)

A look whose package draws several passes (`repeat` in its
`effect.json`: Glow, Long Shadow, Light Rays, the blurs and others) reads
the picture reaching it on every pass. That picture is drawn into memory
first (`DrawnPicture`, half floats, as Core Image works), so the passes
read it instead of working it out. Without that, a frame large enough for
Core Image to draw in tiles worked out every earlier look again for each
tile of each pass: Long Shadow then Light Rays took 10.8 s a frame at 4K,
now 0.49 s. It costs a single look at most about 1 ms at 1080p. Drawing
each pass into memory too was tried and is far slower at 4K.
`RepeatedLooksTests` holds it; `LimitsProbe` (`LIMITS_PROBE=1`) measures
it.

The pictures a repeated look is drawn on go as soon as the next look has
been drawn from them (an `autoreleasepool` for each), not at the end of
the frame: eight layers of sixteen looks at 2,048 a side peaked at 19 GB
before, 4.7 GB since. A picture exactly 16,384 a side, as an 8K frame's
is with its margins, is kept two pixels smaller at each edge of them:
drawing from one that size took 74 GB or more a frame, in place of 12
(`PackageLookRenderer.kept`).

## Nesting and adjustments past drawing (implemented)

Nested timelines and adjustment layers are drawn one inside another, each
level on the stack of the thread drawing, which has half a megabyte. A
build past any of these limits (`NestingLimit`) stops before it goes
through them, and the viewer or the export says why; the project opens
all the same, so it can be taken apart:

- **16 timelines** inside one another (`nestedTooDeep`).
- **20,000 clips** in nested timelines, each counted every time its
  timeline is used where it shows (`tooManyNestedClips`): timelines that
  each use the next twice double them at every level. A timeline's own
  clips aren't limited. A Waveform stops listening at as many.
- **100,000 clips** in the later rounds of looping patterns, each counted
  every time round (`tooManyRepeatedClips`). The first round counts among
  the 20,000. Rounds add up with a clip's length rather than doubling, at
  some 8 KB a clip: a one-second loop of 13 clips can run for about two
  hours.
- **32 adjustment clips and nested timelines** over one picture at once,
  and 20,000 drawings of a frame (`stackedTooDeep`): an adjustment that
  stops at a layer draws what it reaches again for what it covers, and
  those reaching down to different layers do so at every level. Those that
  stop at the same layer draw it once each.

Only a file nested more than 200 deep (`ProjectStore.deepestNesting`)
isn't opened. `NestingLimitTests` holds these; `LoadLimitsProbe`
(`LOAD_LIMITS=<case>`) measures them, and what opening and building large
projects takes.

## Drawing a frame whole (implemented)

Core Image draws a frame that doesn't fit in the memory it allows itself
in tiles, and for each tile works out again all that the tile reads.
Light Rays reads most of the frame from everywhere, so a 4K frame with
Glow and Surface Blur too took 1.3 s. `FrameContext`, which the
compositor, the paused frame's redrawing and `DrawnPicture` all draw
with, allows a render an eighth of the Mac's memory, 1 to 4 GB, and the
same frame takes 0.16 s, at about the same peak (F194 in
`code-review-notes.md`). At 1080p nothing changes.

- **Only up to about 5K.** An 8K frame with its margins is as wide as the
  largest Metal texture; a blur of it drawn whole wants a larger one, and
  Metal then ends the process. `LayeredInstruction.fitsTexture` counts
  the largest frame, nested ones included, with its margins and the reach
  of the widest blur a look has, 1,000 pixels. The rest are drawn in
  tiles as before: at 8K, 3 s a frame for Light Rays alone and 25 s for
  the three looks (timed in debug builds). A new look blurring wider must raise
  `FrameContext.longestReach`.
- **Errors are seen.** A frame that still doesn't fit is drawn again in
  tiles, and an export whose frame can't be drawn at all fails rather
  than write it as it is.
- **Small sources are drawn first.** In tiles, Core Image drew a source
  640 pixels wide or less with parts repeated and others missing. In
  frames 2,560 or more on a side, sources under 1,280 are drawn at the
  size they end up before anything reads them
  (`Drawing.placedInOutput`, F195).

`FrameContextTests` holds these, the last with the frame drawn in tiles;
`LIMITS_CASE=5184x5184,1,glow+gaussianBlur,widest` tries the widest blurs.

## Frames too large for memory (implemented)

Frame size, layers, looks and passes are each bounded, but a project at
several limits at once can need more memory than the Mac has.
`FrameMemory` works out about how much a frame takes from the tree the
compositor draws, before any is drawn:

- **The viewer** draws at the largest of 1, ½, ¼… whose frames fit in half
  the Mac's memory (6 GB at least), whatever quality is chosen. The size
  shows beside the quality menu and a note says why
  (`PlaybackModel.memoryScale`). Every picture the viewer makes goes
  through `ComposedTimeline.videoComposition(scaledBy:)`, which holds the
  limit.
- **A movie export** whose frames need more than all of it is refused,
  with why, before its clips' copies are made
  (`ExportPreflight.checkFrames`) and again as it starts. Sound alone
  still exports. A background render, also full size, isn't made of a
  stretch with such frames.
- **An export** whose frames need over a quarter of it draws them one at
  a time instead of two.

The estimate is fitted to `LimitsProbe`'s peaks on one Mac (M2 Max, 64
GB): mostly within a third for large frames, at worst twice too high. It
leaves out what is bounded elsewhere or small: decoded footage, and
looks of a single pass. How Core Image tiles on a Mac with less memory
hasn't been measured.

## When memory runs short (implemented)

What is kept to be shown again (clips' pictures, the scrub cache, stills,
filmstrips, the timelines last left) is each bounded, but together they
can hold some gigabytes. `MemoryWatch` has them give it back in steps:

- **The system warns:** each keeps half of its budget, a quarter at the
  next warning, and nothing when memory is critical. What stays is what is
  wanted soonest: the frames nearest the playhead, and those play begins
  with. Samples being heard and pictures being drawn are never let go.
- **Afterwards** they are held to that share, and nothing is drawn or read
  ahead of the playhead for 20 s: filling again at once brought the next
  warning. The share doubles for each minute without a shortage, counted
  from when the system says it is over.
- **Before the system warns** (`MemoryKeeper`, installed at launch), the
  same budgets are halved while the app as a whole holds more than half
  the Mac's memory, looked at every 10 s. Drawing ahead goes on.
- **Not in use,** hidden for 30 s or behind another app for 5 minutes, the
  caches are cut to a quarter once, and fill again as the playhead rests.

Budgets go by the Mac's memory: a sixteenth for clips' pictures and for
stills (1 GB at most each), a thirty-second for the scrub cache (384 MB at
most). Windows don't share a budget: with several projects open, the
app's total is what limits them. None of these figures has been measured
against a Mac running short; `LONG_SESSION` for `LongSessionProbe` says
what is held before and after a critical warning.

## Render cache (implemented)

- **Segments, not clips.** Every build of the timeline splits it where any
  picture's footage starts or ends (`RenderSegment`). A transition spans two
  clips, and a layer above changes everything under it, so caching by clip
  would be wrong. A stretch with one picture drawn the same way throughout
  (whatever fixed transform it has) is never rendered; one with several
  pictures, or with anything keyframed or transitioning, is. Those are cut
  into pieces of at most 96 frames, so a render stopped by an edit loses
  little and finished pieces play as soon as they're done.
- **One grid for the edges.** The places a picture starts or ends come in
  any timescale (a retimed clip's can be in nanoseconds), and two whose
  common timescale doesn't fit CoreMedia's 32 bits leave a stretch between
  them rounded a fraction of a nanosecond past or short of the next.
  AVFoundation turns down a video composition whose instructions overlap
  or leave a gap, so renders fail at once and the player never draws. Each
  stretch's range is therefore put on one grid of about a microsecond, a
  multiple of the frame's timescale
  (`CompositionExporter.instructionTimescale`), so frame times stay exact
  and every stretch ends where the next begins; what a stretch draws is
  still decided from the exact edges.
- **Hidden layers.** A layer drawn only where a picture above it covers
  solidly is left out of the stretch (`withoutHidden`), as is one drawn
  wholly off the frame, so two opaque clips stacked in the same place
  (full frame or letterboxed alike) count as one picture: drawn live, or
  passed through in export, never rendered. A picture covers solidly when
  its footage can't be transparent (by codec: H.264, HEVC, ProRes 422,
  and ProRes 4444 written 24 bits deep; anything else counts as
  transparent), it has nothing done to it throughout (no effects,
  opacity, transition, Blend, Echo, Trails or Motion Blur), and it isn't
  enlarged: an enlarged picture's edge pixels are mixed with the
  transparency past them, so what is under it shows faintly there. Only
  the pixels it covers whole count, so an edge between pixels leaves that
  row to show what is under it. A picture that a transition lets go for
  another on its layer hides nothing, unless that one would cover the
  same pixels: what is under both shows through it (F255). A layer below is left out only when it
  is drawn plainly the same way, so where it lands is known. Stills never
  cover anything yet, and only a timeline's own layers are looked at, not
  those inside nested timelines or reached by adjustment layers.
- **Time and Shutter.** A clip with Blend, Echo, Trails or Motion Blur draws
  the clip more than once, so its stretches are rendered like others, and
  its key holds the file time each frame comes from (when retimed), the
  extra footage's delays and strengths, and the shutter settings. The
  viewer draws fewer motion blur samples while playing (see effects.md).
- **Keyed by content.** Each piece's key is a hash of everything that
  decides its frames: each layer's file, its size and date on disk, the
  file time it starts at, and each clip's resolved steps on every frame
  (after folding, with its transition's opacity, transform, crop and
  film-dissolve state), in the structure the clips are nested in, plus the
  frame size, rate and color space. Where the
  piece sits in the timeline is left out, so moving clips keeps their
  renders, and those of the step one undo (or redo) goes back to are
  kept, so undo finds them again.
  `RenderSegment.formatVersion` is bumped when drawing changes in a way the
  key can't see. Effects add their settings to the key through the resolved
  steps. An adjustment clip's key holds the clips it reaches, nested under
  it, as a nested timeline's holds its own.
- **Part of a render is used too.** Pieces are counted from where their
  stretch starts and a render is named for all it shows, so a clip laid
  over the middle of a rendered nested timeline, or a clip made longer
  under one with effects, once left every piece from there on to render
  again. Each frame is therefore keyed as well (`FrameKey`), by the same
  things as its piece but at that frame: its file times and resolved
  steps, and those of the other moments it draws on (the shutter's, and
  what its trails, echoes and looks back take; past 64 of them a piece's
  frames aren't keyed). They are kept beside the render, in
  `<key>.frames`. A piece with no render of its own is cut where others
  have its frames (`RenderFrames.runs`): those runs play from that render,
  from the frame they start at (`RenderSegment.part`), and only the rest
  is rendered. The viewer, a ProRes 422 export and pruning all go by the
  parts. A part whose render is gone is rendered under a name of its own.
  Checked frame by frame at 24, 23.976, 29.97 and 59.94 fps by
  `RenderFramesTests`.
- **Keying is quick.** A clip is drawn the same way throughout each gap
  between the spans where a keyframed value changes
  (`ClipStack.changingRanges`, which leaves out keyframes that hold one
  value, as between a fade in and a fade out), so the key repeats the last
  frame resolved there instead of resolving each frame again; the text,
  and so the key, is the same either way. Pieces are keyed side by side.
  Together these took building a timeline that nests dozens of titles from
  3.2 s to 0.17 s.
- **Format.** ProRes 422 without sound in `Cache/Renders/<key>.mov`, drawn
  by the export compositor. A render is written as `<key>.partial.mov` and
  renamed when done; leftovers are deleted when the project opens. The
  folder is capped at 20 GB and evicts least recently used first (playing
  a render counts as using it), never a render the current timeline uses.
  Each plan has the folder listed in the background, and renders start
  once it has been (`RenderScheduler.lookAtFolder`).
- **Pruning.** Renders neither the project nor its last step uses are
  deleted, without asking (`RenderUse`, `RenderCache.prune`). Each
  timeline keeps the plan of the project as its latest step left it and
  the plan of the step before (`ProjectHistory.stepsRegistered` tells
  them apart; a change merged into the last step isn't a new one), plus
  the latest plan of a drag still under way, whose plans aren't steps.
  Windows of one package share these, as each plans only the timeline it
  shows. Show Up to Here plans nothing, which leaves a timeline's plans
  as they were. Timelines no window has shown are planned once when the
  package opens, after its copies and mattes are made, since keys read
  them; nothing is pruned until then, nor at all while the package is
  open if one can't be planned (missing footage, say), nor during an
  export. A timeline's plans are kept as long as the package is open,
  even after it is deleted or no longer shown, and a timeline edited
  through one nested in it keeps its old plan until it is shown again:
  both keep more than needed, never less. The 20 GB cap still applies.
- **Playback.** When the viewer's composition is built, each piece with a
  render plays it from its own track instead of compositing the layers.
  Renders play through the same compositor at the viewer's quality, which
  is cheap since there is one layer to draw. A render can be a fraction
  of a frame shorter than its piece, whose ends are clip edges that at
  rates such as 29.97 fall between frame times; one short by under a
  frame is stretched to fit. In the viewer, a stretch played from its
  render still has the player decode the footage that the next stretch
  drawn live draws (`LayeredInstruction.decodedOnly`), without drawing
  it. Otherwise that footage stopped decoding under the render and
  started again from its last keyframe where the render ended. With
  H.264 keyframes seconds apart, playback stood still there for 0.3 to
  0.9 s. Export doesn't do this, since it never shows a late frame.
- **Background rendering only when idle.** `RenderScheduler` renders one
  piece at a time, starting at the playhead and running to the end, then
  the pieces before it. Any edit, scrub or playback stops the
  render in progress (it starts over later); rendering resumes after two
  seconds of quiet. It also waits while the Mac is hot (serious or
  critical thermal state) or in Low Power Mode. A piece that fails to
  render shows red on the timeline and isn't tried again by itself.
  **Timeline > Render Now** (Option-Cmd-R) renders what is left at once,
  from the playhead, without waiting for quiet, a cool Mac or Low Power
  Mode to end, and tries the failed pieces again; playing, exporting, or
  any edit or scrub stops it, and rendering goes back to waiting. Each finished piece
  rebuilds the viewer's composition so it is used at once, swapped in as
  any item is (see "The viewer's picture"). A render that finishes just as
  play is pressed waits for the next pause, since a swap mid-play holds
  the picture for a moment.

  Rendering several pieces at once was tried and isn't worth it: the GPU
  is already the limit. On an M4 Pro, rendering 16 s of three
  blurred, graded 1080p layers took 2.34 s one piece at a time and 2.22 s
  two at a time (7.04 s and 6.24 s with motion blur on the top layer),
  while the first piece, at the playhead, was ready after 1.09 s instead
  of 0.57 s (3.39 s instead of 1.98 s); three at a time was slower than
  two. `RenderThroughputBenchmark` measures this (run it with
  `RENDER_BENCHMARK=all`, in release; see the test for the commands).
- **Values without a build.** An edit that leaves the project's
  `StructureKey` the same (effect controls and anchor points, which the
  compositor takes, Transform effects whole, which it folds as it draws,
  so one added, removed or switched off is a value too, and volume and
  pan, which the sound taps read) never
  builds anything, paused or playing. Its values go into `LiveValues`, the
  player's own store, which the compositor reads for every frame it draws
  and puts into each clip's drawing (`DrawClip.withValues`). Paused, the
  frame on screen is drawn again from the frames it was drawn from
  (`FrameRedrawer`, see "The viewer's picture"), about 6 ms on an HD
  timeline of three layers and a shape against about 46 ms to build and
  draw; with nothing to draw it from yet (the player paused on a frame it
  drew while playing), the player is asked to draw it again, through the
  compositor, which keeps it for the next edit. A stretch that plays from
  a render holds the values it was made with, so the item draws every
  stretch from its clips instead (`PlaybackModel.playWithoutRenders`):
  only its video composition changes, so the sound plays on and the
  picture stays until the new frame is there. A value drag does that when
  it starts, so none of its steps waits on anything. The renderer's plan
  is made again once value edits pause for 0.3 s, or when a drag ends,
  without swapping the item, since its pieces are named for what they show;
  a finished render then swaps in an item built with it, which shows the
  same picture.
- **Dragging a value.** While a value field is dragged
  (`ProjectHistory.beginGesture`), each step is a write to `LiveValues` and
  a frame drawn again. A change of structure during it (a clip's speed) is
  built when the mouse is released, since retiming is judged by playing,
  and no item is swapped before then. Nothing renders from the drag's start
  until what follows its end (a build swapped in, or the renderer's plan
  made again) is done.
- **Clips' pictures kept between frames.** A clip's finished picture (put
  into the frame and run through its stack and transitions, before it is
  drawn over what is below) is drawn into memory and kept when a later
  frame will draw it again (`ClipPictureCache`), least recently used
  going first past a budget: a sixteenth of the Mac's memory, at most
  1 GB, for the viewer; 512 MB for each export or render. It is kept
  for a clip with Trails, whose copy `delay` later is the picture the
  clip finished as then, so sequential playback and export take the copy
  rather than draw it again; and, for a paused frame drawn again with new
  values, for each clip drawn the same way as the last time
  (`Keeping.steady`), so a drag draws only the clip being changed: 7.0 ms
  a frame to 2.7 ms for one of three graded, blurred 1080p layers. A
  picture is found by everything that decides it (the clip, its footage's
  file time, its resolved steps and transition, its placement, the frame
  and output size, the color space, playing or not), so a frame drawn from
  kept pictures is the frame drawn without. A clip whose picture depends on
  more (what is below it through Blending or a transition's reveal, an
  input, other moments of its footage, a nested timeline) is never kept,
  nor one only moved, which costs no more to draw. The viewer's pictures
  are let go when a build of another structure is played, since a
  replaced file or a changed package isn't in what finds them.
- **Drawing ahead of the playhead.** Half a second after the paused player
  settles (after a pause, seek, new item or change of size),
  `PlayheadPrerenderer` draws the next two seconds from the playhead, then
  half a second before it, through the player's own composition at the
  size it draws, keeping every clip's picture it can (`Keeping.all`).
  They are drawn as playing draws them (the playing motion blur budget,
  looks that draw less while playing), so pressing play there takes them
  instead of drawing the clips again; paused frames draw at their own
  quality and don't. Stretches with nothing worth keeping (plain pictures,
  renders) are skipped, a pass stops once it has kept three quarters of
  the budget so it doesn't push out its own first pictures, and it waits
  while the Mac is hot or in Low Power Mode. Any seek, play, edit or
  change of size stops it. It reaches only as far as it got before play
  was pressed, so it covers a heavy stretch's first seconds at once;
  background renders cover the rest once the timeline is idle.
- **Following other edits.** An edit that changes the structure builds
  a new composition, swapped in once it is built, playing or paused (see
  "The viewer's picture").
- **Drawing frames at once.** The viewer's compositor draws one frame at a
  time, in the order asked for, so a seek lets go of everything queued.
  Export and background renders, which draw without `DrawingOptions`,
  draw two at once (`LayeredCompositor.exportConcurrency`), so one
  frame's work on the processor overlaps the last one's on the GPU: a
  96-frame 1080p export of three blurred, motion-blurred layers went from
  1.39 s to 1.00 s; three or four at once were no faster.
- **Export.** A ProRes 422 export plays every stretch that has a render
  from the cache instead of compositing it again, which is much faster for
  stacked or animated stretches. The render is encoded a second time, which
  costs very little with ProRes 422. A ProRes 4444 export always
  composites from the sources, since a 422 render would lose the extra
  color detail 4444 is chosen for. The sources are the clips' ProRes
  copies, not the original files (see
  [ProRes clip copies](#prores-clip-copies-implemented)): footage
  deeper than 8 bits or HDR is copied as 422 HQ, and footage with
  transparency as 4444. Background rendering waits while an
  export runs.
- **Transparency in export.** An export keeps transparency if and only
  if it is ProRes 4444 and **Keep transparency** is checked in the
  Export window (`CompositionExporter.keepsTransparency`; the checkbox
  is off unless turned on, and only offered for ProRes 4444). Then the
  frame is drawn over clear: what nothing covers, a gap between clips
  included, has alpha 0, and a picture at half opacity keeps its own
  color at half alpha. The alpha is written straight, not
  premultiplied, as ProRes 4444 is read by other apps: Core Image's
  premultiplied color is unpremultiplied before the encoder, which
  stores what it is given and ignores a buffer's alpha-mode tag.
  Otherwise, and always in ProRes 422, which has no alpha, the frame is
  drawn over black, transparency blended onto it, as the viewer shows
  it (the viewer's preview background is never exported). Checked by
  `ExportOutputTests`, read back with ffmpeg (code-review-notes.md,
  F178).
- **Indicators.** A thin strip along the bottom of the ruler shows each
  piece as needing a render (orange), rendering (filling in green),
  rendered (green) or failed (red); stretches that need no render show nothing. Each clip
  that takes part in a piece still to render has a progress bar along its
  bottom edge until all of its pieces are done, on the timeline and in
  the designers. Clips inside a nested
  timeline count toward the nested timeline's clip, and clips an
  adjustment layer reaches count toward the adjustment clip.

Not yet done:

- Only the timeline in the main window is rendered; the external display's
  own editing mode doesn't render.
- A render stopped partway starts over rather than resuming.
