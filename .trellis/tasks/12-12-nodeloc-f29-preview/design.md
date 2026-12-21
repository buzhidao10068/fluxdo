# Design

Add `NodeLocPreviewService` alongside the existing NodeLoc write services. It captures and validates the logged-in `NodeLocSessionScope`, makes a non-retried JSON POST with `{raw}`, decodes `html`, and checks that the scope is still current.

Add a small preview page that accepts the transport and raw source, requests the preview on entry, and renders successful HTML using `NodeLocPostContent`, `NodeLocImages`, and the transport's site config. The page owns and closes its image loader. Loading/error states stay in the page; back navigation returns to the unchanged composer.

Both composer pages add a localized preview action. A preview request is disabled while submitting/uploading or when logged out. The topic composer passes its existing transport; the reply composer does the same. Session changes during the request are rejected by the service and the page discards the old result.

Scope excludes draft protocol changes, publishing changes, renderer-submodule changes, and physical-device validation.
