# create-ticket: Jira mode

The default tracker. `../SKILL.md` holds the flow and gates; this file holds the `acli` and Atlassian MCP commands.

## Create

Convert the markdown description to Atlassian Document Format (ADF) JSON, write it to a `.json` temp file in the scratchpad directory, and pass it with `--description-file`. acli does not render markdown, so build the ADF nodes yourself:

| Markdown | ADF node |
|----------|----------|
| paragraph | `{"type":"paragraph","content":[...text]}` |
| `## Heading` | `{"type":"heading","attrs":{"level":2},"content":[...]}` |
| `- item` | `bulletList` → `listItem` → `paragraph` |
| `1. item` | `orderedList` → `listItem` → `paragraph` |
| `**bold**` / `*italic*` / `` `code` `` | text with `"marks":[{"type":"strong"}]` / `em` / `code` |
| `[text](url)` | text with `"marks":[{"type":"link","attrs":{"href":"url"}}]` |
| fenced code | `{"type":"codeBlock","attrs":{"language":"ts"},"content":[{"type":"text","text":"..."}]}` |

Render each `AC<n> — ...` and `T<n> [...] ...` line as its own paragraph with the ID in `strong`, followed by its bullet list (for ACs). Keep the `[AC<n> · type]` tag and the trailing file path as plain text (file in `code`): `fetch-ticket` echoes these lines verbatim and `deliver` matches the IDs. This keeps each item a separate node, which makes targeted updates possible.

Example:

```json
{
  "type": "doc",
  "version": 1,
  "content": [
    { "type": "heading", "attrs": { "level": 2 }, "content": [{ "type": "text", "text": "Acceptance criteria" }] },
    { "type": "paragraph", "content": [
      { "type": "text", "text": "AC1", "marks": [{ "type": "strong" }] },
      { "type": "text", "text": " — Retries failed order sync up to 3 times" }
    ]},
    { "type": "bulletList", "content": [
      { "type": "listItem", "content": [{ "type": "paragraph", "content": [{ "type": "text", "text": "Given the sync endpoint returns 503" }] }] },
      { "type": "listItem", "content": [{ "type": "paragraph", "content": [{ "type": "text", "text": "When an order sync runs" }] }] },
      { "type": "listItem", "content": [{ "type": "paragraph", "content": [{ "type": "text", "text": "Then it retries 3 times before marking the order failed" }] }] },
      { "type": "listItem", "content": [{ "type": "paragraph", "content": [{ "type": "text", "text": "Verified by: unit — retry count and final status" }] }] }
    ]}
  ]
}
```

Run `python3 -m json.tool <tmpfile>` before calling acli to catch invalid JSON.

```bash
acli jira workitem create \
  --project "<project>" \
  --type "<type>" \
  --summary "<summary>" \
  --label "<labels>" \
  --parent "<parent-key>" \
  --description-file "<tmpfile>" \
  --json
```

Omit `--parent` / `--label` when not set. Read the new key from the JSON output.

acli can't set components or sprint, so set them right after with the Atlassian MCP's `editJiraIssue` tool (its full name depends on how the server is connected; ToolSearch `editJiraIssue`):

```json
{ "components": [{ "name": "<component>" }], "<sprint field id>": <sprint id> }
```

Omit the sprint field when no sprint applies.

For each link, run (outward = the issue the verb applies from, e.g. `NEW blocks PROJ-12` → `--out NEW --in PROJ-12`):

```bash
acli jira workitem link create --out "<outward-key>" --in "<inward-key>" --type "<Blocks|Relates|...>" --yes
```

If unsure of the type name, list valid ones with `acli jira workitem link type`.

## Update: load

`acli jira workitem view <KEY> --fields summary,description,labels --json | jq -r -f ${CLAUDE_PLUGIN_ROOT}/skills/fetch-ticket/adf.jq` (markdown; never write your own ADF flattener). Fetch the raw `--json` (ADF) only when the edit step changes it.

## Update: edit

Find the `heading` node whose text matches the section, then replace the nodes between it and the next `heading`. Leave every other node as fetched. Build new nodes with the **Create** table above.

## Update: write

Pass only the changed fields. `--yes` is required to skip the interactive prompt.

```bash
acli jira workitem edit --key "<KEY>" --yes \
  --summary "<summary>" \
  --description-file "<tmpfile>" \
  --labels "<labels>" \
  --remove-labels "<labels>" \
  --type "<type>"
```

The description file holds the full edited ADF document. Validate it with `python3 -m json.tool` first. To add labels without losing existing ones, pass the existing labels along with the new ones in `--labels`. Then verify the result with `view`.
