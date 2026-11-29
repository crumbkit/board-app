# Threads fixture

`threads.json` is what `board call requests.threads --json` printed, with
Board 0.1.9, in a scratch board that `make-board.py` filled. `thread.json` is
what `board call requests.thread --effect <id> --json` printed in the same
board for version 3's id, so the tests can compare one call with the other.

The board holds two requests:

- `/tasks/write-the-release-notes.md`, with version 1 answered with a
  refusal and a reason, versions 2 and 3 pending, and a reply to versions 1
  and 2. Versions 2 and 3 are the effects in `../thread/`.
- `/tasks/tag-the-release.md`, with one pending version, whose effect is
  `tag.effect.json`.

`make-board.py` differs from `../thread/make-board.py` in two ways: it adds
the second request, and it names each reply's effect as `sha256:<id>`, as the
`requests/reply/v1` schema now requires.

To regenerate: `git init`, `board init`, run `python3 make-board.py .`,
`board plugin enable requests`, commit, and run both calls again.
