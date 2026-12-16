---
name: sdlc-factory
description: "Deprecated alias for factory mode of /sdlc: type /sdlc KEY KEY… instead. Kept for one release."
argument-hint: "[--away] [MAX=n] <KEY | KEY@/repo/path>... | status | retry KEY | cancel KEY | clear | away off"
disable-model-invocation: true
---

# sdlc-factory (alias)

Factory mode now lives in `sdlc`. Print `/sdlc-factory is now /sdlc <KEY> <KEY>… (status, retry, cancel, clear, resume work the same).` No arguments means `resume`. Otherwise the arguments must be one of the exact forms in [`sdlc`'s Dispatch](../sdlc/SKILL.md#dispatch) (a lone `status`, `clear`, `resume` or `away off`, `retry <KEY>`, `cancel <KEY>`, or `--away`, `MAX=n` and ticket items); anything else → print the argument hint and stop. Then Read [`../sdlc/factory.md`](../sdlc/factory.md) and follow it with those arguments.
