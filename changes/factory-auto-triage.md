### Added

- `/sdlc triage on` in a watched GitHub repo lets the factory pick work by itself: when slots are free it scopes issues you wrote but did not label, and runs the clear ones that fit one small PR. Issues that are unclear, outdated, too big, or touch auth, payments, data migrations, deleting data or CI workflows come back as questions in `/sdlc status`, without a strike. A PR of such a run whose diff touches one of those areas waits for your release even with `/sdlc merge on`. Off by default; `/sdlc triage off` stops it.
