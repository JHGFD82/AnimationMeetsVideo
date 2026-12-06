# Shadow effects

Status: **built**. Six effects in the Shadows category of the effects
library (`"category": "shadow"`), each a built-in
[effect package](effect-packages.md) in
`Sources/AnimationMeetsVideo/Resources/Effects/`: Drop, Inner, Long,
Cast, Contact and Pattern Shadow. `ShadowLookTests` draws each on a
known picture; with `SNAPSHOT_DIR` set it also writes each at its
defaults as a PNG to look at.

## The effects

| Effect | Controls | What it does |
| --- | --- | --- |
| Drop Shadow | Angle, Distance, Softness, Spread, Color, Opacity, Show, Amount | The picture's silhouette behind it, moved and blurred. |
| Inner Shadow | Angle, Distance, Softness, Spread, Color, Opacity, Amount | Shades the picture's own edges, as if it were seen through a hole cut in a sheet above it. |
| Long Shadow | Angle, Length, Fade, Softness, Color, Opacity, Show, Amount | The silhouette swept along Angle into one solid shadow, losing Fade of its strength by its end. |
| Cast Shadow | Ground, Angle, Length, Softness, Fade, Color, Opacity, Show, Amount | The shadow of a picture standing on the ground, laid down from the line level with Ground: sharp at its base and softer further away. |
| Contact Shadow | Ground, Reach, Depth, Softness, Color, Opacity, Show, Amount | The dark patch where a picture rests on the line level with Ground. It follows the picture's width, and fades as the picture is lifted, gone once it is Reach above the line. |
| Pattern Shadow | Pattern (Blinds, Window, Leaves), Center, Size, Angle, Softness, Sway Speed, Color, Opacity, Amount | The shadow of something out of shot falling across the picture, swaying while Sway Speed isn't 0. |

- Angles are where the shadow falls, clockwise on screen: 0° right, 90°
  down. For Cast Shadow 90° is toward the viewer and -90° away, behind
  the picture. Its handle in the viewer sets Angle and Length together.
- Softness is a distance in the timeline's pixels, twice the blur's
  standard deviation. Cast Shadow's is a share of the distance from the
  ground line, and Pattern Shadow's a share of the pattern's scale.
- Spread fills in a soft edge, up to a solid one at its outside.
- Cast Shadow's Fade is how much is lost by each quarter of the frame's
  height along the shadow.
- Show draws the shadow without the picture, to grade or blend it on a
  clip of its own.
- Ground starts where the base of a new Text clip's letters is.

## What they need

All but Pattern Shadow come from the picture's alpha, so they suit
titles, shapes, stills with transparency, keyed or masked footage, and
footage scaled down within the frame. Behind opaque footage that fills
the frame there is nowhere for a shadow to show; Inner Shadow shades its
edges, and Pattern Shadow falls on any picture.

A shadow is drawn at its own place in the stack. Below a Transform it
keeps its direction and its ground while the picture moves, as a light
in the scene would; above one it moves, turns and scales with the
picture. Opacity above it fades the shadow too.

## How they draw

The shadows behind a picture use the passes the glows do
([effects-light.md](effects-light.md#passes)): the first draws a matte
in alpha, a blur softens it, and the last puts it under the picture.

- **Long Shadow** joins the sweep so far to itself moved by half the
  length, then a quarter, and so on, so any length takes about
  log2(length) passes of two samples rather than a sample a pixel.
- **Cast Shadow** blurs each pixel over a disk as wide as its distance
  from the ground calls for, in two passes of 64 samples.

Colors are read as Rec. 709 values and turned into the timeline's
through light, so a shadow's color is the same in SDR and HDR. Pattern
Shadow multiplies the picture's light by its color. The others cover,
blending the timeline's encoded values as layers do.
