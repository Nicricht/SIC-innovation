# Flutter embedded player: verified troubleshooting checkpoint (2026-12-03)

## Observed
- Installed extension 0.4.12, commit 219e855874ff82ba7da3946f14e7c78da9e86495.
- Course page uses Flutter with an open shadow root on FLT-GLASS-PANE. The top document exposed zero iframe/video elements and zero frames during the diagnostic.
- Walking open shadow roots found no iframe/video/source/embed/object/platform-view elements in the observed state.
- Resource Timing exposed a YouTube thumbnail at img.youtube.com/vi/<video-id>/maxresdefault.jpg and the same-origin asset /assets/packages/youtube_player_iframe/assets/player.html.
- Opening the thumbnail's video ID directly on YouTube worked in this instance. The title and visible transcript identified lesson 10; the user saw the transcript panel. Full transcript extraction has not yet been confirmed.

## Safe diagnostic (read-only)
On the course page:
```js
const thumbnailResources = performance.getEntriesByType('resource').map(r => {
  try { const u = new URL(r.name); return {host:u.hostname,path:u.pathname}; } catch { return null; }
}).filter(r => r && /^(img|i)\.youtube\.com$|^(img|i)\.ytimg\.com$/.test(r.host));
console.table(thumbnailResources);
```
No query strings or credentials are collected. Resource timing can contain stale entries from other lessons; a thumbnail alone is not proof of association. For legitimate study use, confirm the video title and lesson against the course before opening its transcript. Do not use this signal to trigger assessment actions.

## Remaining work
- Confirm transcript completeness and coverage using the visible YouTube transcript for study.
- For any future study-only player helper, distinguish stale and ambiguous resource entries; require explicit user confirmation of lesson identity before use. Test absence, duplicates, navigation and mismatches.
- No production extension code, version, updater configuration, or release changed in this checkpoint. No automated assessment answering or submission changes.
