# Effect fixtures

Each `<name>.statement` is what Board's `board_model::Effect::approval`
printed for `<name>.effect.json`, at crumbkit/board 492317cd, through a program that
reads the effect on stdin and writes `effect.approval()` to stdout unchanged.
`vector.*` is Board's `vectors/signing/v1` approval pair. `<name>.prior` is
the blob the effect's `prior` names. Regenerate a statement only from Board's
code, never from this repository's.

`round.*` is a `changes.round` effect of one answer and one decision, at
crumbkit/board da7b0be9, the commit whose answer items name their question's
path as `question_path`; rounds were added at 6827bb87. The same program
printed both files: given the shown record `{"round": [...]}`, it wrote the
effect that `Effect::new(...).showing(record)` builds at
`/rounds/<first 16 hex of the record's digest>`, then read that effect back
and wrote `effect.approval()`. A line holds an em dash, curly quotes and an
accented letter, so the test covers text outside ASCII.
