# Stadium sometimes loads taller than the window

**Status:** Open.
**Affected:** Helix Stadium Native 1.5 in PR #4, on macOS 27.2.

## Symptom

Now and then Stadium loads with its editor taller than Pluck's window, so its bottom edge, including its resize corner, is cut off. Seen when switching to Stadium with Pluck's sidebar hidden (in an out-of-process test build), and rarely with the in-process relaunch build. It hasn't been reproduced on demand.

## Hypothesis

A height race between Pluck and the plugin while Stadium loads:

- Pluck sizes the editor to the visible area (at least 600 pt tall) and, once the editor is ready, animates the window to the plugin's default size (`fitWindowToPlugin`, 720 pt tall for Stadium).
- If Stadium sets its own view size after Pluck's last layout pass, and no later layout pass corrects it, the editor would stay taller than the window until the next resize.

## Next steps

- Log the plugin view's frame, the document view's frame and the window's content height around a Stadium load and the window auto-fit, to see which size wins and when.
- Check whether resizing the window by a point corrects it, which would confirm a missing layout pass.
