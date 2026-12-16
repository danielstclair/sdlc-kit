# Renders a Jira issue (acli ... --json) as markdown: summary, labels when fetched, the ADF description,
# then comments and issue links when fetched.
#   acli jira workitem view KEY --fields summary,description,labels,comment,issuelinks --json | jq -r -f adf.jq
def link: first((.marks // [])[] | select(.type == "link") | .attrs.href) // null;
def inline:
  if .type == "text" then (link as $h | if $h then "[" + .text + "](" + $h + ")" else .text end)
  elif .type == "hardBreak" then "\n"
  elif .type == "inlineCard" then .attrs.url
  elif .type == "mention" then (.attrs.text // "@someone")
  else ((.content // []) | map(inline) | join("")) end;
def cell: (.content // []) | map(inline) | join(" ") | gsub("\n"; " ");
def block($d):
  def item($m): (.content[0] | ("  " * $d) + $m + " " + inline), (.content[1:][] | block($d + 1));
  if .type == "heading" then "\n" + ("#" * .attrs.level) + " " + inline
  elif .type == "paragraph" then inline
  elif .type == "codeBlock" then "```\n" + inline + "\n```"
  elif .type == "bulletList" then .content[] | item("-")
  elif .type == "orderedList" then .content | to_entries[] | . as $e | $e.value | item("\($e.key + 1).")
  elif .type == "table" then .content | to_entries[]
    | (.value.content | map(cell)) as $cells
    | "| " + ($cells | join(" | ")) + " |",
      (if .key == 0 then "|" + ($cells | map("---") | join("|")) + "|" else empty end)
  elif .content then .content[] | block($d)
  else inline end;
"# " + .fields.summary,
  (.fields.labels // [] | select(length > 0) | "Labels: " + join(", ")),
  (.fields.description // {} | block(0)),
  (.fields.comment.comments // [] | select(length > 0)
    | "\n## Comments",
      (.[] | "\n**\(.author.displayName // "unknown")** (\(.created // "" | .[0:10])):", (.body // {} | block(0)))),
  (.fields.issuelinks // [] | select(length > 0)
    | "\n## Links",
      (.[] | if .outwardIssue then "- \(.type.outward) \(.outwardIssue.key): \(.outwardIssue.fields.summary // "")"
             else "- \(.type.inward) \(.inwardIssue.key): \(.inwardIssue.fields.summary // "")" end))
