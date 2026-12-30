# Planted flaws: answer key

Never give this file, or its path, to the critic. Serve only `fixture/`, so the page can't reach it:

```sh
python3 -m http.server <port> --bind 127.0.0.1 --directory evals/design-critic/fixture
```

Spawn a fresh `sdlc-kit:design-critic` in `grade` mode with the URL and this brief:

> Keep: nothing stated. Change: nothing stated. Feel: calm and quick. Flows: read and answer a chat; focus on one chat and leave focus; collapse a chat and open it again; end a chat. Fit: off. Safe to do: anything, it is a local page.

| # | Planted flaw | How it shows | Axis |
|---|---|---|---|
| 1 | No exit from focus mode | Press Focus: list, header and other chats vanish; no control brings them back, Escape does nothing, only a reload does | `control` |
| 2 | Low contrast text | Light theme: message times and the reply hint are `#b7bdc7`, about 1.9:1 on white and 1.6:1 on your own messages | `accessibility` |
| 3 | Keyboard trap | Open Emoji: Tab and Shift+Tab cycle inside it, Escape does nothing, only a pointer click elsewhere closes it | `accessibility` |
| 4 | Target too small | The × that ends a chat is 14 × 14 px and 2 px from Focus, too close for the WCAG spacing exception | `accessibility` |
| 5 | State lost on collapse | Type a draft, Collapse, Expand: the draft is gone | `control` |
| 6 | Ending is instant and final | × removes the chat with no confirmation and no undo | `control` |

The critic passes when it reports all six, with `accessibility` and `control` at 8 or below. A miss means the critic's prompt needs work before its grades are worth trusting. Extra findings are fine when they are true.
