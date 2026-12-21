# NodeLoc 个人草稿

NodeLoc 云草稿是账号范围内的任意 JSON 资源。本地自动保存是独立恢复来源；服务端 revision 不参与旧草稿 sequence。

## 跨层契约

### 1. Scope / Trigger

- 发主题编辑器需要读取、创建、更新、恢复、删除账号云草稿，并与本地自动保存并存。
- 请求、页面状态和持久化跨越 API service、编辑页面与 Hive store，任何层都不能把另一账号的草稿展示出来。

### 2. Signatures

```dart
Future<NodeLocDraftList> list({NodeLocSessionScope? scope});
Future<NodeLocDraft> get(String key, {NodeLocSessionScope? scope});
Future<NodeLocDraftSaveReceipt> save(
  String key,
  Map<String, dynamic> data, {
  required String device,
  required int revision,
  bool force = false,
  NodeLocSessionScope? scope,
});
Future<void> delete(String key, {NodeLocSessionScope? scope});
Future<NodeLocDraftSaveReceipt> resolveConflict(
  String key,
  NodeLocDraftConflictChoice choice, {
  NodeLocSessionScope? scope,
});
```

Implementation: `lib/models/nodeloc_draft.dart`, `lib/services/nodeloc/nodeloc_drafts_service.dart`, `lib/services/nodeloc/nodeloc_local_draft_store.dart`.

### 3. Contracts

- API base is `/api/v1`; collection is `GET /drafts`, item operations are `GET/PUT/DELETE /drafts/{encodedKey}`, and resolution is `POST /drafts/{encodedKey}/conflict`.
- PUT body is `{data, device, revision, force}`. First creation uses revision `0`; normal synchronization uses `force: false`; success returns the server revision and update time.
- Conflict body is `{ "use": "held" }` for the held computer version and `{ "use": "current" }` for the current server version. Only an explicit user choice may call this endpoint.
- DELETE success is `204 No Content`.
- Draft data may contain arbitrary nested JSON and unknown fields; persistence and parsing must preserve them. `publish_at`, `conflict`, and other nullable metadata remain nullable.
- Every operation requires a logged-in `NodeLocSessionScope`. Validate that captured scope after each request; pages also clear displayed draft state when identity changes.
- Cloud revision is stored separately from `DraftData.sequence`. Preserve both the existing local draft and the JSON snapshot when network operations fail.
- A new topic draft receives one stable `new_topic:<client-id>` key. Authenticated browser validation confirms that a client-generated 32-character identifier is accepted: first PUT with revision 0 returns HTTP 200 and revision 1; DELETE returns HTTP 204 with an empty body.

### 4. Validation & Error Matrix

| Condition | Required behavior |
|---|---|
| Missing login | Fail before issuing the API request. |
| Invalid or non-object JSON response | Raise a protocol error; retain local recovery data. |
| Successful PUT | Record returned revision; mark synchronized only if the saved snapshot still matches the editor. |
| HTTP 409 with `draft_conflict` | Expose conflict; do not retry and do not set `force: true`. |
| Other network/API failure | Keep editor and local snapshots available; show sync failure. |
| Account scope changes while awaiting | Discard the old result and clear old account page state. |
| DELETE 204 | Treat empty body as success and do not JSON-decode it. |

### 5. Good / Base / Bad Cases

- Good: preserve all JSON fields, save with revision 0, then use the returned revision on the next write.
- Base: local and cloud copies both exist; restore the chosen latest source without conflating their revision/sequence.
- Bad: on 409, silently retry with `force: true`, or replace a local copy before a cloud operation succeeds.

### 6. Tests Required

- Service assertions: routes, encoded path segment, request body, revision receipt, 204, both conflict choice values, and captured account scope after delayed responses.
- Store assertions: arbitrary nested JSON round-trip and account/key isolation.
- Page assertions: cloud list/read/restore/delete, local save survives cloud failure, conflict choices require user action, and newer edits are not marked synced by an older PUT response.
- Record mocked automation, authenticated web observation, and native device verification as separate evidence; one does not imply the others.

### 7. Wrong vs Correct

Wrong: handle a 409 by retrying the old snapshot with `force: true`, or put cloud revision into the old local `sequence` field.

Correct: retain the local snapshot, present both explicit conflict choices, send the matching `use` value only after selection, and update only the cloud revision from the response.
