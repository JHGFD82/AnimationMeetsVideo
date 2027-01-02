# 3D scenes

Status: **planned, nothing built**. Clips that stand and turn in depth, a
camera that moves among them, lights, extruded text and shapes, and
imported models. Its sister plan is
[particle-systems.md](particle-systems.md), which shares the first step
here ([the render stage](#the-render-stage)) and later draws in these
scenes.

Numbers marked *target* are goals to measure against, not measurements.
What Apple's frameworks do was read from Apple's documentation on
1 January 2027 and not tried; what only trying can settle is in
[step 0](#building-it).

## In short

- **Two levels.** Any clip can be turned and pushed back in depth, by
  itself, in any timeline (**Space**). And a timeline can be a **scene**,
  where its clips stand in one space, seen by one camera, pass in front
  of and through one another, and take light and shadow.
- **A scene is a timeline with privileges**, as a
  [pattern](pattern-designer.md) is: an item of the project, made in a
  designer that is a mode of the window, placed like footage, drawn as
  one picture. It needs no second editor and no second compositor.
- **The app draws it, in Metal**, as one stage of the Core Image graph
  that every frame already is. Core Image goes on doing everything flat.
  RealityKit, SceneKit and Core Animation don't draw the picture, for
  reasons [given below](#technologies).
- **A scene at rest is the timeline it was made from.** With nothing
  moved in depth, the default camera shows every clip where a flat
  timeline would. That is a test, and the reason a timeline can be made
  a scene and back without fear.
- **Flat cards come first**, then the camera, then light, then solid
  objects. Footage on cards with a moving camera is the multiplane
  camera, which suits drawn animation best and costs least.

## What is there already

| Needed | Today | To do |
| --- | --- | --- |
| A picture in perspective | Flip and Cube (`TransitionRenderer.turned`): four corners projected by hand, drawn by `CIPerspectiveTransform` | One projection for all; those two can use it later |
| A container drawn by code of its own | `GroupDraw.pattern`, kept aside by `@Boxed` | `GroupDraw.scene` beside it |
| Metal inside the Core Image graph | `PatternStage`, `BlendProcessor`: compute kernels in a `CIImageProcessorKernel`, Metal source compiled at run time | The app has **no render pipeline**: no triangles, depth or multisampling |
| A designer over the whole window | `WindowMode`, `PatternDesignSession`, `DraftCard`, `TimelineLock` | A second mode of the same kind |
| Keyframes | `AnimatedValue`, whose `Vector2` already says "3D properties will add a `z`" | `Vector3` |
| Turning | One angle, in 2D | Three angles and an order for them |
| Handles in the viewer | `ViewerHandleSet`, plain logic in frame pixels | A set that projects and unprojects |
| A subject and what is behind it | [Subject Mask](subject-mask.md) and its background plate | [Multiplane from a Shot](#multiplane-from-a-shot) |
| Meshes, models | None | Extrusion, `MediaKind.model` |

[layer-transforms.md](layer-transforms.md#only-2d-for-now) left 3D for
later; this is it.

## Technologies

What each one does here, or why it does nothing. Core Image, Core
Graphics, AVFoundation and Metal are in the app now.

### Draws the picture

| Technology | Its part |
| --- | --- |
| **Metal** (render pipelines) | The scene: cards and meshes as triangles, a depth buffer, 4× multisampling, shadow maps, lighting. Every Mac the app supports is Apple silicon (decision D2), so Apple7 or later, where half-float targets multisample, resolve and blend, and programmable blending, raster order groups, tile and mesh shaders are all there ([feature tables][metal]). Shaders are compiled from source at run time, as `PatternKernels` are |
| **Metal** (compute) | Mipmaps of the cards' pictures, averaging the samples of blur, prefiltering an environment picture |
| **Core Image** | The graph itself. Each clip's stack (blurs, grades, keys, the 83 effect packages) makes the picture on its card, and effects on the finished scene work as on footage. `CIImageProcessorKernel` is where the scene enters the graph; it hands over a Metal command buffer and textures. `CIPerspectiveTransform` stays in the transitions only: it is one picture at a time, with no depth, light or edge in common with another |
| **Core Graphics** | Text, shapes and strokes drawn for a card at the size it is seen. The outlines that are extruded (`CGPath`: `normalized`, `flattened`) |
| **Core Text** | Glyph outlines for extruded text, through `TextOutline` as now |
| **AVFoundation** | Unchanged. `LayeredCompositor` is the one custom compositor for the viewer and exports, gives the scene its decoded frames, and knows nothing of 3D |
| **simd**, Accelerate | Matrices, quaternions, splitting crossing cards. `simd_double4x4` in the model, floats for the GPU |

### Gets material in

| Technology | Its part |
| --- | --- |
| **Model I/O** | Reads models: USD, OBJ, STL, PLY and Alembic are the types [it lists][modelio]. USDZ isn't among them, so `canImportFileExtension` is asked. Gives meshes, normals, tangents, materials and skeletons, which are copied to Metal buffers |
| **Image I/O** | Textures of models, and environment pictures with more than white in them (OpenEXR, HDR) |
| **RealityKit**, off the render path | A candidate for one job: `MeshResource(extruding:)` makes an extruded, chamfered mesh of a path or a string ([macOS 15][extrude]). If its vertices can be read back, that saves writing a triangulator. It is main-actor only, so it would run once an edit, never in a frame |
| **Vision** and **Core ML** | Vision finds subjects already (Subject Mask). Vision lists no depth request, so depth from a flat shot would take a Core ML model: Depth Anything V2 Small is on [Apple's model page][coreml] (50 MB), [under Apache 2.0][depth]. Its larger sizes are for noncommercial use only. Trained on photographs; how it does on drawings isn't known |
| **Quick Look Thumbnailing** | Pictures of models in the browser |

### Draws the interface

| Technology | Its part |
| --- | --- |
| **SwiftUI** | The designer, its plan view and the handles, drawn in `Canvas` over the viewer as all handles are |
| **Core Animation** | What it does now: the layers the viewer's picture and the interface are shown in, and `CATransform3D` where a small preview tilts. Not the scene (below) |

### Looked at, and not used for the picture

| Technology | Why not |
| --- | --- |
| **Core Animation** as the renderer (`CATransformLayer`, `CARenderer`) | It has real 3D layers, and `CARenderer` can draw a layer tree into a Metal texture at a given time. But it has no lights, no lens, and no blend modes, stacks or color spaces of ours, so each card would still be drawn by us and the result matched to ours. `AVVideoCompositionCoreAnimationTool` lays animation over a finished video: a second renderer beside the one compositor |
| **RealityKit**, `RealityRenderer` | [Main actor only][realityrenderer], and moved on by a time step. The compositor draws two export frames at once, off the main thread, and any frame on its own |
| **RealityKit**, `LowLevelRenderer` | New in macOS 27 and the closest fit: it [encodes into a command buffer of ours][lowlevel]. It also does tone mapping and color conversion, and whether those can be turned off, how it orders see-through surfaces, and which threads it allows aren't stated. Cards need all three. **Step 0 tries it**, for the lighting of solid objects alone |
| **SceneKit** | `SCNRenderer` would do much of this, at any time, into our command buffer. But Apple has it in [maintenance mode][scenekit], with its documented range ending at macOS 26 |
| **ImageKit** | Its name promises more than it has: [it is a set of ready-made AppKit panels][imagekit] (an image view, an edit panel, a slideshow, camera and scanner browsers, a picker for Core Image filters). Nothing in it draws in 3D or into a texture. The browser and the Effects Library already do what its views would. If pictures straight from a camera or scanner are ever wanted for textures, `IKCameraDeviceView` and `IKScannerDeviceView` are the ready way |
| **MetalFX** | Upscaling for games. Its temporal kind needs the frames before, which a seek doesn't have |
| **Metal ray tracing** | There on every supported Mac, and in hardware from Apple9 (M3). Shadow maps do for cards; kept for [later](#not-in-this-plan) |

[metal]: https://developer.apple.com/metal/Metal-Feature-Set-Tables.pdf
[modelio]: https://developer.apple.com/documentation/modelio/asset-file-types
[extrude]: https://developer.apple.com/documentation/realitykit/meshresource/shapeextrusionoptions
[coreml]: https://developer.apple.com/machine-learning/models/
[depth]: https://github.com/DepthAnything/Depth-Anything-V2
[realityrenderer]: https://developer.apple.com/documentation/realitykit/realityrenderer
[lowlevel]: https://developer.apple.com/documentation/realitykit/lowlevelrenderer
[scenekit]: https://developer.apple.com/videos/play/wwdc2025/288/
[imagekit]: https://developer.apple.com/documentation/quartz/imagekit

## What the person sees

### Space, on any clip

A pinned section of the effects panel, under the stack and above the
transitions, closed until used:

| Control | At first | Does |
| --- | --- | --- |
| Position | 0, 0, 0 | Moves the card: right, down, and away from the viewer |
| Turn | 0°, 0°, 0° | About its upright, level and facing axes, in that order |
| Scale | 100% | Of the whole card |
| Face Camera | Off | Keeps it turned to the camera |

It is pinned, and not one more effect in the list, because of what the
list means. Each effect works on the flat picture the one above hands it;
once a picture stands in space it is no longer flat, and a blur after that
would have no one plane to work on. So the stack paints the card, and
Space stands it up. Transform stays as it is, in the card's own plane. To
blur a turned clip on the screen, nest it, or use an adjustment clip.

In an ordinary timeline each clip is seen by the default camera alone.
Layer order still decides what covers what.

### A scene

**New Scene**, and **New Scene from Clips** as for patterns. Inside:

- **Clips are cards** at the place their Space gives. What is nearer
  covers what is further, and cards that cross cut through each other.
  Cards at the same depth go by layer order.
- **A camera layer** at the top holds **camera clips**. Where one plays,
  the scene is seen by it; where there is none, by the default camera.
  Cutting between cameras is therefore cutting, with the tools the
  timeline has, and snaps to beats as footage does.
- **Lights** are listed in the scene's settings, as a pattern's ripples
  are: Ambient, Sun, Lamp and Spot, each with a name, a switch, color,
  strength and keyframes.
- **Groups move together** by nesting: a nested timeline is one card; a
  nested *scene* set to **Same Space** puts its clips in the outer one,
  moved as one.

Outside, a scene is a clip: one picture with an alpha, trimmed, graded,
retimed and nested like any other. Nothing inside sees what is below it,
as with [any nested timeline](effects.md#nested-timelines-are-closed-groups).

### The camera

| Control | At first |
| --- | --- |
| Position, and Look At (a point or a clip) or Turn | Twice the frame's longer side in front of its middle |
| Lens | 72 mm (28.1° across), which is that distance |
| Roll | 0° |
| Focus (a distance or a clip), Aperture | Everything sharp |
| Shutter | Off |

That distance is the one Flip and Cube use, so the three agree.

**Moves in one click**, as a pattern's loops and ripples are: Push In,
Pull Out, Slide, Orbit, Crane, Dolly Zoom, Handheld, Rack Focus. Each
writes ordinary keyframes over the camera clip. Since the controls are
ordinary too, Beat Keys, Audio Keys, Wiggler and expressions drive a
camera with nothing added.

### The Scene Designer

A mode of the window (`WindowMode.designingScene`), built on what the
Pattern Designer made: the card along the bottom with the scene's own
timeline and settings, the live browser, viewer, inspector and effects
panel, a session with its own undo, Done and Cancel.

What it adds is a second look. In the viewer: **Camera**, what will be
seen, or **Free**, an orbit around the scene with the camera drawn as a
frame in it. In the card: a **plan**, the scene from above or the side,
with each card as a line, the camera's view as a wedge and the focus as a
bar across it. Depth is hard to judge from the front and easy from above,
and the plan is a drawing, not a second render. Dragging works in both.

**Starters**, while it is empty: Multiplane (sky, far, middle and near
cards), Gallery Wall, Card Flip, Title in Depth, Tunnel.

### Multiplane from a Shot

For one shot, **Split into Depth** makes a scene of cards: the subject,
cut by its Subject Mask, in front, and what the shot shows of its
background behind. Where the background holds still, `SubjectPlate`
already learns its color at each pixel the subject uncovers; what is never
uncovered is filled in from around it, good enough for a slow move and
said to be a guess. A shot whose background moves is offered only the
cards, with the gap to be filled by hand. A push in then has real
parallax, and no depth model is needed for it.

## How it is drawn

### The render stage

Shared with particles, and the first thing built. `RenderStage`, in
`Rendering/Stage/`, is `PatternStage` for triangles: a
`CIImageProcessorKernel` that encodes render passes. It has:

- **Its own targets.** Apple's page shows compute work in these
  kernels, not render passes, and doesn't promise the output can be a
  render target. So passes draw into private multisampled half-float
  textures, kept between frames, and a small kernel copies the result to
  Core Image's. If the output turns out to take a pass directly, the copy
  goes.
- **Tiles.** Core Image draws a large frame in parts. Each part is drawn
  with its own offset viewport, and everything that costs (cards'
  pictures, shadow maps, a simulation) is made once before, as
  `DrawnPicture` does for repeated looks.
- **The mark.** Core Image takes two stages with the same inputs for one
  ([found in the Pattern Designer](pattern-designer.md#what-step-7-measured)),
  so each has the input of its own that `PatternStage.mark` makes.
- **No color management**, as everywhere: the timeline's encoded values,
  premultiplied. See [Light](#light).

### Cards

1. **Paint.** Each card's stack is drawn flat, by the code there is, over
   transparency. Its size follows how large it is seen: the largest scale
   of it in view, in steps of √2, never past footage's own pixels. Text
   and shapes are vectors, so a title stays sharp as the camera comes
   close.
2. **Keep.** That picture doesn't depend on the camera. Cards whose own
   picture stands still are painted once and only projected after, by
   `ClipPictureCache`. A camera moving over stills then costs almost
   nothing but the last step.
3. **Order.** Cards are see-through at their edges, so they are drawn
   back to front, not by depth buffer. Cards are flat and few, so the
   order can be exact: a binary space partition splits cards that cross
   along the line where they do. Cards in one plane stay in layer order.
4. **Draw**, with mipmaps and anisotropic sampling, since a floor seen
   aslant shimmers without them, which `CIPerspectiveTransform` can't
   help. Solid objects go first, into the depth buffer, and cards are
   tested against it.

**Edges that meet don't show a seam.** The faces of a box share each
pixel by its samples, and a sample belongs to one face: the pattern's rule
that each point has one owner, here kept by the hardware. It holds while
both are drawn in one multisampled pass, so they always are.

### Blur of lens and motion

One way for both: the scene is drawn several times, each time from
another point of the lens and another moment of the shutter, and
averaged. Cards' pictures are painted once for all of them. This is exact
for see-through edges, crossing cards and what shows round the side of a
near one, each of which a blur by depth gets wrong, and it smooths edges
on the way.

What it costs is samples: too few and a strong blur falls apart into
ghosts. A card out of focus is read from a smaller mipmap to fill the
gaps between. The viewer uses 4 while playing and 16 paused; exports 64
(*targets*, set in step 5). The clip's own Shutter goes on working for
what moves on the card.

### Light

Off until a scene has one, and then only on clips with **Takes Light**.
Footage is lit already; a grade by a lamp nobody asked for would be a
mistake on every clip.

Lighting is worked out in linear light and put back into the timeline's
encoding, with the `toLinear` and `fromLinear` the
[Light effects](effects-light.md) use, for SDR and HDR alike. Cards are
still laid over each other in encoded values, as layers are, or a scene
at rest would differ from its timeline.

Shadows are shadow maps, one per Sun or Spot that casts, with the cards'
alpha cut out of them, softer further from what casts them. Solid objects
use the usual metal-and-roughness shading, and an environment picture for
what they reflect.

### What else has to know

- **Render keys** hold the camera, lights and every Space on each frame.
- **Hidden layers.** A covered layer is left out today if nothing shows
  past the one above. In a scene a camera can look round it, so that is
  off there.
- **`FrameMemory`** counts cards' pictures, samples and shadow maps.
- **Nesting.** Drawing runs deep on a small stack; the scene's values are
  `@Boxed` and its code in functions of its own, as the pattern's are.
- **Dragging a value** redraws the paused frame without a build
  (`FrameRedrawer`), so Space and camera values are read through
  `ClipStack` like the rest.

## The model

- `TimelineClip.space: Effect?`, of a pinned kind (`EffectKind.space`),
  as a pattern clip's Contents are. So its controls keyframe, paste, take
  expressions and save by the code there is.
- `Timeline.scene: SceneSetup?` makes a timeline a scene, beside
  `Timeline.pattern`; never both. It holds the lights and the
  environment.
- `ClipSource.camera`, on a layer of a new kind, `.camera`. Some 70 files
  read a clip's source; each is checked, as patterns did.
- `Vector3`, and `ControlDefinition`s of three numbers.
- **Space's axes**: x right, y down, as the frame's are, z away from the
  viewer; pixels of the scene's frame; origin at its top left, z 0 the
  plane where a picture is at 100%.
- `Model/Scenes/` holds the projection, the partition and the camera's
  moves, with no drawing in it, and is tested alone.
- In the file all are optional and left out at their defaults. An older
  app refuses a project with one, by name, as it does patterns.
- Scripts read and set `timeline.scene`, `clip.space` and camera clips.

## Solid objects

After cards, lights and blur, in two parts:

1. **Extruded text and shapes.** **Depth** and **Bevel** on a text or
   shape clip in a scene, with a material for the sides. The front keeps
   its fill, gradients included. The outlines are there (`TextOutline`,
   `ShapeGeometry.swift`); the mesh comes from RealityKit if step 0 finds it
   can, or else a triangulator of ours over the flattened, normalized
   path. A flat face can't curl, so effects on such a clip paint the
   front only, and the panel says so.
2. **Models**, as media of a new kind: imported, listed, replaced and
   found again as files are. Material from the file, or **Plain**,
   **Toon** (bands of light and an ink line, for standing beside drawn
   footage) or a **picture** of the project on a named surface, so that
   footage plays on a model's screen. Skeletal and baked animation plays
   in the clip's time. glTF isn't read by Model I/O and is refused with
   what to convert it to.

**Patterns on surfaces.** A card can be bent: **Flat**, **Cylinder**,
**Tunnel**, **Sphere**, **Wave**. A pattern already knows its strides, so
its wrap is rounded to a whole number of them and it closes round a
cylinder or tunnel with no seam, which no other picture can promise. A
sphere can't be covered so; it shows its poles.

## Issues expected

- **Quality at a slant.** A card's picture has one resolution and a floor
  needs many. Mipmaps and anisotropy help to a point; a camera skimming
  the ground will look soft near and is the worst case to test.
- **Blending modes in space.** A mode reads what is behind. In a scene a
  Blending step at the end of the stack works, by the order above; one in
  the middle has no backdrop yet and is dimmed with a note, as under
  Pass Through. Two cards that cross blend in halves, rightly.
- **Transitions inside a scene.** Dissolves and moves work. Those of two
  pictures (wipes, Cube) need both on one plane, and the clips may stand
  in different places. They are dimmed there at first.
- **Adjustment clips inside** adjust the layers below them, which in a
  scene aren't what is behind. They are refused in scenes at first; one
  over the scene clip does what is usually wanted.
- **Cost of painting.** Ten layers of 4K footage are painted at 4K before
  any is projected. This, and not triangles, is where time goes.
- **Discoverability.** Two ways into 3D can confuse. Space in an ordinary
  timeline offers **Make This a Scene** once two clips use it.

## Accessibility

Every card, light and camera is an element with its place read out
("400 pixels back, turned 20 degrees right"), and actions to move it. All
drags have keys: arrows move in the plane of the screen, and with Option
in depth. The plan is a list to VoiceOver, nearest first. With reduced
motion the Free view cuts rather than glides. Camera moves with fast
swings get a note, as flashing looks do.

## Testing

- **Rest**: for stacks of clips of every kind, a scene with nothing moved
  and its timeline draw the same picture, within a half float's rounding.
  This guards everything else and runs in the suite.
- **Any order**: a frame drawn alone, after its neighbors, and in an
  export is the same.
- **Geometry**: projected corners against values worked out by hand;
  partition of random crossing cards against a depth test at each pixel.
- **Seams**: a closed box over white, its alpha 1 everywhere, at random
  turns, as `PatternSeamTests` does for patterns.
- **Tiles**: a frame drawn whole and in tiles is the same.
- **Budget**: `SCENE_BUDGET=1`, in release, as `PATTERN_BUDGET`. *Target*
  on an M4 Pro at 1080p: 10 still cards under a moving camera in 4 ms,
  drawn once without lens or shutter blur; 10 of footage in 12.
- Snapshots of the designer, and events for its handles.

## Building it

Each step leaves the app working, and can be merged alone. Steps 1 to 4
are the release that matters; 5 and 6 make it look like film; the rest is
for when they are liked.

0. **Spike**, thrown away after. On a Mac, in a context set up as the
   compositor's: a render pass inside a `CIImageProcessorKernel`, with
   and without the copy, whole and in tiles, at 1080p and 4K, its cost
   beside a compute pass; cards with alpha and 4× samples into half
   floats; `LowLevelRenderer` with tone mapping off, off the main
   thread; whether `MeshResource(extruding:)` gives its vertices back.
1. **The render stage.** Shared; particles start from here too.
2. **Space** on a clip, with its handles, in any timeline.
3. **Scenes of cards**: model, saving, order, kept pictures, the default
   camera, and the Rest test. Edited as a plain timeline, without a
   designer, as patterns first were.
4. **The camera** and **the Scene Designer**: camera clips, moves, Free
   view, plan, starters.
5. **Lens and shutter blur.**
6. **Light and shadow.**
7. **Multiplane from a Shot.** Needs only step 4 and could come sooner.
8. **Particle systems in a scene**
   ([particle-systems.md](particle-systems.md#in-a-scene)).
9. **Bent cards and patterns on them**, then **extruded text and
   shapes**.
10. **Models.**

## To decide

Each has a proposal, taken unless the owner says otherwise:

1. **Which goes first?** The render stage, then the first release of
   particles, then scenes. Particles leave the compositor's model alone;
   scenes change how layers meet, and gain from a stage already proven.
2. **Is a camera a clip or a setting?** A clip, for cutting. It costs a
   new kind of layer.
3. **Are models wanted at all?** They are last because they bring the
   most (materials, skeletons, file trouble) for the least gain to an
   editor of drawn footage. Steps 0 to 9 don't need them.
4. **May a 50 MB depth model ship with the app?** Not proposed. Subject
   Mask does the common case.

## Not in this plan

- Modeling, sculpting or rigging; physics between objects.
- Ray-traced reflections and shadows, and global illumination.
- Gaussian splats, which RealityKit draws on macOS 27 and we couldn't
  easily. Worth another look if they come to matter to editing.
- A 3D camera solved from footage's own motion.
- Export as spatial or stereo video: two cameras would do it, and it is a
  plan of its own.
