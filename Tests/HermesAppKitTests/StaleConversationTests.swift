#if canImport(Combine)
import Foundation
import XCTest
@testable import HermesAppKit
import HermesKit

/// A reply the list already announced must not be missing from the chat it belongs to.
///
/// Reported 2026-11-16: *"why is it that i get a new msg from u on bot list and notification but it
/// loads on chat much later"*. The two readers disagreed by construction —
///
/// - the **row, the dot and the banner** come from `loadBotPreviews`, which reads every bot's newest
///   message from the host every 25 s (`noteRemoteActivity`), and
/// - the **chat** comes from a resume, which `endlessSession` skipped for up to two minutes after
///   leaving a bot, on the written assumption that "anything said since arrives on the live socket".
///
/// It does not. Every branch of `AppModel.apply(_:)` returns early for a session that is not on
/// screen — correctly, the transcript belongs to one bot — so a reply to another bot was dropped
/// rather than buffered. Opening that bot on the strength of its banner painted the snapshot from
/// before the reply and made no host read at all; the message appeared when something else happened
/// to force a resume (a foreground `.ready`, a reconnect, a send), which is the "much later".
///
/// These tests hold the fix in both directions: the cache yields when the host or the socket says
/// something moved, and it still answers when neither does.
@MainActor
final class StaleConversationTests: XCTestCase {

    private func line(_ text: String, role: TranscriptEntry.Role = .assistant) -> TranscriptEntry {
        TranscriptEntry(id: "entry-\(text)-\(UUID().uuidString)", role: role, text: text)
    }

    /// Bot ids are fresh per test and their endless-session keys are cleared: the pointer lives in
    /// `UserDefaults`, which outlives a test method (see `ConversationCacheTests`).
    private func bot(_ label: String) -> String { "bot-\(label)-\(UUID().uuidString)" }

    private func forget(_ ids: [String]) {
        for id in ids {
            UserDefaults.standard.removeObject(forKey: "hermes.endlessSession.\(id)")
            UserDefaults.standard.removeObject(forKey: "hermes.endlessSessionReset.\(id)")
        }
    }

    /// An open model whose host answers a resume with `entries`.
    ///
    /// `bots` matters: `loadBotPreviews` filters the host's answer to the bots this device knows
    /// about, so a preview for an id the roster has never heard of is dropped and the sweep would
    /// prove nothing.
    private func opened(_ label: String,
                        entries: [TranscriptEntry],
                        bots: [String] = ["assistant"],
                        session: String = "20260101_000002_stale") async -> (AppModel, ScriptedHost) {
        let client = ScriptedHost(session: session, entries: entries)
        client.hostPointer = session
        client.bots = bots.map { Bot(id: $0) }
        let model = AppModel(client: client, hostName: "stale-\(label)-\(UUID().uuidString)")
        await model.start()
        return (model, client)
    }

    /// The host's own timestamp for the message it just wrote: whole seconds since 1970, which is
    /// what the bridge sends and what `AppModel.seconds(_:)` parses.
    private func preview(_ text: String, at stamp: Double = 2_000) -> BotConversationPreview {
        BotConversationPreview(text: text, role: "assistant", timestamp: stamp)
    }

    // MARK: - The reported symptom

    func testAReplyTheListAnnouncedIsInTheChatWhenItIsNextOpened() async {
        let cody = bot("stale-cody"), atlas = bot("stale-atlas")
        defer { forget([cody, atlas]) }
        let (model, client) = await opened("sweep", entries: [line("one")], bots: [cody, atlas])

        await model.endlessSession(for: cody)
        XCTAssertEqual(model.transcript.count, 1, "the conversation opened")
        // Opening a chat marks it read at the device's clock; the host's stamp below is older than
        // now by design (it is the host's own epoch), so the mark has to sit behind it for the dot
        // assertion to mean "a reply arrived", not "1970 came round again".
        model.markRead(cody, at: Date(timeIntervalSince1970: 1_000))

        // Looking at another bot when the reply lands: the socket keeps the *activity* but the
        // transcript branch drops the message, exactly as it does on a real device.
        await model.endlessSession(for: atlas)

        // Meanwhile the host wrote, and the sweep is what notices.
        client.entries = [line("one"), line("the reply")]
        client.previewFeed = BotPreviewFeed(previews: [cody: preview("the reply")], unread: [cody: 1])
        await model.loadBotPreviews(force: true)
        XCTAssertTrue(model.hasUnread(cody), "the list learned about it — that is the banner")

        // Opening that bot inside the two-minute cache window used to paint the reply's absence and
        // ask the host nothing at all.
        await model.endlessSession(for: cody)
        XCTAssertEqual(model.transcript.count, 2,
                       "the row said there was a reply; the chat must open with it")
        XCTAssertEqual(model.transcript.last?.text, "the reply")
        await model.stop()
    }

    func testASessionsOwnEventForcesTheReadEvenWithoutASweep() async {
        // The socket is the faster witness, and it can be the only one: no sweep has run, so
        // `botPreviewTimes` is empty and the host stamp cannot settle anything. What settles it is
        // that a `message.complete` named this session while another one was on screen.
        let codySession = "20260101_000002_cody", atlasSession = "20260101_000003_atlas"
        defer { forget(["cody", "atlas"]) }
        let (model, client) = await opened("socket", entries: [line("one")], bots: ["cody", "atlas"],
                                          session: codySession)
        client.sessionByProfile = ["cody": codySession, "atlas": atlasSession]
        client.hostPointerByProfile = ["cody": codySession, "atlas": atlasSession]

        await model.endlessSession(for: "cody")
        XCTAssertEqual(model.selectedSessionID, codySession)
        await model.endlessSession(for: "atlas")
        XCTAssertEqual(model.selectedSessionID, atlasSession, "another bot is on screen")

        client.entries = [line("one"), line("the reply")]
        client.emit(.messageComplete(session: codySession, text: "the reply"))
        try? await Task.sleep(for: .milliseconds(120))

        XCTAssertEqual(model.transcript.count, 1, "the event belonged to a bot that is not on screen")
        await model.endlessSession(for: "cody")
        XCTAssertEqual(model.transcript.count, 2,
                       "the session that spoke must be re-read, not served from its snapshot")
        await model.stop()
    }

    // MARK: - The other half: an open chat that nothing re-read

    func testAnOpenChatIsRereadWhenTheHostHasWrittenSince() async {
        // The socket carries a turn in progress and nothing else. Another device's turn, an agent
        // posting outside a run and a bot-to-bot transfer all write on the host with no event here,
        // so an idle open conversation used to stay behind while its row moved on.
        let cody = bot("stale-open")
        defer { forget([cody]) }
        let (model, client) = await opened("open", entries: [line("one")], bots: [cody])

        await model.endlessSession(for: cody)
        XCTAssertEqual(model.transcript.count, 1)

        client.entries = [line("one"), line("written elsewhere")]
        client.previewFeed = BotPreviewFeed(previews: [cody: preview("written elsewhere")], unread: [:])
        await model.loadBotPreviews(force: true)

        XCTAssertEqual(model.transcript.count, 2,
                       "the sweep saw a newer host message, so the open chat re-reads it")
        await model.stop()
    }

    /// The report itself: a reply the row announced, in a conversation the open pane is not in.
    ///
    /// The bot's newest message can land in a **different session** than the one the pane holds —
    /// the host opens a new one for the bot (a compaction rotates the Bot Chat's id, a routine run,
    /// another device, a bot-to-bot turn). Both halves of the pane then conspired: reading the id on
    /// screen still *succeeds* (it is a real, older conversation), so `followMovedConversation` was
    /// never tried, and the read stamped that old conversation with the new one's bot-level time, so
    /// the sweep's re-read guard read "nothing newer on the host" from then on. Only switching to
    /// another bot and back — which re-resolves the bot's conversation from scratch — recovered.
    func testAnOpenChatFollowsTheBotsNewestMessageIntoAnotherSession() async {
        let cody = bot("stale-moved")
        defer { forget([cody]) }
        let old = "20260101_000004_stale_old"
        let moved = "20260101_000005_stale_moved"
        let (model, client) = await opened("moved", entries: [line("older reply")], bots: [cody],
                                          session: old)
        // Two conversations for one bot, each answering for its own id.
        client.entriesByRequestedID[old] = [line("older reply")]
        client.entriesByRequestedID[moved] = [line("older reply"), line("the reply that never appeared")]
        // The host names the conversation it answered for, the way a re-minted Bot Chat does.
        client.storedByRequestedID[moved] = moved
        // The roster: the bot's conversation is `moved` now. Neither row carries the Bot Chat name,
        // so "newest" is settled by the message count — the same rule `newestExistingConversation`
        // uses on a real store full of empty sessions.
        client.profileSessions = [SessionSummary(id: moved, title: "", messageCount: 2),
                                  SessionSummary(id: old, title: "", messageCount: 1)]

        await model.endlessSession(for: cody)
        XCTAssertEqual(model.selectedSessionID, old, "the fixture did not open the conversation it meant to")
        XCTAssertEqual(model.transcript.map(\.text), ["older reply"])

        // The reply lands in the bot's *new* conversation. The socket in this app carries nothing
        // this window can place, so the sweep is the only witness — the row and the badge move.
        client.previewFeed = BotPreviewFeed(
            previews: [cody: preview("the reply that never appeared")], unread: [cody: 1])
        await model.loadBotPreviews(force: true)

        XCTAssertEqual(model.selectedSessionID, moved,
                       "the pane stayed on the conversation the bot's reply was not in")
        XCTAssertEqual(model.transcript.map(\.text), ["older reply", "the reply that never appeared"],
                       "the reply the row announced is still missing from the open pane")
        XCTAssertEqual(model.transcriptOwner, cody)

        // And it settles: the pane holds the message the bot-level stamp belongs to, so the next
        // sweep has nothing to follow and nothing to re-read. A follow on every sweep is a resume
        // storm on a 25 s clock.
        let resumes = client.resumed.count
        await model.loadBotPreviews(force: true)
        XCTAssertEqual(client.resumed.count, resumes, "a settled pane was resumed again")
        await model.stop()
    }

    /// The other side of the same rule: a conversation the owner picked by hand is not the bot's
    /// endless chat, and a message written to the endless one must not pull them out of it.
    func testAHandPickedConversationIsNotPulledAwayByANewEndlessMessage() async {
        let cody = bot("stale-picked")
        defer { forget([cody]) }
        let picked = "20260101_000006_stale_picked"
        let endless = "20260101_000007_stale_endless"
        let (model, client) = await opened("picked", entries: [line("older reply")], bots: [cody],
                                          session: picked)
        client.entriesByRequestedID[picked] = [line("older reply")]
        client.entriesByRequestedID[endless] = [line("older reply"), line("the endless reply")]
        client.storedByRequestedID[endless] = endless
        client.profileSessions = [SessionSummary(id: endless, title: "", messageCount: 2),
                                  SessionSummary(id: picked, title: "", messageCount: 1)]

        await model.openSession(picked, for: cody)
        XCTAssertEqual(model.selectedSessionID, picked)

        client.previewFeed = BotPreviewFeed(
            previews: [cody: preview("the endless reply")], unread: [cody: 1])
        await model.loadBotPreviews(force: true)

        XCTAssertEqual(model.selectedSessionID, picked,
                       "a message in the endless chat moved a conversation the owner chose")
        XCTAssertEqual(model.transcript.map(\.text), ["older reply"],
                       "another conversation's rows were drawn over the picked one")
        await model.stop()
    }

    func testTheSameSweepDoesNotReReadTwice() async {
        // The reconcile must settle: once the transcript contains the host's newest message, the next
        // sweep has nothing to do. A storm here would be a resume every 25 s per open conversation.
        let cody = bot("stale-settle")
        defer { forget([cody]) }
        let (model, client) = await opened("settle", entries: [line("one")], bots: [cody])

        await model.endlessSession(for: cody)
        client.previewFeed = BotPreviewFeed(previews: [cody: preview("one")], unread: [:])
        await model.loadBotPreviews(force: true)
        let afterFirst = client.resumed.count

        await model.loadBotPreviews(force: true)
        await model.loadBotPreviews(force: true)
        XCTAssertEqual(client.resumed.count, afterFirst,
                       "an unchanged host stamp must not re-open the conversation again")
        await model.stop()
    }

    func testASnapshotDoesNotClaimWhatItDoesNotContain() async {
        // The trap under the fix: a sweep can land while the conversation is open and be told to stand
        // down (`isStreaming`), leaving the list knowing about a message the transcript does not have.
        // If leaving the bot then recorded *the list's* stamp as the snapshot's, the return visit
        // would look current and serve the snapshot without its reply — the original bug, one layer
        // down. The snapshot records the stamp its own rows were read at.
        let cody = bot("stale-stream-cody"), atlas = bot("stale-stream-atlas")
        defer { forget([cody, atlas]) }
        let (model, client) = await opened("stream", entries: [line("one")], bots: [cody, atlas])

        await model.endlessSession(for: cody)
        let session = model.selectedSessionID
        client.emit(.messageDelta(session: session ?? "", text: "working on it"))
        try? await Task.sleep(for: .milliseconds(120))
        XCTAssertTrue(model.isStreaming, "a turn is in flight, so the sweep must not re-read")

        client.entries = [line("one"), line("the reply")]
        client.previewFeed = BotPreviewFeed(previews: [cody: preview("the reply")], unread: [cody: 1])
        await model.loadBotPreviews(force: true)
        XCTAssertEqual(model.transcript.count, 1, "the live turn owns the pane while it runs")

        await model.endlessSession(for: atlas)
        await model.endlessSession(for: cody)
        XCTAssertEqual(model.transcript.count, 2,
                       "a snapshot is what it contains, not what the list knew when it was taken")
        await model.stop()
    }

    // MARK: - What must not change

    func testNothingNewStillPaintsFromTheCacheBeforeTheOneHonestRead() async {
        // The reason the shortcut exists: returning to a chat you just left must be instant — the
        // snapshot is on screen before the host is asked anything, and the answer merges into it
        // instead of replacing it.
        //
        // What it must *not* promise is that no read happens. Nothing here has reported the host's
        // newest message, and an unknown stamp is not proof of quiet — inferring quiet from it is
        // exactly what hid a reply for the whole freshness window (0.1.612: "a message arrives but
        // the thread does not show it until you switch away and back"), and
        // `ConversationCacheTests.testReturningResumesWhenTheHostsNewestMessageIsUnknown` pins the
        // same inference from the other side. This test used to assert zero resumes, which the
        // `hostIsKnown` rule added with the prefetch sweep cannot satisfy: the two scenarios are
        // indistinguishable from here. So the contract is now "paint first, then exactly one read"
        // — never a blank pane, never a second round trip.
        let cody = bot("stale-quiet-cody"), atlas = bot("stale-quiet-atlas")
        defer { forget([cody, atlas]) }
        let (model, client) = await opened("quiet", entries: [line("one"), line("two")],
                                          bots: [cody, atlas])

        await model.endlessSession(for: cody)
        await model.endlessSession(for: atlas)
        let before = client.resumed.count
        await model.endlessSession(for: cody)
        XCTAssertEqual(model.transcript.count, 2, "the snapshot painted")
        XCTAssertEqual(client.resumed.count, before + 1,
                       "with no host stamp known, the return visit reads the host — once")
        XCTAssertEqual(model.transcript.map(\.text), ["one", "two"],
                       "and the host's answer merges into the painted rows")
        await model.stop()
    }
}
#endif
