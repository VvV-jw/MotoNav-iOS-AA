# Navigation Surface Ownership

This suite compiles the unchanged production `SDKDrivingSurface` with explicit
UIKit/AMap boundary types. It exercises GPS and simulation sessions across 1,000
detach/reattach cycles, checks weak SDK registration and strong session ownership,
and rejects late page/session cleanup after a replacement session or manager.

It also extracts the real `Settings.theme` property to verify that assigning the
current theme does not cancel a map transfer. Only `@Published` and the initial
test value are adapted. Production lifecycle wiring and source hashes are audited.

The boundary manager supplies only explicitly emitted callbacks. The suite never
creates navigation positions or claims to prove the closed-source SDK engine's
continuity. Verify that separately on the newly installed phone application.
