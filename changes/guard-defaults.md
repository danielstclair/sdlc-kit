### Changed

- The `asks` and `review` guards are on by default: in every session a PR merge is denied while a recorded ask is unmet, or, into the default or a protected branch, without a review of the current change. `/sdlc-kit:guards off asks review` switches them off; a guard you had already switched off stays off.
