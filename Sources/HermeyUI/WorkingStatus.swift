import HermesKit
import SwiftUI

/// The line that stands in for the answer before the first token arrives.
///
/// "Hermey is working…" is true and says nothing; so does a rotation of moods. The words here are
/// earned from what the bot is doing — `BotStateWord`'s vocabulary, the same table the roster badge,
/// the pet's balloon and the Live Activity read — so the row cannot say "Working" while the face says
/// reading, and a slow tool cannot make it look like decoration either.
public struct WorkingStatus: View {
    /// Whose work this is. With a bot the row wears that bot's face, turning in place of the wheel —
    /// a wheel says something is happening, a face says *which bot* is happening. A caller with no
    /// bot (a room, a host with no bots yet) still gets the wheel.
    public var bot: String?
    /// What that bot is doing, as `AppModel.activity(forBot:)` reports it. Defaulted to `working`
    /// because that is what this row exists to say.
    public var activity: BotAvatarActivity
    /// The bot's stored face, so the row and the roster cannot disagree about which body it wears.
    public var color: String?

    /// One line of the phrase, in points.
    ///
    /// SwiftUI lays a line out at ~1.2 × its point size, and the phrase is drawn at
    /// `TypeScale.font(Tokens.textMD)` — so this is *that* font's line height at the user's current
    /// text step. The face is sized in this unit, so ⌘+ / ⌘- keeps the pair proportional.
    public static var lineHeight: CGFloat { TypeScale.pointSize(Tokens.textMD) * 1.2 }

    /// How tall the face stands against that line: 1.44 × the line height.
    ///
    /// A kaomoji is about one line tall but reads as *more* — its brackets and arms sit above the cap
    /// and below the baseline — so a face matched to the line looked small beside it. 1.2 was the
    /// first answer; the owner asked for 20 % more on 2026-12-06, which is this number (1.2 × 1.2).
    /// Stated as a ratio, never a point size, so the pair keeps its proportion across text steps.
    public static let avatarToLineRatio: CGFloat = 1.44

    /// The face on this line, in points — derived, never a literal.
    public static var avatarSide: CGFloat { lineHeight * avatarToLineRatio }

    /// The gap between the face and the phrase, in points.
    ///
    /// Named because both shells draw this row (the Mac's streaming bubble and the phone's), so one
    /// number keeps them from drifting apart. 8 pt at 13 pt read as two objects rather than as a pair.
    public static let avatarGap: CGFloat = 6

    /// One sentence, earned from what the bot is doing — never a rotation of moods.
    ///
    /// This row used to cycle eight kaomoji phrases every 3.2 seconds ("untangling…", "pondering…").
    /// That is decoration standing where a status belongs: the words should say what the work is. The
    /// vocabulary is `BotStateWord`'s, so the row, the roster badge, the pet's balloon and the Live
    /// Activity cannot drift apart; the trailing ellipsis is added here, because this row is only
    /// drawn while something is in flight.
    static func phrase(for activity: BotAvatarActivity) -> String {
        let word = BotStateWord(rawValue: activity.rawValue)?.label ?? "Working"
        switch activity {
        case .idle, .waiting, .blocked, .done: return word
        default: return word + "\u{2026}"
        }
    }

    public init(bot: String? = nil,
                activity: BotAvatarActivity = .working,
                color: String? = nil) {
        self.bot = bot
        self.activity = activity
        self.color = color
    }

    public var body: some View {
        // First baseline, not centre: the face is taller than the 13 pt phrase beside it, so a
        // centring stack lets the taller of the two decide where the row sits. On the baseline the
        // words sit where every other line sits and the face hangs off them — which is also why the
        // face's size below is one named constant rather than a number at the call site: +15 % of
        // the old 16 pt is a decision about this line, and it is stated where it is read.
        // Centred on the *line*, not on its baseline.
        //
        // `.firstTextBaseline` was the earlier rule and it is why the face read as a superscript: a
        // face is not text, so SwiftUI falls back to the view's **bottom edge** as its first
        // baseline — pinning the avatar's bottom to the words' baseline and lifting its centre level
        // with the top of the glyphs (owner's screenshot, 2026-12-06). The phrase is one line by
        // contract (`.lineLimit(1)` below), so the container's centre is that line's centre.
        HStack(alignment: .center, spacing: Self.avatarGap) {
            if let bot {
                BotAvatarView(identity: bot,
                              color: color,
                              activity: activity,
                              size: Self.avatarSide,
                              // This row is only drawn while a turn is in flight, and the face is
                              // the whole status indicator — so it moves even at this size, past the
                              // house floor that keeps list-sized faces cheap.
                              animates: true,
                              animatingFrom: 0)
            } else {
                SpinningRing(color: Tokens.accent, size: 11, lineWidth: 1.5)
            }


            Text(WorkingStatus.phrase(for: activity))
                .font(TypeScale.font(Tokens.textMD))
                .foregroundStyle(Tokens.textMuted)
                .lineLimit(1)
                .contentTransition(.opacity)

        }
        .padding(.vertical, 2)
        .accessibilityLabel("Hermey is \(WorkingStatus.phrase(for: activity))")
    }
}
