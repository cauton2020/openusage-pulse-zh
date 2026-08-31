# Floating Rail

The floating rail is a small always-on-top pill that keeps your subscription quotas in view while you
work, without the popover open. Each provider gets a ring: how much of its tightest limit is gone,
with the provider's mark in the middle and the used percent underneath.

The glance language — edge-docked rings, hover detail, collapse to a sliver — follows
[Pulse](https://github.com/qunqin24/Pulse) (Apache-2.0). The implementation is original to
[OpenUsage](https://github.com/robinebers/openusage); Pulse's source is not copied.

It's off by default. Turn it on with **Show Floating Rail** in [Settings](settings.md#floating-rail).

## What it shows

The rail draws the providers that report a real subscription quota from the account itself — the ones
a ring can honestly fill:

- [OpenCode](providers/opencode.md)
- [Cursor](providers/cursor.md)

They appear in your own provider order, the one you set in Customize. A provider turned off in
Customize leaves the rail; turn both off and the rail hides itself rather than showing an empty pill.

Each ring shows **whichever percent quota is closest to being used up**, so a glance reflects the
limit that will actually bite first — Cursor's Other Models bar rather than a still-full Total
Usage row, OpenCode's monthly window rather than a fresh session. Spend tiles and request counts
are left off the rail. A ring with no reading behind it shows an empty track and an em dash —
never "0%", which would be a different claim.

The rail has its own glance language, independent of the dashboard's Used/Left toggle:

- the arc fills with how much is **gone**
- the figure underneath is that same used percent
- the colour is how close the limit is to running out: green below half, amber from half, red in the
  last quarter, a darker red once it's spent

The three always agree. Colour is readable before the number is.

## Reading and refreshing

The rail draws from the same cached data as the dashboard and updates with it, so it never adds
network traffic of its own. See [Refreshing & caching](refreshing.md) for the schedule.

**Hover a ring** to open a detail card with every percent quota that provider reports — the name,
how much is gone, and when it resets. The card stays inside the window: a tall one (Cursor lists
several quotas) slides down rather than losing its header off the top. Moving onto the card keeps
it open; leaving both the rail and the card closes it. **Click a ring** to refresh just that provider. While the fetch is in
flight the ring quietens and a short segment travels around it. Clicking empty rail space does
nothing but pick the rail up — see below.

## Moving it

**Drag the rail** anywhere on screen. Bring it within about 32pt of the left or right edge and it
fuses to that edge, flaring into it so it reads as grown out of the side of the screen rather than
parked next to it. Pull it away and it closes itself back into a free-standing pill. Docking happens
as you drag, not on release, so the rail never jumps out from under the pointer.

Where you left it is remembered as a fraction of the room it has to move in, not as a fixed point, so
it lands somewhere sensible when the display, the menu bar, or the Dock changes between runs. The
rail always stays wholly on screen, and keeps a little room under the menu bar and above the Dock
so expanding it never tucks its top under either.

The rail is on every ordinary desktop Space and stays alongside full-screen apps.

## Hiding out of the way

A docked rail winds down to a thin sliver at the screen edge when the pointer leaves, and draws itself
back out when the pointer returns to that sliver. That's **Hide When Not Hovered**, on by default.

While hidden, the sliver takes on the alert colour if one of the quotas it's covering is half gone or
worse — hiding the rail shouldn't hide the thing worth seeing. Expanded, the rings say that
themselves, so the surface stays black.

A free-standing rail always stays open: out on the desktop it's where you deliberately put it, and a
pill hiding in the middle of the screen is neither out of the way nor easy to find again. The
**Hide When Not Hovered** toggle is disabled while the rail is free.

The rail never takes focus from what you're working in — clicking it doesn't activate OpenUsage, and
clicks in the empty space around the rail pass through to whatever is behind it.

## Accessibility

Each ring is a button to VoiceOver, labelled with the provider and its reading, with a **Refresh
Usage** action. The rail as a whole is labelled Floating Usage Rail.
