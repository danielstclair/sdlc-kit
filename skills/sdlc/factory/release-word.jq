# In: a user's message. $to: the run it was sent to, or chef. $key: the run asked about.
# Out: "yes" = it says to release $key, "no" = it takes that back, nothing = it says neither.
. as $message
| "(?:release|merge|ship|land)" as $verb
| "(?=\\s*(?:$|[.,;:!\\n)]|(?:and|then|when|once|if|after|as|now|please|too|for|to|into|today|asap|right)\\b))" as $end
| "(?:^|[.,;:!\\n]|\\b(?:and|then|please|just|only|to|good|green|clean|ready|done|pass|passes|ok|okay|yes|now|so|can|also|ahead))\\s*(?:please\\s+)?\($verb)" as $order
| "[A-Z][A-Z0-9]*-[0-9]+" as $ticket
| "(?:(?:the|this|that)\\s+)?(?:pr|pull request|branch|change|run|ticket)" as $noun
| ([match("\\b\($ticket)\\b"; "gi").string | ascii_upcase] | unique) as $named
| ($named | index($key | ascii_upcase) != null) as $names_key
| def says($object): test("\($order)\($object)\($end)"; "i");
  ($to == $key or $names_key or $named == []) as $concerns
| if $concerns | not then empty
  elif test("\\b(?:hold|wait|stop|cancel|abort)\\b"; "i")
    or (test("\\b(?:releas|merg|ship|land)"; "i")
      and test("\\b(?:not|cannot|dont|never|without|before|until|unless|except|myself|undo|revert|avoid|later|tomorrow|might|maybe)\\b|n['’]t\\b|\\bi(?:['’]ll|['’]d| will| would| may| want to)\\b|\\b(?:releas|merg|ship|land)[^.!\\n]*\\?"; "i"))
  then "no"
  elif says("\\s+(?:\($ticket)(?:\\s*,\\s*|\\s*,?\\s+and\\s+))*\($key)(?:(?:\\s*,\\s*|\\s*,?\\s+and\\s+)\($ticket))*")
    or ($to == $key or $named == [$key | ascii_upcase]) and says("(?:\\s+(?:it|this|that|\($noun)))?")
    or ($to == $key or $names_key or $named == []) and says("\\s+(?:them all|all of them|them|all|both|everything)")
    or ($to == "chef" and $names_key and ($named | length) > 1) and says("")
  then "yes"
  else empty end
