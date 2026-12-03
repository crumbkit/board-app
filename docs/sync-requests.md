# Sync: requests

Zone `Requests` carries pending effects and their threads to the phone, and
answers and replies back.

- Every 10 seconds from launch until it quits, whether or not its window is
  open, the Mac app runs `git rev-parse HEAD` in the personal board. When
  HEAD has changed since the last read that worked, it reads the committed
  files under `effects/pending/` and their threads again. Otherwise it reuses
  that read and runs no `board` process. Every commit moves HEAD, including
  the Mac's own answers and replies, because Board commits each write. HEAD
  covers only what is committed: Board reads the board's working tree, so a
  file written there without a commit, such as a reply put in by hand,
  reaches the phone only with the next commit. A read that misses an effect
  whose `git show` failed, or a thread that neither Board call gave, does
  not count as a read that worked, so the next pass reads again; a Board
  without the requests plugin therefore reads on every pass. A missed effect
  keeps its `Request` ([answers](sync-answers.md#a-read-with-a-gap)). The effect's
  own board, when it is not the personal board, does not move the personal
  board's HEAD, so its name, the old version and the blob at the path now
  can go stale until the personal board next commits. Today every effect
  targets the personal board. The Mac shares to iCloud and collects answers
  and replies on every pass. It shares each
  as a `Request` named by the effect id: the effect's bytes and the blob a
  put replaces, as assets, and the board's git remote, the commit time and
  the blob at the path now. It deletes requests no longer pending, and stamps `Shared`,
  named `mac`, with the time. Each record also carries `v`, `"1"`
  ([versions](sync.md#requests)); the phone shows no `Request` and reads no
  `Shared` time whose version it cannot read.
- Each `Request` also holds the thread, as an asset, with every version of
  the request and the owner's replies. The Mac runs
  `board --personal call requests.threads --json` once per read and splits it
  with `ThreadReports.split` into one report per pending effect id, in the
  envelope `requests.thread --effect <id> --json` prints. An effect the
  report lacks, such as one committed after the call, gets its own
  `requests.thread` call. When `requests.threads` fails, every effect does.
  When Board refuses it as a call it lacks, the Mac skips it until
  `~/.local/bin/board` changes. `threadBlob`, the asset's git blob id, tells
  the Mac when to save the record again. A Board without the requests plugin
  shares no thread, and the phone shows the request alone.
- The phone shows a thread once, by its latest version, when that version is
  shared too. Only the latest version can be approved, and the phone signs it
  from the `Request`'s own effect bytes, never from the thread.
- A pending `changes.round` reaches the phone like any other effect. The
  phone reads it as a round (`Round`) when its record is exactly
  `{"round": [...]}` with at least one item and a string `line` in each, and
  shows each line whole on its own screen (`RoundView`), escaped as the
  signed statement shows it. Each card's Details lists the item's other
  signed fields: the board, the record's path, its digest, and for an answer
  the question's path as "Question", read from `question_path`
  (`Round.Item.questionPath`), with the question's digest after the other
  fields under its key `question`. A round Board wrote before it named the
  path shows "Question digest" in its place. A plan approval (`changes.approve`) opens on the
  same screen, with its record and Approve in place of the lines and Sign.
  Any other action that shows a record or text keeps its thread and shows
  the content there. A round whose
  record is not such a list shows that Board.app cannot read its lines, and
  Sign stays off. Signing a round sends the same `Answer` as any approval.
- The phone shows a request only when its effect hashes to the record's
  name, and the old version only when it hashes to the blob the effect names. It writes `Answer`, named `answer-<id>`: approve with the armored
  signature, or refuse with an optional reason.
- A reply is `Reply`, named `reply-<effect id>-<time>`, with the effect id,
  the text and the time, such as `20261030T224454Z`. The Mac puts it with
  `board --personal put /requests/replies/<effect id>/<time> --expect none`, a
  `requests/reply/v1` record that needs no signature and names the effect as
  `sha256:<effect id>`, then deletes it, whether or not Board took it. A
  `Reply` whose `v` the Mac cannot read stays in iCloud unrun. That
  record needs a Board with crumbkit/board#117 or later. A reply approves and
  refuses nothing.
- The Mac hands each answer to `board --personal answer` and deletes it only
  once Board recorded it, refused it for good, or its effect is no longer
  pending. [Answers](sync-answers.md) has the rules.

Not built: push notifications.
