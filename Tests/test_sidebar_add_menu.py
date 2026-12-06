"""The bot list's ＋ lights up under the pointer, every time, and takes every press.

Reported 2026-11-25, twice. The first report — "the + button on desktop doesnt have a mouseover
effect, and sometimes click doesnt take" — was answered with two changes:

* the ＋ was the one control in the row built by hand, and the one with **no hover treatment at
  all**, while the bell beside it gets `hoverFill` from `HermeyIconButton`;
* the title-bar band behind the row was a single full-width `TitlebarDragArea()`, an AppKit `NSView`
  whose `mouseDown` takes the press and runs the window's drag loop. A band drawn *under* a control
  is a band that can eat that control's click.

The click fix held as far as SwiftUI could take it. The hover did not: "the hover on sidebar +
doesnt seem to have fixed" arrived after 0.1.661 shipped. Three faults, each asserted here:

* **the event never arrived.** It was once `.onHoverCompat {...}` on a `Menu`. A `Menu` with
  `.borderlessButton` is an `NSPopUpButton`, and a pop-up button's cell runs its own highlight, so
  the crossings SwiftUI translated on the host around that cell were never delivered;
* **a press landed in only part of the square.** A SwiftUI `Button` resolves its press through its
  label's content shape inside a scroll view that also tracks the pointer: "at some points like the
  center of the button it doesn't register the click" (0.1.709);
* **the change was too small to see.** `control` → `controlHover` on Midnight is `#232323` →
  `#2B2B2B`: a 3% step next to a bell that hovers `clear` → `controlHover`.

So the ＋ is no longer a control SwiftUI hit-tests at all. It is a **drawn** square — `Image` +
frame + hover fill + hairline — with an AppKit `PointerButton` (`PressView`) laid over it as its
last layer. That view returns **itself** from `hitTest` for every point in its own bounds and
`nil` for every point outside them, so the pixels that draw the button are the pixels that answer
it, corners included; its own `NSTrackingArea` and its own `NSMenu` observations are what report
the pointer, in both directions. At rest the square is **flat**: no fill and no hairline. Hover is
what adds them, plus the brighter glyph.

The SwiftUI sources are read as text here because none of this is something a Linux test can call:
there is no Swift toolchain in this checkout, and what a tracking area does is AppKit's.
"""

from __future__ import annotations

import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]

MAC = (ROOT / "Apps" / "HermesMac" / "Sidebar" / "BotSidebarView.swift").read_text(encoding="utf-8")
IOS = (ROOT / "Apps" / "HermesMobile" / "Views" / "BotListScreen.swift").read_text(encoding="utf-8")
CONTROLS = (ROOT / "Sources" / "HermeyUI" / "Controls.swift").read_text(encoding="utf-8")
COMPONENTS = (ROOT / "Sources" / "HermeyUI" / "Components.swift").read_text(encoding="utf-8")
DRAG = (ROOT / "Apps" / "HermesMac" / "Support" / "TitlebarDragArea.swift").read_text(encoding="utf-8")
REPORTER = (ROOT / "Apps" / "HermesMac" / "Support" / "HoverReporter.swift").read_text(encoding="utf-8")
POINTER = (ROOT / "Apps" / "HermesMac" / "Support" / "PointerButton.swift").read_text(encoding="utf-8")

# The band's height, written the same way the row's is: the traffic-light strip, a 30 pt icon row,
# and `barInset` above and below it.
BAND_HEIGHT = "WorkspaceShell.titlebarStrip + 30 + Self.barInset * 2"


def block(source: str, opening: str, closing: str) -> str:
    """The text between one declaration and the next marker, exclusive."""
    assert opening in source, f"{opening!r} is gone"
    tail = source.split(opening, 1)[1]
    assert closing in tail, f"{closing!r} did not follow {opening!r}"
    return tail.split(closing, 1)[0]


class TheHoverComesFromAppKitNotFromTheMenu(unittest.TestCase):
    """A control whose input is AppKit's cannot have its hover swallowed by its own cell."""

    def setUp(self) -> None:
        self.plus = block(MAC, "private var addMenu: some View {", "    /// The top of the list's dissolve")

    def test_the_plus_no_longer_asks_swiftui_for_hover(self) -> None:
        # The exact wiring that shipped in 0.1.661 and did not light the button. `onHoverCompat` is
        # `onHover` on macOS, and a pop-up button's own cell is what the pointer lands in.
        self.assertNotIn(".onHoverCompat", self.plus,
                         "the ＋ went back to SwiftUI's onHover: that is the wiring that did nothing")
        # Nor plain `onHover`: a SwiftUI hover here is the same crossing SwiftUI already missed.
        # (`onHover:` the PointerButton *argument* is not the modifier; the trailing brace is.)
        self.assertNotIn(".onHover {", self.plus,
                         "the ＋ took a SwiftUI hover back; only the AppKit view may report it")

    def test_the_plus_is_watched_by_the_appkit_press_view(self) -> None:
        # The drawn square's last layer is the press view, and it is the one that reports hover:
        # in front of the drawing, not behind it, so it hears every crossing over every pixel.
        self.assertRegex(self.plus, r"\.overlay\(\s*PointerButton\(label: \"Bot list menu\",")
        self.assertIn("onHover: { isAddMenuHovered = $0 }", self.plus,
                      "the press view neither reports nor assigns hover")
        self.assertNotIn("HoverReporter", self.plus,
                         "the ＋ is back on the reporter that a menu cell could starve")

    def test_the_press_view_installs_a_tracking_area_of_its_own(self) -> None:
        self.assertIn("struct PointerButton: NSViewRepresentable", POINTER)
        self.assertIn("NSTrackingArea(", POINTER)
        self.assertIn("addTrackingArea(area)", POINTER)
        # Removed before it is re-installed: tracking areas do not replace each other, and two of
        # them on one view is two `exit`s for every leave.
        self.assertIn("removeTrackingArea(installed)", POINTER)
        # The three options that make it a hover and not a promise: both directions, only while
        # the window is key, and a rect AppKit keeps current through every resize.
        area = block(POINTER, "let area = NSTrackingArea(", ")")
        for option in (".mouseEnteredAndExited", ".activeInKeyWindow", ".inVisibleRect"):
            self.assertIn(option, area, f"the tracking area is missing {option}")

    def test_the_reporter_installs_a_tracking_area_of_its_own(self) -> None:
        self.assertIn("struct HoverReporter: NSViewRepresentable", REPORTER)
        self.assertIn("NSTrackingArea(", REPORTER)
        self.assertIn("addTrackingArea(area)", REPORTER)
        # Removed before it is re-installed: tracking areas do not replace each other, and two of
        # them on one view is two `exit`s for every leave.
        self.assertIn("removeTrackingArea(", REPORTER)
        # The three options that make it a hover and not a promise: both directions, only while
        # the window is key, and a rect AppKit keeps current through every resize.
        for option in (".mouseEnteredAndExited", ".activeInKeyWindow", ".inVisibleRect"):
            self.assertIn(option, REPORTER, f"the tracking area is missing {option}")

    def test_a_crossing_is_not_the_only_way_to_learn_the_truth(self) -> None:
        # A tracking area fires on a *crossing*. Rebuilt under a resting pointer (the sidebar
        # redraws on every bot state change) there is none, so the pointer is read directly.
        self.assertIn("mouseLocationOutsideOfEventStream", REPORTER)
        install = block(REPORTER, "override func updateTrackingAreas() {", "override func mouseEntered")
        self.assertIn("schedulePointerSync()", install,
                      "the area is installed without reading where the pointer already is")
        # The press view has the same hole and the same answer: installed mid-hover, it syncs to
        # the pointer after a runloop turn rather than waiting for a crossing that is not coming.
        press_install = block(POINTER, "override func updateTrackingAreas() {", "override func mouseEntered")
        self.assertIn("syncToPointer()", press_install,
                      "the press view is installed under a resting pointer without reading it")
        self.assertIn("mouseLocationOutsideOfEventStream", POINTER)

    def test_the_reporter_is_never_a_click_target(self) -> None:
        # The measured keep-out above the row exists because an AppKit view under a control eats
        # its press. This one sits under a control by design, so it must refuse every hit.
        self.assertRegex(REPORTER, r"override func hitTest\(_ point: NSPoint\) -> NSView\? \{ nil \}")


class TheHoverIsVisibleAtAGlance(unittest.TestCase):
    """Fill, glyph and hairline all step, so a glance catches it on a dark chrome."""

    def setUp(self) -> None:
        self.plus = block(MAC, "private var addMenu: some View {", "    /// The top of the list's dissolve")
        # The drawn square only — everything before the AppKit view that answers it. The pointer
        # overlay's own `label:`/`tooltip:` text is not part of the appearance.
        self.drawn = block(self.plus, 'Image(systemName: "plus")', "PointerButton(label:")

    def test_the_fill_steps(self) -> None:
        self.assertIn(".fill(isAddMenuHovered ? Tokens.controlHover : Color.clear)", self.drawn)
        self.assertNotIn(".fill(Tokens.surface)", self.drawn,
                         "the ＋ went back to a flat fill: it has no hover state then")

    def test_the_glyph_steps_from_a_dimmed_rest_to_full_ink(self) -> None:
        # A fill step alone is what was reported as no hover. The glyph was `textPrimary` at rest
        # and stayed there, so the brightest thing in the button never moved.
        self.assertIn(".foregroundStyle(isAddMenuHovered ? Tokens.textPrimary : Tokens.textSecondary)",
                      self.drawn)
        self.assertNotIn(".foregroundStyle(Tokens.textPrimary)\n", self.drawn,
                         "the glyph is full ink at rest again: only the fill can change")

    def test_the_hairline_steps(self) -> None:
        self.assertIn(".strokeBorder(isAddMenuHovered ? Tokens.borderStrong : Color.clear, lineWidth: 1)",
                      self.drawn)

    def test_all_three_move_together(self) -> None:
        # One state, three channels: a channel left on a plain token is a channel that stays put.
        self.assertEqual(self.drawn.count("isAddMenuHovered ?"), 3,
                         "the hover must change exactly the fill, the glyph and the border")

    def test_rest_is_flat_so_a_fill_or_a_hairline_cannot_come_back(self) -> None:
        """The rest state is flat on purpose: no fill, no hairline, only a dimmed glyph.

        A resting fill and hairline made the ＋ read as a permanent button in a row where the bell
        beside it is bare until hovered — and they were what the first "no hover effect" report was
        really about: the square already looked lit, so lighting it changed nothing.
        """
        for channel in (".fill(", ".strokeBorder("):
            resting = block(self.drawn, channel, ")")
            self.assertIn(": Color.clear", resting,
                          f"{channel} has a resting colour again: rest must draw nothing")
        # Neither old resting token may return as a fill or a hairline. `controlHover` and
        # `borderStrong` are the *hover* ends and are allowed; these are the rest ends.
        self.assertNotIn(".fill(Tokens.control", self.drawn)
        self.assertNotIn(".fill(Tokens.border", self.drawn)
        self.assertNotIn(": Tokens.control)", self.drawn)
        self.assertNotIn(": Tokens.border,", self.drawn)
        self.assertNotIn(".background(Tokens.", self.drawn,
                         "a flat token fill is back: the square is lit before the pointer arrives")


class TheHoverIsWiredBothWays(unittest.TestCase):
    """Enter and exit both reach SwiftUI, so a fast pass cannot leave it bright."""

    def setUp(self) -> None:
        self.plus = block(MAC, "private var addMenu: some View {", "    /// The top of the list's dissolve")

    def test_enter_reports_true_and_exit_reports_false(self) -> None:
        entered = block(REPORTER, "override func mouseEntered(with event: NSEvent) {", "}")
        exited = block(REPORTER, "override func mouseExited(with event: NSEvent) {", "}")
        self.assertIn("report(true)", entered)
        self.assertIn("report(false)", exited)

    def test_the_reporter_calls_back_in_both_directions(self) -> None:
        # One closure, one bool, passed straight through — never an `if inside { ... }` that drops
        # the way back out.
        report = block(REPORTER, "private func report(_ inside: Bool) {", "private func removeWindowObservers")
        self.assertIn("onChange?(inside)", report)
        self.assertNotIn("if inside", report)

    def test_the_swiftui_side_assigns_straight_through(self) -> None:
        self.assertIn("isAddMenuHovered = $0", self.plus)
        self.assertNotIn("if $0", self.plus)

    def test_a_window_that_stops_being_key_clears_it(self) -> None:
        # `.activeInKeyWindow` stops tracking when the window is not key and sends no `exit`.
        self.assertIn("NSWindow.didResignKeyNotification", REPORTER)
        self.assertIn("NSWindow.didBecomeKeyNotification", REPORTER)


class ThePlusAndTheBellAreTheSameFamily(unittest.TestCase):
    """The neighbouring reference, and the one case no tracking area can see: the menu it opens."""

    def setUp(self) -> None:
        self.plus = block(MAC, "private var addMenu: some View {", "    /// The top of the list's dissolve")
        self.bell = block(MAC, "private var notificationsButton: some View {", "    // MARK: Floor")

    def test_the_bell_brightens_its_fill(self) -> None:
        self.assertIn('HermeyIconButton("bell"', self.bell)
        self.assertIn(".hoverFill(rest: .clear, hover: Tokens.controlHover", CONTROLS)
        self.assertIn(".onHoverCompat { hovering = $0 }", COMPONENTS,
                      "hover is one implementation (`HoverFill`), not a second copy per control")

    def test_an_open_menu_neither_holds_it_bright_nor_leaves_it_dim(self) -> None:
        # A menu runs its own event loop in its own window, so the `false` that would put the fill
        # back can be suspended while it is up. Both ends of the tracking clear it.
        for name in ("didBeginTrackingNotification", "didEndTrackingNotification"):
            self.assertIn(f"NSMenu.{name}", POINTER)
        # Opened: report the exit now, and forget what was reported, so the same pixel entered
        # again after the menu closes is a new report and not a deduped no-op.
        begin = block(POINTER, "NSMenu.didBeginTrackingNotification,", "NSMenu.didEndTrackingNotification")
        self.assertIn("self?.report(false)", begin,
                      "opening the menu left the ＋ bright behind it")
        self.assertIn("self?.reported = nil", begin,
                      "the pointer's next enter on the same pixel would be swallowed as a repeat")
        # Closed: forget the last report and read the pointer, because the exit that the menu's
        # own window owes us is not guaranteed to arrive.
        end = block(POINTER, "NSMenu.didEndTrackingNotification,", "]\n            syncToPointer()")
        self.assertIn("self?.reported = nil", end,
                      "a report cached from before the menu would outlive it")
        self.assertIn("syncToPointer()", end,
                      "closing the menu left the ＋ dark until the pointer crossed again")
        # And a view that appears under a resting pointer starts at rest, not bright.
        self.assertIn(".onAppear { isAddMenuHovered = false }", self.plus,
                      "the ＋ starts bright: hover is the pointer's doing, not the view's memory")


class TheTitleBarBandCannotReachAControl(unittest.TestCase):
    """The band is a title bar everywhere the row is empty — and nothing where a control is."""

    def setUp(self) -> None:
        self.header = block(MAC, "private var header: some View {", "    /// Everything waiting")
        self.band = block(self.header, ".background(alignment: .top) {", ".onPreferenceChange")
        self.verbs = block(self.header, "// The verbs as one measured box.", "Color.clear.preference")

    def test_the_catcher_is_still_a_title_bar(self) -> None:
        # Not deleted: #237 asked for the whole top band to zoom the window on a double-click, and
        # the AppKit view is what makes that exist. It keeps the row's full height.
        self.assertIn("TitlebarDragArea()", self.band)
        self.assertIn(f".frame(height: {BAND_HEIGHT})", self.band)
        self.assertIn("window.performDrag(with: event)", DRAG)

    def test_the_band_stops_at_the_verbs(self) -> None:
        # [the row's empty width][the verbs' width]. The second half is `Color.clear` — not a view
        # that declines the press, but no drag view at all, so there is nothing to lose a race with.
        self.assertIn("Color.clear", self.band,
                      "the band runs under the verbs again: a drag view there eats their clicks")
        # The hole starts at the verbs' leading edge, which is `barInset` in from the band's right
        # edge — sized to the glyphs alone it would still cover the bell's outer 10 pt.
        self.assertIn(".frame(width: verbsWidth + Self.barInset)", self.band,
                      "the hole in the band does not reach the verbs' leading edge")
        drag = self.band.index("TitlebarDragArea()")
        keep_out = self.band.index("Color.clear")
        width = self.band.index(".frame(width: verbsWidth + Self.barInset)")
        self.assertLess(drag, keep_out)
        self.assertLess(keep_out, width)

    def test_no_control_is_drawn_inside_the_catcher(self) -> None:
        # The band is one `HStack(spacing: 0)` of a drag area and a hole. A control inside it would
        # be a control whose press the drag view's `mouseDown` can take first.
        for control in ("notificationsButton", "addMenu", "HermeyIconButton", "PointerButton"):
            self.assertNotIn(control, self.band, f"{control} is inside the title-bar band")

    def test_the_keep_out_is_measured_not_typed(self) -> None:
        # 62 pt of arithmetic would rot the day a third verb lands in the row; the width comes off
        # the verbs' own frame, so the hole follows whatever is in it.
        self.assertIn("Color.clear.preference(key: VerbsWidthKey.self, value: proxy.size.width)",
                      self.header)
        self.assertIn("if abs(width - verbsWidth) > 0.5 { verbsWidth = width }", self.header)
        self.assertNotIn("frame(width: 62)", self.band)

    def test_the_row_is_still_exactly_the_two_verbs(self) -> None:
        # Every child of the measured box had to be reviewed for hover and for dead corners. A new
        # one has to be reviewed too: adding it fails here first.
        inner = self.verbs.split("HStack(spacing: 2) {", 1)[1].split("}", 1)[0]
        children = [line.strip() for line in inner.strip().splitlines() if line.strip()]
        self.assertEqual(children, ["notificationsButton", "addMenu"])


class TheClickBoxIsTheDrawnBox(unittest.TestCase):
    """A press anywhere on the drawn square is the ＋'s — edges and corners included."""

    def setUp(self) -> None:
        self.plus = block(MAC, "private var addMenu: some View {", "    /// The top of the list's dissolve")

    def test_the_pointer_view_covers_the_whole_drawn_square(self) -> None:
        # The drawn square is 24 pt (scaled) with a 7 pt corner; the AppKit view is laid over it
        # *after* the frame, so the box that draws is the box that answers. Not a Circle: a
        # circular target leaves the four corners dead, and a corner is where a hand lands when it
        # is aiming at the glyph.
        frame = self.plus.index(".frame(width: BarIconScale.of(24), height: BarIconScale.of(24))")
        pointer = self.plus.index("PointerButton(label:")
        self.assertLess(frame, pointer,
                        "the press view is attached before the square is framed")
        self.assertRegex(self.plus, r"\.overlay\(\s*PointerButton\(label:")
        self.assertNotIn("contentShape(Circle()", self.plus)
        self.assertIn("RoundedRectangle(cornerRadius: BarIconScale.of(7), style: .continuous)",
                      self.plus)

    def test_the_box_is_declared_to_appkit_not_by_a_content_shape(self) -> None:
        # The label's content shape used to be what SwiftUI hit-tested, and it was the thing that
        # left the centre of the square dead inside the scroll view. The target is an `NSView`
        # whose bounds *are* the box, so there is no SwiftUI shape here to disagree with it — and
        # the tooltip is the view's own `toolTip`, not a SwiftUI `.help()` behind it.
        self.assertIn('label: "Bot list menu"', self.plus)
        self.assertIn("tooltip: \"Add a bot, start a group chat, manage the list\"", self.plus)
        self.assertNotIn(".contentShape(", self.plus,
                         "a SwiftUI content shape is back; the AppKit bounds are the target")
        self.assertNotIn(".help(", self.plus,
                         "the tooltip went back to SwiftUI, behind the view that answers the pointer")

    def test_the_hit_test_never_claims_a_point_outside_the_box(self) -> None:
        # `hitTest` returning `self` for everything would make the ＋ a black hole over its
        # neighbours in the row: a press on the bell's edge, or on the title bar behind it, would
        # open the menu. Exactly one of its own bounds is claimed, and nothing outside them.
        body = block(POINTER, "override func hitTest(_ point: NSPoint) -> NSView? {",
                     "/// A click on the sidebar's header")
        returns = [line.strip() for line in body.splitlines() if line.strip().startswith("return ")]
        self.assertEqual(returns,
                         ["return bounds.contains(convert(point, from: superview)) ? self : nil"],
                         "the hit test returns without bounding itself to the view's own box")
        # AppKit hands `hitTest` a point in the superview's space; comparing the two spaces
        # directly is the bug this guards: it would claim a shifted square.
        self.assertIn("guard let superview else { return self }", body)
        self.assertIn("convert(point, from: superview)", body)
        # No padded or offset rect: the target is the drawn box, not a rounded guess around it.
        for inflation in ("NSInsetRect", "NSOutsetRect", "insetBy(", "offsetBy("):
            self.assertNotIn(inflation, body, "the hit box is no longer exactly the view's bounds")

    def test_the_bell_is_the_same_box(self) -> None:
        # The reference: 30 pt frame, hover fill, then a rectangular content shape — in that order.
        icon = CONTROLS.split("public struct HermeyIconButton", 1)[1]
        body = block(icon, "public var body: some View {", "/// An inline text action")
        frame = body.index(".frame(width: side, height: side)")
        hover = body.index(".hoverFill(rest: .clear, hover: Tokens.controlHover")
        shape = body.index(".contentShape(Rectangle())")
        self.assertLess(frame, hover)
        self.assertLess(hover, shape)


class EveryControlInTheRowHovers(unittest.TestCase):
    """The row has no hover-blind control left in it."""

    def setUp(self) -> None:
        self.bell = block(MAC, "private var notificationsButton: some View {", "    // MARK: Floor")
        self.plus = block(MAC, "private var addMenu: some View {", "    /// The top of the list's dissolve")

    def test_both_verbs_have_a_hover(self) -> None:
        # The bell's hover is the shared glyph button's; the ＋'s is the AppKit press view's.
        # Nothing in this row is allowed to have neither.
        self.assertIn('HermeyIconButton("bell"', self.bell)
        self.assertIn('PointerButton(label: "Bot list menu"', self.plus)
        self.assertIn("onHover: { isAddMenuHovered = $0 }", self.plus,
                      "the press view is attached with no hover callback")
        self.assertNotIn("HermeyIconButton(", self.plus)

    def test_the_hover_is_on_the_control_and_covers_the_click_box(self) -> None:
        # On the framed square rather than inside a label, so the brightened box and the clickable
        # box are the same 24 pt square — and in **front** of the drawing, because this AppKit view
        # is what takes the press: behind it, the pointer would cross a view it cannot reach.
        frame = self.plus.index(".frame(width: BarIconScale.of(24), height: BarIconScale.of(24))")
        pointer = self.plus.index("PointerButton(label:")
        self.assertLess(frame, pointer)
        self.assertNotRegex(self.plus, r"\.background\(\s*PointerButton")
        self.assertIn("onHover: { isAddMenuHovered = $0 }", self.plus)
        self.assertIn("onPress: { presentAddMenu() }", self.plus,
                      "the press view is attached with no press: it would answer and do nothing")


class ThePhoneIsUntouched(unittest.TestCase):
    """The Mac panel's own view; nothing here is shared with the phone's list."""

    def test_the_phone_has_none_of_this(self) -> None:
        for identifier in ("isAddMenuHovered", "VerbsWidthKey", "didBeginTrackingNotification",
                           "HoverReporter", "NSTrackingArea", "PointerButton"):
            self.assertNotIn(identifier, IOS, f"{identifier} leaked into the phone's list")

    def test_the_phones_plus_keeps_its_toolbar_behaviour(self) -> None:
        # A toolbar menu on iOS: the bar draws the chrome and the system gives the press feedback.
        add = block(IOS, 'Image(systemName: "plus")', ".accessibilityIdentifier(\"botList.add\")")
        self.assertIn(".frame(width: 36, height: 36)", add)
        self.assertIn(".buttonStyle(.plain)", add)
        self.assertNotIn("onHover", add, "there is no pointer on the phone")


if __name__ == "__main__":
    unittest.main()

class TheHoverCannotBeStarved(unittest.TestCase):
    """The menu cell in front must not be able to hide the pointer from us.

    The first fix used a tracking area on our own NSView, which still depends on crossings
    AppKit chooses to send *to that view*. A borderless NSPopUpButton reports no mouseover
    after it shipped, so the sample now comes from the window's own event stream as well —
    the belt to the area's braces. Both must exist: the area keeps it cheap, the monitor
    makes it true.
    """

    def reporter(self):
        return REPORTER

    def test_the_pointer_is_sampled_from_the_windows_own_stream(self):
        src = self.reporter()
        self.assertIn("addLocalMonitorForEvents", src,
                      "the hover fell back to tracking areas alone: a menu cell can starve those")
        self.assertIn(".mouseMoved", src, "the monitor does not watch pointer moves")
        self.assertIn("mouseLocationOutsideOfEventStream", src,
                      "the monitor does not read the pointer's real position")

    def test_the_monitor_is_removed_with_the_view(self):
        src = self.reporter()
        self.assertIn("removeMonitor", src, "a local monitor outlives the view that installed it")
        self.assertGreaterEqual(src.count("removeMonitor"), 2,
                                "the monitor is only released on one path")

    def test_the_sample_is_deduped(self):
        src = self.reporter()
        self.assertIn("guard reported != inside", src,
                      "every pointer move would write state, and the sidebar repaints constantly")


class TheComposerStillOffersBothDoors(unittest.TestCase):
    """Mohammad asked for the two-entry attach menu back after the single panel shipped.

    One panel could not reach the Photos library, and the library is where his pictures are.
    """

    def test_the_menu_has_a_photos_entry_and_a_files_entry(self):
        menu = (ROOT / "Apps" / "HermesMac" / "Conversation" / "MacAttachmentMenu.swift")
        self.assertTrue(menu.exists(), "the two-entry attach menu is gone again")
        src = menu.read_text(encoding="utf-8")
        self.assertIn("Photos", src)
        self.assertIn("Files", src)

    def test_the_single_panel_is_gone(self):
        picker = ROOT / "Apps" / "HermesMac" / "Conversation" / "MacComposerPicker.swift"
        self.assertFalse(picker.exists(), "the single-panel picker is back; the menu is what he asked for")
