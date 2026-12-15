---
name: sdlc-factory
description: "Deprecated alias for factory mode of /sdlc: type /sdlc KEY KEY… instead. Kept for one release."
argument-hint: "[MAX=n] <KEY | KEY@/repo/path>... | status | retry KEY | cancel KEY | clear"
disable-model-invocation: true
---

# sdlc-factory (alias)

Factory mode now lives in `sdlc`. Print `/sdlc-factory is now /sdlc <KEY> <KEY>… (status, retry, cancel, clear, resume work the same).` Then Read [`../sdlc/factory.md`](../sdlc/factory.md) and follow it with `$ARGUMENTS`; no arguments means `resume`.
