# Smell baseline

Fowler code smells (_Refactoring_, ch. 3), checked on the diff even when the repo documents nothing. Each is a judgement call ("possible Feature Envy"), always `low` severity. A documented repo standard that endorses the pattern suppresses the smell.

Each reads *what it is* → *how to fix*:

- **Mysterious Name**: a function, variable or type whose name hides what it does or holds. → rename it; when no honest name comes, the design is murky.
- **Duplicated Code**: the same logic shape in more than one hunk or file of the change. → extract the shared shape and call it from both.
- **Feature Envy**: a method that reaches into another object's data more than its own. → move it onto the data it envies.
- **Data Clumps**: the same few fields or params travelling together. → bundle them into one type.
- **Primitive Obsession**: a primitive or string standing in for a domain concept. → give the concept its own small type.
- **Repeated Switches**: the same `switch` or `if` cascade on the same type in several places. → one map or polymorphism both sites share.
- **Shotgun Surgery**: one logical change forcing scattered edits across many files. → gather what changes together into one module.
- **Divergent Change**: one module edited for several unrelated reasons. → split it so each changes for one reason.
- **Speculative Generality**: abstractions, parameters or hooks for needs the spec lacks. → inline back until a real need shows.
- **Message Chains**: long `a.b().c().d()` navigation the caller depends on. → hide the walk behind one method on the first object.
- **Middle Man**: a class or function that mostly delegates onward. → call the real target directly.
- **Refused Bequest**: a subclass that overrides or ignores most of what it inherits. → composition over inheritance.
