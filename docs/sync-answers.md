# Sync: answers

How the Mac hands the phone's answer to a request to Board, and when it
deletes the answer. [Requests](sync-requests.md) has the other records in
zone `Requests`.

## The record

The phone writes `Answer`, named `answer-<effect id>`, with the effect id
in `effect`, `approve` or `refuse` in `answer`, and `"1"` in `v`
([versions](sync.md#requests)). An approval carries the
armored SSH signature in `signature`; a refusal may carry `reason`.
`RequestAnswer` (Sources/Requests/RequestAnswer.swift) holds it as
`approve(signature:)` or `refuse(reason:)`. A signature that is empty or
only whitespace cannot be built, so the phone never sends an approval
without one.

On each pass the Mac parses every `Answer` with
`RequestAnswer(name:fields:)`, which returns an answer or throws
`RequestAnswer.Unreadable` with the record's name, the reason and whether to
hold or delete it. It checks in this order:

1. A record whose `v` this build cannot read is held.
2. A record whose name is not `answer-` and its effect id is deleted, since
   no build can deliver it. The Mac logs its name and the reason.
3. A record whose word is neither `approve` nor `refuse`, or that approves
   with no signature, is held.

The version check runs first, so the Mac never deletes a record from a newer
build on the strength of how this build reads its name.

## Held records

The Mac neither runs Board for a held record nor deletes it, and logs its
name and the reason once per launch. It stays in iCloud until a Mac build
that can read it delivers it or deletes it, so the owner updates the Mac and
does not answer again. While it stays, the phone keeps its request hidden,
because `SentAnswers` hides a request while its `answer-<id>` record exists.
A held approval can approve only its one effect, whose statement bytes bind
the signature.

## Delivery

`AnswerDelivery.pass` (Sources/Requests/AnswerDelivery.swift) reports each
held record and leaves it, deletes each record marked for delete, then for
each answer calls `AnswerDelivery.step` and
deletes what the step names only after it returns. `step` decides each
answer from where its effect stands in this pass's read:

- Pending: the Mac runs `board --personal answer <id> approve --signature -
  --json`, with the signature on stdin, or `refuse --reason=… --json`.
- Held: the read missed the effect (see below). The Mac neither runs Board
  nor deletes the answer.
- Not pending: a read with no gap for it did not list it. The Mac deletes
  the answer without running Board.

`AnswerDelivery.classify` classes Board's result:

| Result | Class | The Mac deletes |
| --- | --- | --- |
| exit 0 | recorded | the request, then the answer once that delete worked |
| `board::settings::not_found`, `board::settings::unsigned`, `board::cli::usage`, `board::json::too_large` | final | the answer alone; the phone shows the request again |
| anything else: a timeout, `board::put::locked`, output that is not a `board/failure/v1`, an unlisted code | transient | nothing; the next pass tries again |

The phone hides a request it answered (`SentAnswers`, in
Sources/Requests/RequestAnswer.swift) until a read of the zone that started
after the answer was saved holds no `answer-<id>` record. The request then
shows again if its `Request` record is still there, as it is after a final
refusal or after the Mac deleted an answer whose name and effect disagree.

The Mac logs a final refusal with its code. It logs a transient failure
when it starts and when its code changes, not on every pass
(`TransientLog`). It does not tell the phone why Board refused an
approval, and it does not back off from an answer that stays transient.

## A read with a gap

When `git show` fails for a file under `effects/pending/`, the read records
the effect id from the file's name (`BoardRead.miss(effect:)`). That read
does not stand for the full list. `BoardRead.merged(with:)` carries each
missed id's request from the last read that worked into this pass. A
missed id that no earlier read had is held for the pass: `share` keeps its
`Request` record and its answer is neither delivered nor deleted. The next
read that includes the effect delivers the answer. A file that `git show`
reads but `Effect` cannot parse, or whose name is not its effect's id, is
missed the same way under the id its name claims (`BoardRead.check`), so
its answer is held until the file is fixed or leaves `effects/pending/`.

## Known limit: an unsigned refusal

Board refuses with `board::settings::unsigned` both when the signature is
wrong and when the Mac cannot check signatures, because the settings name
no allowed signers file or the verifier fails. The Mac cannot tell the two
apart, so it treats both as final. A setup problem on the Mac therefore
deletes a valid signed approval, and the owner must approve again on the
phone once the setup is fixed.

## Crash points

- The Mac quits after reading the answer and before Board runs: the answer
  is still in iCloud, and the next launch delivers it.
- The Mac quits, or CloudKit refuses the delete, after Board commits: the
  answer is still in iCloud, but its effect has left `effects/pending/`, so
  the next pass deletes it without running Board.
- `board answer` times out after it committed: the next pass finds the
  effect no longer pending, or Board refuses the retry with
  `board::settings::not_found`, a final code.

- The Mac quits after it classed a record as held: nothing was written, and
  the next launch classes it again and logs it once more.
- A newer phone writes a version this Mac cannot read: the record stays
  held, and the phone keeps the request hidden until a Mac that reads it
  delivers or deletes it.

No answer is deleted before Board recorded it, refused it with a final
code, or its effect left `effects/pending/` in a read with no gap for it,
except a record whose version this build reads and whose name and effect
disagree. No answer whose version this build cannot read is deleted or
delivered.
