# Subject Mask

Status: **steps 1–3 built** (the engine, mattes kept by source frame,
and the effect); steps 4 and 5 are planned. Cutting a drawn character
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
2. **Judge.** Starting from all frames, those whose mask the others'
   colors don't agree with (an overlap under 0.94) are left out, and the
   colors counted again, up to four times. What remains is trusted. Bad
   frames must not teach: Vision dropping dark hair makes dark hair the
   background's color.
3. **Matte.** Each frame's palette comes from its 12 nearest trusted
   frames. A trusted frame keeps Vision's mask but for its edge, 8 pixels
   each way, which colors and ink settle, and gaps surely of the
   background's color (between hair and arm), which are opened. Any other
   frame is masked by color alone (`repaired`).
4. **Snap** (`InkSnap`). What is still unknown is a watershed from both
   sides over ink and steps in brightness. The outline goes with the
   subject.

Where the colors can't tell the two apart (a dark room at night), no frame
is trusted, and each keeps Vision's mask, snapped (`unsure`). Lengths are
for a frame 1080 pixels high and scale with it. Mattes are hard: 0 or 255.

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
- With no trusted frames, narrow gaps between locks of hair stay filled.
- What is drawn over the characters (an impact star) is part of the mask.
- A gap Vision fills in every frame lowers every frame's agreement with
  the colors. A few percent of the subject, as between hair and arm, is
  opened; one of a tenth or more leaves no frame trusted, so every frame
  is `unsure` and keeps it filled.

## The effect

Subject Mask is in Keying & Masks, with Feather, Expand, Keep and
Amount as Path Mask has. On a clip it cuts to the subject of the clip's
own footage; on an adjustment clip, to that of the top clip of footage
it reaches at each moment (`SubjectMaskFollowing`), so an adjustment
layer over a character's shot cuts the layers it reaches as its Path
Masks did. Its place in the stack counts: the matte is moved by the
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
over a minute only round the part played. It reads a scene's frame
times without decoding them, then hands the engine each frame as it is
decoded, twice (survey, then matte), on `SampleReading`'s queue, so no
scene is held in memory. Nothing new starts while playing.

Until a frame's matte is made, the effect cuts nothing. Each frame's
render key says which matte it cuts with and whether it is made, so a
background render drawn before is drawn again; background renders wait
until all are made, the viewer is built again as each scene is, and an
export makes those missing first, after the viewer copies.

### Testing

`SubjectMaskerTests` draws its own shots and stands in for Vision.
`SubjectMaskEffectTests` cuts with mattes written straight to the
store; `SubjectMaskMakerTests` checks what is wanted, and makes a real
movie's mattes.
`SubjectMaskBenchmark` runs real frames from a folder, which the footage's
rights keep out of the repository:
`SUBJECT_MASK_BENCH=<folder> swift test -c release -Xswiftc -enable-testing --filter SubjectMaskBenchmark`.
The folder's layout is in the suite's comment.

## Building it

1. **The engine** (done).
2. **Mattes by source frame** (done; see above). Kept in Caches, not the
   package's `Cache/` as first planned, so projects share them.
3. **The effect** (done), on a clip or an adjustment clip, which follows
   the top footage it reaches. Not yet: picking which layer an adjustment
   follows, Snap to Ink and a View control to show the matte, and showing
   in the effect's panel how far the mattes are made.
4. **Click to fix** in the viewer: a click removes the flat area under it,
   Option-click adds it, on every frame holding the same drawing. A fixed
   frame is trusted, and so repairs those round it. Fixes are the
   person's work, so they are saved in `project.json`. With a keyboard and
   VoiceOver path ([accessibility.md](accessibility.md)).
5. **Hard frames**: list those repaired or unsure; let a Path Mask add to
   or cut from the matte; macOS 27's click to segment for larger fixes.
   Try a network that tracks a mask through video (SAM 2, Cutie) on the
   benchmark's `unsure` shots, and add it only if it does better there.
