### Added

- The factory splits a ticket that is too big for one PR. After the deeper look has settled what it should do, it files up to eight sub-issues of about 300 changed lines each, every one blocked by the one before, and runs them in that order on the approval of the ticket they came from. Cancelling or closing that ticket stops the parts that have not started, and the factory closes it once every part is done. A ticket auto-triage picked is never split without you: the parts are proposed as a question.
