# Implementation and validation

1. Implement and unit-test the authenticated preview service.
2. Implement the reusable NodeLoc preview page using the existing sanitizer/renderer and test loaded/error/back states.
3. Add preview actions to topic and reply composers and cover no-submit and text-preservation behavior.
4. Add localized labels and update F29 status in the replacement task list.
5. Run focused service/page tests, targeted `flutter analyze`, and `just l10n-check` (generate first if needed).

Native device testing is deferred. Browser validation is limited to the documented `/preview` API and must not submit a post.
