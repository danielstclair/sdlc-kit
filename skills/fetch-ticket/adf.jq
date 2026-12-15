# Renders a Jira issue (acli ... --json) as markdown: summary, labels when fetched, then the ADF description.
#   acli jira workitem view KEY --fields summary,description --json | jq -r -f adf.jq
def inline: if .type == "text" then .text elif .type == "hardBreak" then "\n" else ((.content // []) | map(inline) | join("")) end;
def block($d):
  if .type == "heading" then "\n" + ("#" * .attrs.level) + " " + inline
  elif .type == "paragraph" then inline
  elif .type == "codeBlock" then "```\n" + inline + "\n```"
  elif .type == "bulletList" or .type == "orderedList" then .content[] | block($d)
  elif .type == "listItem" then (.content[0] | ("  " * $d) + "- " + inline), (.content[1:][] | block($d + 1))
  elif .content then .content[] | block($d)
  else inline end;
"# " + .fields.summary,
  (.fields.labels // [] | select(length > 0) | "Labels: " + join(", ")),
  (.fields.description // {} | block(0))
