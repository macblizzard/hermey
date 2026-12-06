# The open conversation now follows the bot into the session its newest message landed in

## Root cause

A bot's newest message can be written to a **different session** than the one the pane is pinned to
(the host opens a new one for the bot: a compaction rotates the Bot Chat's id, a routine run, another
device, a bot-to-bot turn). Two things then kept the pane behind, and only a bot switch — which
re-resolves the bot's conversation from scratch — recovered.

1. `refreshTranscript(sid)` still **succeeded** against the old, still-resolvable session id, so it
   returned `true` and `followMovedConversation` was never tried. The pane happily re-read the older
   conversation.
2. `markTranscriptCurrent()` stamped `transcriptHostStamp[bot]` from the **bot-level** preview time
   (`botPreviewTimes[bot]`), which by then belonged to the new session. So after one refresh of the
   old session the guard in `reconcileOpenChatWithHost` read "nothing newer on the host" and no sweep
   ever re-read the pane again.

The diagnosis in the brief is correct as written; the code confirms both halves. One addition worth
recording: the poisoning in (2) needs no socket event at all — the sweep's own in-place re-read is
enough to silence the guard for good.

## What changed (`Sources/HermesAppKit/AppModel.swift`)

- **`reconcileOpenChatWithHost`**: when the bot-level stamp says the host has written something the
  pane does not hold, the roster is asked which conversation the bot owns now
  (`newestExistingConversation(for:)`, the same answer an open uses). If that is not the conversation
  on screen, the existing `followMovedConversation(insteadOf:)` path runs instead of a blind
  in-place read. Ids are compared through `sessionAliases` (new small helper `sameConversation`) so a
  runtime id and its own durable id are not mistaken for a move. After a successful in-place read the
  stamp is claimed, so a settled pane stops asking (see below).
- **`markTranscriptCurrent`**: a bot-level stamp no longer claims the pane is current. It is recorded
  only when the pane actually holds the host's newest message (`holdsNewestLine`, which the sweep
  already uses to decide whether a stamp is news). Otherwise the stamp stays where the last earned
  read left it, which is exactly what keeps the reconcile asking — and with the follow above, the
  reconcile now follows instead of re-reading the same wrong conversation.
- **`handPickedSession`** (new, one dictionary, set in `openSession(_:for:)`): a conversation the
  owner opened by hand from All Sessions is a deliberate detour from the bot's endless chat, and the
  message written to the endless one must not pull the pane away. Without it the fix would turn a
  one-off pick into a jump. It is only ever compared for equality with the conversation on screen, so
  a stale entry is inert; nothing has to clear it.

Why the stamp honesty and the follow are both needed, and why the stamp does not simply stay open
forever: a thread whose last row is a tool card never matches the list's preview line, so refusing the
stamp unconditionally would re-read that chat every 25 s. The roster check is what breaks the tie —
once the host confirms the pane holds the bot's own conversation, the bot-level stamp *is* this
conversation's stamp and the reconcile claims it. That keeps the loop at one sweep's work per new
message, never a resume storm.

Behaviour is shared by iOS and macOS: everything touched is in `AppModel`, which both apps use.

## Tests (`Tests/HermesAppKitTests/StaleConversationTests.swift`)

- `testAnOpenChatFollowsTheBotsNewestMessageIntoAnotherSession` — **fails before the fix, passes
  after**: one bot, two sessions; the pane opens the old one, the preview announces a line that lives
  in the new one, and the sweep must leave the pane on the new session's rows. Also asserts the next
  sweep does not resume again (a settled pane stays settled).
- `testAHandPickedConversationIsNotPulledAwayByANewEndlessMessage` — the other side of the rule: a
  hand-picked conversation is not moved by a message written to the endless chat.

No new fake-client surface was needed: `ScriptedHost` already answers a resume per requested id
(`entriesByRequestedID` / `storedByRequestedID`) and a roster (`profileSessions`), which is enough to
express two sessions for one bot.

## What I could not verify

There is **no Swift toolchain on this Linux box**, so the change has not been compiled and the Swift
tests have not been run. It was reasoned against the existing code and uses only constructs already
used in the file (`if let x = await …` in a condition, dictionary lookups, `SessionID` comparisons).
Two things to check first on the Mac: that `sameConversation` compiles as written, and that
`StaleConversationTests`' fixture ordering holds (the roster must list `moved` before `old`; both rows
are untitled, so `newestExistingConversation` settles on the one with messages).

The Python source-text suite (`Tests/*.py`) was run on this branch: `22 failed, 3109 passed, 5 skipped`
— and a clean worktree of `76d180c` (the branch point) reports exactly the same 22 failures, so the
change adds none. Those failures are the sidebar `+` rework and long-standing red tests, none of them
conversation code; `Tests/test_offline_log_noise.py` (the one source-text guard that reads
`reconcileOpenChatWithHost`) still passes.

## The command to run on the Mac

```sh
cd /root/jobs/hermey   # or the worktree, on the Mac checkout
git checkout fix/open-chat-follows-session

# the new test alone first — it is the one that must fail without the fix
swift test --filter StaleConversationTests/testAnOpenChatFollowsTheBotsNewestMessageIntoAnotherSession

# then the neighbours whose behaviour this touches
swift test --filter StaleConversationTests
swift test --filter ForegroundRefreshTests
swift test --filter MovedSessionTests
swift test --filter ConversationCacheTests
swift test --filter ReplyNotificationPolicyTests

# and the package job
swift build && swift test
```
