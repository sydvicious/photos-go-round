// The preview: which face it shows, and at what size.
// `Plans/PGR Widgets - iOS.md`, *How the preview is drawn*.
//
// **A small slideshow.** Syd, 2026-10-09: its picture changes by itself every
// few seconds, and on a tap. Whoever draws it calls `advance` for each change;
// this decides what is shown after it.
//
// **Three faces without a photograph**, on iOS and iPadOS: the plain icon with
// nothing chosen, "Scanning…" while the first picture is fetched, and "No
// Photos found" when sources are chosen and no picture is to be had.
//
// **When Photos does not answer, what is showing stays, with "Scanning…" over
// it**, and Photos is asked again after a wait that doubles up to a minute.
// Syd, 2026-10-11. `RequestBackoff`.

import CoreGraphics
import Foundation
import OSLog
import Observation
import PhotosGoRoundAgentAPI
import PhotosGoRoundWidgetFace
import TinyCache

/// Where the preview's pictures come from.
public protocol PreviewPictures: Sendable {
    /// The next picture from `sources`, no bigger than `box` in pixels, as a
    /// file; nil when there is none to be had. May block.
    func next(from sources: [SourceSpec], fitting box: CGSize) async throws -> URL?

    /// The picture given last time for these sources at this size, if it is
    /// still kept. Nothing is asked of the sources, so it is there at once.
    func last(for sources: [SourceSpec], fitting box: CGSize) -> URL?

    /// The first picture of the first source that has one. The sources are
    /// not counted and nothing is weighed, so it is the quickest picture
    /// there is to fetch. Nil when none has a picture. May block.
    func first(from sources: [SourceSpec], fitting box: CGSize) async throws -> URL?

    /// The same pictures, made for `framing`. `Plans/Widget Settings.md`.
    func framed(_ framing: Framing) -> any PreviewPictures

    /// The picture `shown` drawn again for `box`: the same photograph, at
    /// another size or framed another way. Nil when it cannot be. May block.
    func again(_ shown: URL, for sources: [SourceSpec], fitting box: CGSize) async throws -> URL?
}

extension PreviewPictures {
    public func last(for sources: [SourceSpec], fitting box: CGSize) -> URL? { nil }

    public func first(from sources: [SourceSpec], fitting box: CGSize) async throws -> URL? { nil }

    /// Pictures that are the same however they are framed, as a test's are.
    public func framed(_ framing: Framing) -> any PreviewPictures { self }

    public func again(_ shown: URL, for sources: [SourceSpec], fitting box: CGSize) async throws -> URL? { nil }
}

@MainActor
@Observable
public final class PreviewModel {
    public private(set) var content: WidgetFace.Content = .nothingChosen
    /// The size being previewed. Setting it is the person choosing: from then
    /// on it is theirs, and `settle` leaves it alone.
    public var family: WidgetFamily {
        get { showing }
        set {
            showSize(newValue)
            personChose = true
        }
    }

    /// The size after the one showing, as the bar has them, chosen as the bar
    /// chooses it. A swipe's: Syd, 2026-10-31, "have swiping left and right
    /// on the preview change the size displayed to the next or previous
    /// size". The last size has none after it, and stays.
    public func showNextSize() {
        guard let index = families.firstIndex(of: family), index + 1 < families.count else { return }
        family = families[index + 1]
    }

    /// The size before the one showing; the first has none, and stays.
    public func showPreviousSize() {
        guard let index = families.firstIndex(of: family), index > 0 else { return }
        family = families[index - 1]
    }

    /// Shows another size. **The photograph showing is drawn again at it**, as
    /// for another framing, and what was being fetched for the old size is
    /// let go. Syd, 2026-10-28: "what i want is for the current picture to
    /// show the new setting and all pictures in flight to be discarded".
    private func showSize(_ family: WidgetFamily) {
        guard family != showing else { return }
        showing = family
        drawAgainOrStartOver()
    }

    /// Draws the photograph showing again at the next fetch; with none
    /// showing, starts the preview over. A fetch under way is given up on.
    private func drawAgainOrStartOver() {
        guard !sources.isEmpty else { return }
        givingUp = isFetching
        backoff.answered()
        nothingFound.answered()
        switch content {
        case .picture(let shown), .scanningOver(let shown):
            redrawing = shown
        default:
            started = false
            content = .scanning
        }
    }
    /// The sizes this device's Home Screen offers, and any other a widget
    /// here has been handed.
    public var families: [WidgetFamily] {
        let listed = WidgetSizes.families(on: device)
        return WidgetFamily.allCases.filter { listed.contains($0) || homeScreen[$0] != nil }
    }

    private let pictures: any PreviewPictures
    /// How the pictures sit in the widget, as the app is set.
    /// `Plans/Widget Settings.md`.
    public private(set) var framing: Framing = .fit
    /// Which kind of device the widgets are on.
    public let device: WidgetDevice
    private var screen: CGSize?
    private var scale: CGFloat
    private var sources: [SourceSpec] = []
    /// Whether a picture is being fetched now, and whether another change was
    /// asked for meanwhile.
    private var isFetching = false
    private var askedMeanwhile = false
    /// Which fetch's answer counts: each run of fetches takes the next
    /// number, and one given up on answers nobody.
    private var fetchNumber = 0
    /// Whether the fetch under way is for a size or framing no longer
    /// showing, and is to be given up on rather than waited for.
    private var givingUp = false
    /// Whether these sources have had their quick first picture.
    private var started = false
    /// The wait before Photos is asked again, when it has not answered.
    private var backoff = RequestBackoff(longest: RequestBackoff.longestForThePreview)
    /// The wait before looking again, when nothing was found.
    ///
    /// **Nothing found is looked for again less and less often**: five
    /// seconds, twice as long each time after, and a minute at most. A
    /// source whose only picture no widget could show was asked for every
    /// five seconds while the app was open, on an iPad, 2026-10-16. It does
    /// not stop: nothing found may be pictures still coming down from
    /// iCloud. Syd, the same day: "1".
    private var nothingFound = RequestBackoff(longest: RequestBackoff.longestForThePreview)
    private let now: @Sendable () -> Date
    private var showing: WidgetFamily
    /// Whether the person has picked a size for themselves.
    private var personChose = false
    /// The picture to draw again at the next fetch: the one that was showing
    /// when the size or the framing changed.
    private var redrawing: URL?
    private let recorded: RecordedWidgetSizes?
    /// Whether the sizes have been written to the log since the app started:
    /// the first look logs them even when nothing is new.
    private var hasLoggedSizes = false
    /// Every size the widgets have been handed, as last read.
    private var handed: [WidgetFamily: [CGSize]]
    /// Of those, the ones handed on this device's Home Screen.
    ///
    /// **On a phone, a Mac desktop's sizes are left out.** A phone's widget
    /// put on a Mac's desktop is drawn by the phone, which records the Mac's
    /// sizes with its own. They were offered as a fifth size, and chosen over
    /// the phone's own when neither left room on its screen. Syd, 2026-11-10,
    /// chose leaving them all out, the wide one too, over keeping that one
    /// for want of another: the preview is of the Home Screen.
    private var homeScreen: [WidgetFamily: [CGSize]] {
        guard device == .phone else { return handed }
        var kept: [WidgetFamily: [CGSize]] = [:]
        for (family, sizes) in handed {
            let own = sizes.filter { !WidgetSizes.isMacDesktop($0, for: family) }
            if !own.isEmpty { kept[family] = own }
        }
        return kept
    }
    /// Of those, the ones for the screen the app is on.
    private var recordedSizes: [WidgetFamily: CGSize] {
        RecordedWidgetSizes.chosen(from: homeScreen, for: screen, on: device)
    }

    public init(
        pictures: any PreviewPictures, device: WidgetDevice, screen: CGSize?, scale: CGFloat,
        recorded: RecordedWidgetSizes? = nil,
        now: @escaping @Sendable () -> Date = { .now }
    ) {
        self.now = now
        self.pictures = pictures
        self.device = device
        self.screen = screen
        self.scale = scale
        self.recorded = recorded
        handed = recorded?.all ?? [:]
        // The smallest, until `settle` knows what there is room for.
        showing = WidgetSizes.families(on: device).first ?? .small
    }

    /// A size's real size on this device, in points: what a widget of that
    /// size was handed, when one has been, and Apple's table for this screen
    /// when not. The table is wrong by a few points on screens it has no row
    /// for.
    private func size(of family: WidgetFamily) -> CGSize? {
        size(of: family, onScreen: screen)
    }

    /// **A phone's tall size that no widget has been handed is reckoned from
    /// this device's own large and medium**, which may themselves have been
    /// handed: the table is a few points out on some screens, and the tall
    /// size has to go with the other two.
    private func size(of family: WidgetFamily, onScreen screen: CGSize?) -> CGSize? {
        if let handed = recordedSizes[family] { return handed }
        if family == .extraLargePortrait, device == .phone,
            let large = size(of: .large, onScreen: screen), let medium = size(of: .medium, onScreen: screen)
        {
            return WidgetSizes.tall(large: large, medium: medium)
        }
        guard let screen else { return nil }
        return WidgetSizes.size(of: family, on: device, screen: screen)
    }

    /// The widget's real size on this device, in points.
    ///
    /// Nothing until it is known: from a widget that has been handed it, or
    /// from the table once the screen is known. An app finds its screen from
    /// the window it is shown in, which it does not have when it starts.
    public var size: CGSize {
        size(of: family) ?? .zero
    }

    /// How tall the preview's bounds are: as tall as the large size. Syd,
    /// 2026-10-10: "the preview's bounding box should be set to the Large
    /// widget, because the fourth is very tall". A taller size is scrolled in
    /// them. They do not follow the size that is showing, so choosing another
    /// moves nothing else on the screen.
    public var boundsHeight: CGFloat {
        size(of: .large)?.height ?? families.compactMap { size(of: $0)?.height }.max() ?? 0
    }

    /// The width of the widest size this device offers, which is how wide the
    /// preview's column has to be when it has one of its own.
    public var widest: CGFloat {
        families.compactMap { size(of: $0)?.width }.max() ?? 0
    }

    /// Chooses the size to show for the bounds the preview has, until the
    /// person chooses for themselves.
    ///
    /// Syd, 2026-10-10, seeing the iPhone Duo's outer screen on its side start
    /// on a size that had to be scrolled: "the initial one should be the
    /// largest that fits without scrolling if possible, or the small one if
    /// none of them fit without scrolling". It is the rule everywhere. The
    /// bounds are no taller than the large size, so the tall fourth size is
    /// never where it starts.
    ///
    /// It is applied each time the bounds change: turning the phone, or
    /// dragging an iPad's window. Nothing happens before any size is known.
    /// A size the person picked is left alone, whatever the bounds.
    public func settle(within viewport: CGSize) {
        guard !personChose, boundsHeight > 0 else { return }
        let fits = families.last { family in
            guard let size = size(of: family) else { return false }
            return size.width <= viewport.width && size.height <= viewport.height
        }
        showSize(fits ?? families.first ?? .small)
    }

    /// The shape that stands for a size in the bar: the widget's own
    /// proportions, scaled so that the large size is `height` tall. Syd,
    /// 2026-10-10: "proportionately-sized round rects for each available
    /// size".
    ///
    /// A size taller than the large is drawn a little taller than it and no
    /// more: in proportion it would be twice the height of the bar.
    ///
    /// Before the screen is known the proportions are those of the smallest
    /// device in the table, so the bar is never empty.
    public func shape(of family: WidgetFamily, height: CGFloat) -> CGSize {
        func known(_ family: WidgetFamily) -> CGSize? {
            size(of: family, onScreen: screen ?? .zero)
        }
        let large = known(.large)?.height ?? families.compactMap { known($0)?.height }.max() ?? 0
        guard large > 0, let size = known(family) else { return .zero }
        return CGSize(
            width: size.width * height / large,
            height: min(size.height * height / large, height * 1.3))
    }

    /// The screen the app is on, and how many pixels it has to a point.
    public func use(screen: CGSize, scale: CGFloat) {
        // Told often, and nearly always what it knew: nothing is to redraw
        // for that.
        guard screen != self.screen || scale != self.scale else { return }
        self.screen = screen
        self.scale = scale
    }

    /// What is chosen now. A change starts the preview over; the same sources
    /// again leave what is showing alone.
    public func show(_ sources: [SourceSpec]) {
        guard sources != self.sources else { return }
        self.sources = sources
        started = false
        redrawing = nil
        // Other sources have not gone unanswered, nor found empty.
        backoff.answered()
        nothingFound.answered()
        content = sources.isEmpty ? .nothingChosen : .scanning
    }

    /// How the pictures are to sit in the widget. **The photograph showing is
    /// drawn again framed the new way**: a picture made to fit is not one
    /// made to fill. Actual Size is drawn from the same pictures as Fit, so
    /// only the drawing changes between those two.
    public func use(framing: Framing) {
        guard framing != self.framing else { return }
        let differ = Self.picturesDiffer(self.framing, framing)
        self.framing = framing
        guard differ else { return }
        drawAgainOrStartOver()
    }

    /// Whether a picture made for one framing is not one for the other.
    static func picturesDiffer(_ one: Framing, _ other: Framing) -> Bool {
        (one == .fill) != (other == .fill)
    }

    /// Looks at the sources again, as when the app comes forward.
    ///
    /// A preview that had found nothing goes back to scanning, which fetches
    /// at once: photographs may have been added in Photos meanwhile. One
    /// showing a photograph keeps it until its next change.
    ///
    /// What was counted is kept. The rows count each source again when the
    /// app comes forward, and what they find is what the next picks are
    /// weighed by; Syd, 2026-10-10, chose that over counting everything again
    /// before the next picture.
    public func lookAgain() {
        // A widget may have been placed, or handed another size, meanwhile.
        if let now = recorded?.all, now != handed || !hasLoggedSizes {
            handed = now
            hasLoggedSizes = true
            // The only record of what a device's widgets really measure,
            // for whoever is working out a new device.
            let listed = WidgetFamily.allCases.compactMap { family in
                now[family].map { sizes in
                    family.kitName + " "
                        + sizes.map { "\(Int($0.width.rounded()))x\(Int($0.height.rounded()))" }
                        .joined(separator: " ")
                }
            }
            Log.widget.info(
                """
                \(Log.widgetsTag, privacy: .public) sizes the widgets were handed: \
                \(listed.joined(separator: "; "), privacy: .public)
                """)
        }
        nothingFound.answered()
        if content == .noPhotos {
            content = .scanning
        }
    }

    /// One change of picture.
    ///
    /// **One fetch at a time.** Two requests to Photos for a picture at the
    /// same moment do not come back: measured 2026-10-10, both threads waiting
    /// inside PhotoKit on the Photos daemon, with the preview on "Scanning…"
    /// for good. The slideshow's turn, a tap and a change of sources can all
    /// ask at once, so a change asked for while one is under way waits, and
    /// however many ask, one more fetch follows. A widget's timeline holds a
    /// lock for the same reason.
    ///
    /// **Except for another size or framing: the fetch under way is given up
    /// on**, and the picture showing is drawn again at once. Seen in a
    /// simulator, 2026-10-29: a Large fetch took more than two minutes, and
    /// all that time the Large picture stood in the Medium chosen meanwhile.
    /// Syd: "if i change the fillfit or the preview size, and the fetch is
    /// stuck, kill it and getch a new picture". It cannot be stopped inside
    /// Photos, so it runs on, on its own thread, and its answer is dropped.
    public func advance() async {
        guard !sources.isEmpty else {
            content = .nothingChosen
            return
        }
        guard !isFetching || givingUp else {
            askedMeanwhile = true
            return
        }
        givingUp = false
        askedMeanwhile = false
        fetchNumber += 1
        let number = fetchNumber
        isFetching = true
        await fetch(number)
        while askedMeanwhile, number == fetchNumber {
            askedMeanwhile = false
            await fetch(number)
        }
        if number == fetchNumber {
            isFetching = false
        }
    }

    private func fetch(_ number: Int) async {
        guard !sources.isEmpty else {
            content = .nothingChosen
            return
        }
        let asked = sources
        let framed = framing
        let box = CGSize(width: size.width * scale, height: size.height * scale)
        guard box != .zero else { return }
        let pictures = pictures.framed(framed)
        // Chosen again, framed another way, or another size chosen, while
        // this one was being fetched, or the fetch given up on: it is not
        // theirs.
        func stillWanted() -> Bool {
            number == fetchNumber && asked == sources && !Self.picturesDiffer(framed, framing)
                && box == CGSize(width: size.width * scale, height: size.height * scale)
        }
        // The size or the framing changed: the photograph showing, drawn
        // again for it. One that cannot be starts the preview over.
        if let shown = redrawing {
            redrawing = nil
            let again = try? await BlockingWork.run { try await pictures.again(shown, for: asked, fitting: box) }
            guard stillWanted() else { return }
            if let again = again ?? nil {
                content = .picture(again)
                return
            }
            started = false
            content = .scanning
        }
        if !started {
            // Nothing is showing yet, and the usual pick counts every source
            // before it fetches. So first what costs least: the picture kept
            // from last time, which is a file on disk; then the first source's
            // first picture, which asks Photos about one collection. Syd,
            // 2026-10-10.
            let last = try? await BlockingWork.run { pictures.last(for: asked, fitting: box) }
            guard stillWanted() else { return }
            if let last {
                // With "Scanning…" over it while Photos is not answering:
                // it is from last time, and nothing newer is to be had yet.
                content = backoff.failures > 0 ? .scanningOver(last) : .picture(last)
            }
            // Photos did not answer last time, and it is not yet time to ask.
            guard backoff.wait(at: now()) == nil else { return }
            do {
                let first = try await BlockingWork.run { try await pictures.first(from: asked, fitting: box) }
                guard stillWanted() else { return }
                started = true
                if let first {
                    backoff.answered()
                    content = .picture(first)
                    return
                }
            } catch is TimedOut {
                guard stillWanted() else { return }
                heldUp()
                return
            } catch {
                guard stillWanted() else { return }
                started = true
            }
        }
        guard backoff.wait(at: now()) == nil, nothingFound.wait(at: now()) == nil else { return }
        // Off the main actor, and off the cooperative pool: fetching reads
        // PhotoKit or walks a folder, and both block.
        do {
            let picture = try await BlockingWork.run { try await pictures.next(from: asked, fitting: box) }
            guard stillWanted() else { return }
            backoff.answered()
            if picture == nil {
                nothingFound.timedOut(at: now())
            } else {
                nothingFound.answered()
            }
            content = picture.map { .picture($0) } ?? .noPhotos
        } catch is TimedOut {
            guard stillWanted() else { return }
            heldUp()
        } catch {
            guard stillWanted() else { return }
            nothingFound.timedOut(at: now())
            content = .noPhotos
        }
    }

    /// Photos did not answer. What is showing stays, with "Scanning…" over a
    /// photograph, and the wait before asking again starts.
    private func heldUp() {
        backoff.timedOut(at: now())
        if case .picture(let file) = content {
            content = .scanningOver(file)
        }
    }
}
