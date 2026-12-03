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

## Second verified checkpoint: transcript extraction
The user ran the visible transcript DOM test on the YouTube watch page (not the course page). The combined selector `ytd-transcript-segment-renderer, transcript-segment-view-model` returned 1,288 elements and 144,106 characters when joined using innerText. The first timestamp was 0:00 and the final segment started at 3:35:10, versus video duration 3:35:18. This is approximately 99.94% endpoint coverage, not proof of no gaps or duplicates. The text contains both visual timestamps and accessibility time labels; clean text extraction and deduplication still need validation. Running on a non-YouTube page previously returned null video ID and zero segments. Store only diagnostic counts here, not the private/unlisted video ID or transcript itself. Production code remains unchanged.

## Third verified checkpoint: clean visible transcript for study
The actual segment markup is `transcript-segment-view-model` with a timestamp div, a separate accessibility timestamp label, and a `span[role="text"]` containing the caption. Earlier CSS selectors returned zero text segments. The read-only selector below recovered 1,288 of 1,288 observed segments and 95,724 characters, excluding timestamp labels. This is 48,382 fewer characters than the raw innerText test. No caption text is retained in this repository.

```js
const segments = [...document.querySelectorAll('transcript-segment-view-model')];
const captions = segments.map(e => e.querySelector('span[role="text"]')?.textContent.trim() || '').filter(Boolean);
const studyText = captions.join('\n');
console.log({ observed: segments.length, extracted: captions.length, characters: studyText.length });
```

Verified for this observed YouTube layout only. No proof of universal compatibility, absence of duplicates, or complete caption accuracy. The production extension and its release remain unchanged.

## Fourth verified checkpoint: local TXT export
The user exported the cleaned visible transcript to a local UTF-8 text file and provided the file for verification. Reading it confirmed 95,724 Unicode characters, 1,288 lines, and 97,888 bytes, matching the prior extraction counts. Export used a text/plain UTF-8 Blob, an object URL, and a download anchor, then revoked the object URL. This confirms the manual study-text export for the observed layout. No transcript content is committed. Production code, release, updater and assessment actions remain unchanged.
