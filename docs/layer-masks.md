# Layer masks

Status: **implemented**, on every timeline's video layers. Step 2 of
[pattern-designer.md](pattern-designer.md).

A video layer can be **Masked By** another, from its header's context
menu: **Layer Above**, or any other video layer in the timeline by name.
The mode is Matte's: Alpha, Luma, or either inverted.

- **The mask is a layer like any other**: its clips have their places in
  time, effects, Transform and keyframes, and what cuts is their
  finished picture, drawn alone over nothing, as a nested timeline is. A
  Blending step on the mask layer so has nothing to read and does
  nothing to the mask; nor has an adjustment clip there, and its header
  says so. A nested timeline that hands its move down to its layers
  hands the same one to both, so they stay in line; its opacity counts
  once, on the layer. The mask layer's sound still plays, and its header
  says so.
- **What is cut** is what the masked layer does to the picture: its
  clips are drawn over what is below as if there were no mask, and the
  mask then mixes that with what was below. With `B` the picture below,
  `D` the picture with the layer drawn over it and `m` the mask, the
  result is `B(1 − m) + D·m`, premultiplied. `m` is what Matte uses: the
  picture's alpha, or for Luma its brightness over black, so a
  half-clear white counts as half. For a layer that only covers what is
  below, this is exactly its picture with its alpha cut.
- **Why it is mixed rather than cut first.** Three things in a layer
  read what is below them: a Blending step, an adjustment clip, and a
  transition drawn from two whole pictures. Drawn alone over nothing,
  the layer would give them nothing to read, and Multiply under a mask
  would look like Normal. Mixed after, all three look as they do
  unmasked, and masking an adjustment limits where it adjusts.
- **Layer Above** means the nearest video layer above, adjustment layers
  included; audio layers are skipped, and a layer with none above can't
  choose it. It is whichever layer is above now, so one moved or added
  in between becomes the mask, and the header names it. To keep one
  layer as the mask, pick it by name.
- **The mask layer isn't drawn itself** while a layer is set to be
  masked by it, and says so in its header; **Also Show** draws it a
  second time in its own place, blending and all, which doesn't change
  the mask. Hidden with its eye, it masks nothing. Its clips'
  thumbnails and filmstrips, and the masked layer's, show the clips
  unmasked.
- **One layer can mask several.** The mask's picture is made once a
  frame and shared; each layer is mixed by it on its own. A mask can be
  masked, and then cuts with its masked picture.
- **Never in a circle.** The menu doesn't offer a layer that would, by
  the masks of masks, mask itself. Moving or deleting a layer can make
  Layer Above mean one that would: the mask then stays with the layer it
  had, by name, or goes with it when that is the one deleted
  (`Timeline.rearrangeLayers`). A file with a circle, as only a hand
  edit makes, is refused with the layer named. Masks of masks go as deep
  as nested timelines do (`NestingLimit.deepest`).
- **Deleting a mask layer** leaves the layers it masked by name uncut.
- **Where it has no clip** it covers nothing, so what it masks is gone
  there, or whole when inverted. With the playhead parked there, the
  icon in the masked layer's header is a warning that says which.
- **The first mode** is Luma when every clip on the mask layer is
  plainly opaque, by its settings alone and nothing analyzed: a Solid
  with no other effect that covers the frame, whose alpha would cut
  nothing. Otherwise it is Alpha. Picking another layer keeps the mode.

Matte stays, for a picture that belongs to one clip. On a clip in a
masked layer both work: Matte in its place in the clip's stack, then the
layer's mask on the result.

Copies keep their masks. A duplicated timeline's name its own layers; a
duplicated layer is cut by what cuts the original; and clips nested into
a timeline of their own keep a mask that comes with them, and lose one
whose clips are left behind.

## In the header

A masked layer's header shows a half-filled circle and a mask layer's a
pair of theater masks. Each says what it does when pointed at and to
VoiceOver, and is a menu: the layer and mode to be masked by, or Also
Show. The same choices are in the header's context menu, and VoiceOver's
actions on the header have Mask by the layer above and Remove mask
(`LayerMaskSummary`, `LayerMaskControls`). Each choice is one undoable
edit ("Mask “Video 2”").

## In the project

`TimelineLayer.mask` holds the mode and either `.above` or a layer's ID,
and `showsAsMask` is Also Show. In `project.json` a layer has
`"mask": {"mode": "luma", "layer": "…"}`, without `layer` for Layer
Above, and `"showsAsMask": true`. A `layer` the timeline doesn't have
cuts nothing. Scripts read `layer.masked_by` and `layer.mask_mode`.

## Drawing it

When a timeline is resolved (`CompositionExporter.stacked`), a masked
layer's clips are gathered into one node with those of its mask
(`MaskedDraw`), and a layer that only masks is left out of the stack.
`Drawing.drawMasked` draws the layer's clips over what is below and mixes
by the mask. A masked adjustment's node also holds what it reaches, to
draw it unadjusted where the mask leaves it out.

The node counts wherever the tree is walked: tracks, render keys,
animated ranges, memory, the nesting limits, and value drags. A masked
clip never passes straight through to an export, and isn't taken to hide
what is under it.
