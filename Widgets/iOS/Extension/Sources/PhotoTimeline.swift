// Turning the chosen sources into a WidgetKit timeline.
// `Plans/PGR Widgets - iOS.md`, and `Plans/Photos-Go-Round Widgets.md` for
// the rule the Mac's widget settled on.
//
// **Each wake shows one picture and keeps one more.** Every change of picture
// is a reload, so how often a widget changes is how often the system will
// reload it, whatever the interval asks for.
//
// **What a wake does is `WidgetPictures`**, in the shared package, where it
// is tested. This file is the WidgetKit side of it.
//
// **How often is the widget's own setting**, and so is its cache: the system
// asks once for each different setting at each size, and not once for each
// widget. `PhotoWidgetSettings`.
//
// **How a picture sits in the widget is the widget's own, or the app's**: one
// left at "As in the app" follows what the app says, read at each wake as the
// sources are. A filled widget has a cache of its own.
// `Plans/Widget Settings.md`, *In Edit Widget*.
//
// **A widget whose settings have just changed shows the same photograph
// again**, drawn for its new setting, and not the next, whatever was changed.
// Which setting it had is worked out from the settings placed now:
// `WokenSettings`.

import Foundation
import OSLog
import PhotosGoRoundAgentAPI
import PhotosGoRoundWidgetFace
import PhotosGoRoundWidgetSettings
import TinyCache
import WidgetKit

struct PhotoEntry: TimelineEntry {
    let date: Date
    let face: WidgetFace.Content
    /// Whether a picture smaller than the widget is drawn larger. Not at
    /// Actual Size.
    var enlarges = true
}

struct PhotoTimeline: AppIntentTimelineProvider {
    /// The cache is not safe to call from two places at once, and a timeline
    /// can be asked for while the last wake is still fetching. So each wake's
    /// work is done in its turn, on a thread that may block: reading Photos
    /// does.
    private static let wakes = SerialWork(label: "com.sydpolk.photosgoround.widgets.wakes")

    func placeholder(in context: Context) -> PhotoEntry {
        // Said while the extension's memory is being measured: on an iPad,
        // 2026-10-12, it went to 24 MB while no timeline was being made.
        Log.widget.notice(
            """
            \(Log.widgetsTag, privacy: .public) placeholder, \
            \(String(describing: context.family), privacy: .public), \(Wake.memory(), privacy: .public)
            """)
        return PhotoEntry(date: .now, face: WidgetPictures.placeholder(in: Wake.caches))
    }

    func snapshot(for settings: PhotoWidgetSettings, in context: Context) async -> PhotoEntry {
        let wake = Wake(context, settings)
        let face = wake.pictures.last(
            from: wake.sources, fitting: wake.box, inGallery: context.isPreview)
        // What the gallery was given for each size, and whether the picture
        // it names is still there to draw. A notice, and with the memory,
        // while that is being measured: a phone does not keep an info line.
        Log.widget.notice(
            """
            \(Log.widgetsTag, privacy: .public) snapshot, \
            \(String(describing: context.family), privacy: .public), \
            \(Int(context.displaySize.width))x\(Int(context.displaySize.height)) points, \
            \(Self.describe(face), privacy: .public), \(Wake.memory(), privacy: .public)
            """)
        return PhotoEntry(date: .now, face: face, enlarges: wake.framing.enlarges)
    }

    /// Said each time the system has a face drawn, with the memory as the
    /// drawing starts. Whatever line comes next says what the drawing left.
    static func noteDrawing(_ face: WidgetFace.Content, for family: WidgetKit.WidgetFamily) {
        Log.widget.notice(
            """
            \(Log.widgetsTag, privacy: .public) drawing, \(String(describing: family), privacy: .public), \
            \(describe(face), privacy: .public), \(Wake.memory(), privacy: .public)
            """)
    }

    /// A face in a few words, for the log.
    private static func describe(_ face: WidgetFace.Content) -> String {
        switch face {
        case .picture(let file):
            let there = FileManager.default.fileExists(atPath: file.path(percentEncoded: false))
            return "picture \(file.lastPathComponent)\(there ? "" : ", which is gone")"
        case .scanningOver(let file): return "scanning, over picture \(file.lastPathComponent)"
        case .nothingChosen: return "nothing chosen"
        case .scanning: return "scanning"
        case .noPhotos: return "no photos"
        case .noAccess: return "no access"
        }
    }

    func timeline(for settings: PhotoWidgetSettings, in context: Context) async -> Timeline<PhotoEntry> {
        let wake = Wake(context, settings)
        let now = Date.now
        // Once for each reload, with the size the system handed the widget
        // and what the widget is set to.
        Log.widget.notice(
            """
            \(Log.widgetsTag, privacy: .public) timeline asked, \
            \(String(describing: context.family), privacy: .public), \
            \(Int(context.displaySize.width))x\(Int(context.displaySize.height)) points, \
            \(wake.sources.count) sources, every \(wake.every.rawValue) seconds, \
            \(wake.framing.rawValue, privacy: .public)
            """)

        let placed = await Self.placedSettings()
        // The gallery's widgets are not placed, and had no setting before.
        let inGallery = context.isPreview
        let turned = try? await Self.wakes.run {
            let former = inGallery ? nil : placed.flatMap { WokenSettings(in: Wake.caches).woke(wake.setting, placed: $0) }
            if let former {
                Log.widget.notice(
                    """
                    \(Log.widgetsTag, privacy: .public) was every \(former.every.rawValue) seconds, \
                    \(former.framing.rawValue, privacy: .public), showing its photograph again
                    """)
            }
            return await wake.pictures.turn(from: wake.sources, fitting: wake.box, after: former.map(wake.formerly))
        }
        let face = turned ?? .noPhotos
        let showsPicture = if case .picture = face { true } else { false }
        // What the wake came to, and how long it took: a wake that never gets
        // here was stopped by the system or is still waiting on a source.
        Log.widget.notice(
            """
            \(Log.widgetsTag, privacy: .public) timeline answered, \
            \(String(describing: context.family), privacy: .public), \
            \(Self.describe(face), privacy: .public), after \
            \(Int(Date.now.timeIntervalSince(now).rounded())) seconds, \
            \(Wake.memory(), privacy: .public)
            """)

        // One more for next time, without this one waiting for it. If the
        // system stops the wake first, the next one fetches for itself.
        if showsPicture {
            Self.wakes.detached { await wake.pictures.makeReady(from: wake.sources, fitting: wake.box) }
        }
        // And nobody waits for the tidying.
        Task.detached { Self.clearAway(placed: placed) }
        // Photos did not answer: due again when the wait is over, and not at
        // the widget's own time.
        let wait = wake.pictures.wait()
        if let wait {
            Log.widget.notice(
                """
                \(Log.widgetsTag, privacy: .public) Photos did not answer, asking again in \
                \(Int(wait.rounded(.up))) seconds
                """)
        }
        // Due at the widget's own time whatever it shows. With nothing to show
        // it was a quarter of an hour, until Syd, 2026-10-11: "the widget
        // looks again when the system pings it".
        let due = wait.map { Date.now + $0 } ?? now + wake.every.seconds
        return Timeline(
            entries: [PhotoEntry(date: now, face: face, enlarges: wake.framing.enlarges)], policy: .after(due))
    }
}

extension PhotoTimeline {
    /// What every placed widget is set to, with "As in the app" resolved.
    /// Nil when that cannot be had, or one's settings cannot be read: it
    /// could be set to anything.
    fileprivate static func placedSettings() async -> Set<WidgetSetting>? {
        guard let placed = try? await WidgetCenter.shared.currentConfigurations() else { return nil }
        let app = Wake.preferences.widgetFraming
        var settings: Set<WidgetSetting> = []
        for widget in placed where widget.kind == PhotoWidget.kind {
            guard let intent = widget.widgetConfigurationIntent(of: PhotoWidgetSettings.self) else { return nil }
            settings.insert(
                WidgetSetting(
                    family: String(describing: widget.family), every: intent.every,
                    framing: intent.framing.resolved(app: app)))
        }
        return settings
    }

    /// Clears away the caches of settings no placed widget has: a widget set
    /// to something else, or taken off the Home Screen, leaves its folder
    /// behind. Each is named for what its settings come to, so a widget
    /// following the app and one set to the same keep one folder. **One just
    /// changed from is kept** until the widget has drawn its picture again.
    fileprivate static func clearAway(placed: Set<WidgetSetting>?) {
        guard let placed else { return }
        wakes.detached {
            let kept = WokenSettings(in: Wake.caches).folders(placed: placed)
            let cleared = WidgetPictures.clearAway(in: Wake.caches, keeping: kept)
            guard !cleared.isEmpty else { return }
            Log.widget.info(
                """
                \(Log.widgetsTag, privacy: .public) cleared away \(cleared.count) caches no widget has: \
                \(cleared.sorted().joined(separator: ", "), privacy: .public)
                """)
        }
    }
}

/// What one wake works with: what is chosen, the widget's size in pixels, how
/// often it changes, how its pictures sit in it, and the widget's own cache.
private struct Wake: Sendable {
    let sources: [SourceSpec]
    let box: CGSize
    let every: ChangeEvery
    let framing: Framing
    let pictures: WidgetPictures
    /// What it comes to as a setting, which `WokenSettings` keeps.
    let setting: WidgetSetting

    /// The App Group's preferences, which the app writes. The group's name is
    /// in `Info.plist` because it differs by configuration.
    static var preferences: Preferences {
        Preferences(suiteName: Bundle.main.object(forInfoDictionaryKey: "PGRWidgetAppGroup") as? String)
    }

    init(_ context: TimelineProviderContext, _ settings: PhotoWidgetSettings) {
        every = settings.every

        let group = Bundle.main.object(forInfoDictionaryKey: "PGRWidgetAppGroup") as? String
        let preferences = Self.preferences
        sources = preferences.sources.filter(\.enabled)
        // The widget's own choice, or the app's.
        let framing = settings.framing.resolved(app: preferences.widgetFraming)
        self.framing = framing

        // The size the system hands a widget is the only place its real size
        // on this device can be learned, so it is written where the app's
        // preview reads it. The gallery asks for every size it offers.
        RecordedWidgetSizes(suiteName: group)
            .record(context.displaySize, forFamily: String(describing: context.family))

        let family = String(describing: context.family)
        setting = WidgetSetting(family: family, every: every, framing: framing)
        let scale = context.environmentVariants.displayScale?.max() ?? 3
        box = CGSize(
            width: context.displaySize.width * scale, height: context.displaySize.height * scale)

        pictures = WidgetPictures(
            directory: Self.caches.appending(
                path: Self.folder(for: context.family, every: every, framing: framing),
                directoryHint: .isDirectory),
            // So the gallery can show a size that has no picture yet one of
            // another size's.
            among: Self.caches,
            bookmarks: Self.bookmarks,
            onFetch: { Self.fetched($0, for: family) },
            // For the app's note that some pictures may not appear in widgets.
            resizer: PictureResizer(records: Self.records),
            onSkip: { SkippedPictures(suiteName: group).record($0) },
            framing: framing)
    }

    /// The cache of the setting this widget had before, to draw its picture
    /// again from.
    func formerly(_ former: WidgetSetting) -> WidgetPictures {
        WidgetPictures(
            directory: Self.caches.appending(path: former.folder, directoryHint: .isDirectory),
            among: Self.caches, framing: former.framing)
    }

    /// What the extension holds, against the limit it is held to: about
    /// 30 MB, which a phone enforces and a simulator is not expected to.
    /// `Plans/PGR Widgets - iOS.md`, Phase 5.
    static func memory() -> String {
        Footprint.now().map(Footprint.againstLimit) ?? "memory unread"
    }

    /// One line for each fetch, with the memory as it ends: a fetch is where
    /// the extension holds most, and the kernel's peak says how much that
    /// was. The original's size is there so a high peak names its picture.
    private static func fetched(_ resize: PictureResizer.Resize, for family: String) {
        Log.widget.notice(
            """
            \(Log.widgetsTag, privacy: .public) fetched, \(family, privacy: .public), \
            \(resize.said, privacy: .public), \(memory(), privacy: .public)
            """)
    }

    /// What a file or folder the person chose in the app is opened through:
    /// the bookmark the app left for it. One for the life of the process,
    /// since what it has opened stays open from one wake to the next.
    private static let bookmarks = BookmarkedSources.inAppGroup(
        Bundle.main.object(forInfoDictionaryKey: "PGRWidgetAppGroup") as? String)

    /// What this process remembers of each picture it deals, and finds of
    /// the processes before it. One for the life of the process, which is
    /// what its marks say made them. `Plans/PGR Widgets - iOS.md`, *A record
    /// for each picture*.
    private static let records = PictureRecords(
        folder: URL.cachesDirectory.appending(path: "PictureRecords", directoryHint: .isDirectory))

    /// Where every widget's cache is: the extension's own, apart from the
    /// app's preview.
    static var caches: URL {
        URL.cachesDirectory.appending(path: "Widgets", directoryHint: .isDirectory)
    }

    /// This widget's cache. `WidgetPictures.folder(forFamily:every:framing:)`.
    static func folder(for family: WidgetKit.WidgetFamily, every: ChangeEvery, framing: Framing) -> String {
        WidgetPictures.folder(forFamily: String(describing: family), every: every, framing: framing)
    }
}
