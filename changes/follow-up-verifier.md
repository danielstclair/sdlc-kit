### Added

- `/sdlc pick follow-ups` splits older "Follow-ups from the review of #N" issues: a small ticket for each item worth doing, a comment for the rest, and the old issue is closed.

### Changed

- The medium and low findings a review leaves are judged by a fresh verifier. Only ones worth doing become tickets, one each, labelled `review-follow-up`; minor and wrong ones become one comment on the PR. A PR that came from such a ticket files another only for a serious finding.
