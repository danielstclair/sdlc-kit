### Changed

- One review per diff: `implement`'s self-review now has a Correctness reviewer beside Spec and Standards, all on Opus, and `deliver` reuses it in place of `review standard` when `patch-id.sh check` says the diff is the same and nothing is uncommitted. A changed diff, a branch `implement` never reviewed, or a configured `skills.review` skill is reviewed by `deliver` as before.
