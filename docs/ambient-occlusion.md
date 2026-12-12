# Ambient occlusion: why Glassline doesn't have it

*Русская версия — [ambient-occlusion.ru.md](ambient-occlusion.ru.md).*

In short: Glassline has no ambient occlusion (AO). It is the soft shading in corners and joints that
the Remastered mode added. We built it, then removed it: fixing it cost more than it was worth. The
launcher no longer has the option, and there is nothing to switch on.

## What the effect is

Ambient occlusion darkens places that receive little light: where a wall meets the floor, the corner
under a ledge, the gap between crates. It makes the frame look more solid. Mirror's Edge has its
lighting baked in advance, so the effect was computed from the finished picture on the fly and
existed only in Remastered. It was off by default — most players never saw it.

## Why we removed it

The effect reads the depth of the finished frame, and this game's frame contains transparent things:
baked shadow cards (the soft patches under objects), railings, banner canvas, masts. AO took them for
regular geometry and darkened them: dark stripes appeared on railings and banners, and a dirty fringe
around installations.

Then came a chain of fixes, each breaking something visible:

- shadow cards were told not to write depth — the banner stopped covering the background;
- shadow cards were no longer drawn while AO was on — installations started floating in the air;
- the "shadow card" test was widened — beams, railings and masts disappeared from the frame;
- the rule was narrowed — the beams came back, but the wall behind the banner showed through it.

Every step fixed one thing and broke another. In the end the call was: the gain in the picture is
small, the breakage is noticeable, so the effect went away entirely.

## What we lost

- Corners and joints are a little flatter. That is the only loss.
- Contact shadows under objects are still there: they come from baked cards in the level geometry,
  as on iPad. AO never replaced them — under a large installation it left only a thin dark edge at
  the bottom.
- Everything else is in place: bloom, reflections, god rays, anti-aliasing, motion blur, shadows of
  the runners.

An old settings file may still contain an `ssao` entry — it is simply ignored.

## Can it come back

It can, but not as a checkbox in the launcher. The right way is to compute AO from a separate depth
buffer that only opaque geometry writes to: then railings, cards and banners never enter the
calculation, and there is nothing to break. That is separate work, and it is worth doing only if the
effect earns it.
