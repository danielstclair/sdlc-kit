# Cases to try

Walk the changed behavior through each case that can happen to it, in the code. Report only what breaks.

- **Two of the same:** two items, columns, matches or clicks where the code expects one. Which one wins, and is it the right one?
- **A different order:** steps, events or answers arriving in another order than the author had in mind.
- **None:** an empty list, no match, nothing selected, a missing value.
- **Already finished:** something done, closed or deleted is acted on again. It must not reopen, move or run twice.
- **Half-typed text:** the screen closes, reloads or switches while the user is typing. Nothing typed is lost without a word.
