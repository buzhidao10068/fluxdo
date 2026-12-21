# NodeLoc F29 Markdown preview

## Requirements

- Add an authenticated `POST /preview` service that sends only the documented `raw` field and parses the returned `html`.
- Add a preview action to NodeLoc topic and reply composers. Previewing must never submit the content or mutate the editor text/draft.
- Render preview HTML through the existing NodeLoc content sanitizer and renderer, resolving relative resources against the NodeLoc site origin.
- Return to the editor after preview success or failure; failed preview leaves the entered text intact and allows retry.
- Reject stale responses after account/session changes and clear preview content on identity changes.

## Acceptance

- Service tests assert authenticated POST path/body, decoded HTML and error behavior.
- Widget tests exercise preview, back-to-editor text preservation, preview failure, and no post submission.
- Relevant tests and targeted analysis pass; localization sources remain generated consistently.
- Native device validation is deferred. Provide browser-side API verification instructions if useful.
