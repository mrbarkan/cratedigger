import Foundation

/// One thing the owner can do about an iPod whose last run was cut off, and
/// what it does, in words. Best first, as `FirmwareSituation.offers`.
public struct FirmwareFinishStep: Equatable, Identifiable, Sendable {
    public enum Press: Equatable, Sendable {
        /// Starts at once: the text says all there is to say.
        case run(FirmwareJob)
        /// Shows what it would do first.
        case open(FirmwareAction)
        /// A page of the catalogue.
        case openPage(URL)
    }

    public let title, text: String
    /// nil when there is nothing to press, only something to know.
    public let press: Press?

    /// Two folders can hold one build, so it is what a press does that counts.
    public var id: String { press.map { "\($0)" } ?? title }

    /// `copies` are those that can be put back (`FirmwareActions.putBackable`).
    /// `mayInstall`: the check on this iPod has passed. It counts only beside a
    /// firmware that works.
    public static func steps(for situation: FirmwareSituation, installs: [FirmwareInstall], copies: [FirmwareCopy],
                             mayInstall: Bool, deviceName: String) -> [FirmwareFinishStep] {
        let live = installs.first(where: \.isLive)
        func name(_ folder: String) -> String? {
            FirmwareText.name(of: folder, among: installs, copies: copies)
        }
        let checked = "It is checked first. Nothing is changed when something is wrong with it."
        /// The copy that was begun with, on this Mac or not.
        var begun: String?
        var steps: [FirmwareFinishStep] = []
        for offer in situation.offers {
            switch offer {
            case .removeUnfinished:
                steps.append(.init(title: "Remove the Unfinished One",
                                   text: "The firmware on \(deviceName) works and stays as it is. "
                                       + "Only what the last run left beside it goes.",
                                   press: .run(.removeUnfinished)))
            case .finishRemoving:
                steps.append(.init(title: "Finish Removing",
                                   text: "What was being removed goes for good. Nothing else is touched.",
                                   press: .run(.removeUnfinished)))
            case .startAgain:
                guard mayInstall, live?.updateSource != nil else { continue }
                steps.append(.init(title: "Start the Update Again…",
                                   text: "From its beginning. What the last run left is removed first.",
                                   press: .open(.update)))
            case .tryAgain:
                guard mayInstall, !FirmwareTryList.sources(for: live).isEmpty else { continue }
                steps.append(.init(title: "Add the Other Firmware Again…",
                                   text: "From its beginning. What the last run left is removed first.",
                                   press: .open(.tryAnother)))
            case .finish(let folder):
                steps.append(.init(title: name(folder).map { "Finish the Switch to \($0)" } ?? "Finish",
                                   text: "The one that was about to be used takes its place. " + checked,
                                   press: .run(.switchTo(folder))))
            case .putBack(let folder):
                steps.append(.init(title: "Put Back \(name(folder) ?? "the One Before")",
                                   text: "The one that was in use before takes its place again. " + checked,
                                   press: .run(.switchTo(folder))))
            case .choose(let folders):
                steps += folders.map { folder in
                    .init(title: "Use \(name(folder) ?? folder)",
                          text: "It is on the iPod already. " + checked, press: .run(.switchTo(folder)))
                }
            case .putBackAgain(let copy):
                guard live == nil || mayInstall else { continue }
                begun = copy
                guard let found = copies.first(where: { $0.info.folderName == copy }) else {
                    if live != nil { steps.append(another(besides: copy, in: copies)) }
                    continue
                }
                let job = FirmwareJob.puttingBack(found, live: live)
                var what = live == nil ? "What is on the iPod already is kept." : FirmwareSheetText.staysBeside
                if case .putBackBeside = job { what += " " + FirmwareSheetText.goesBeside }
                steps.append(.init(
                    title: live == nil ? "Go On with \(FirmwareText.name(of: found))"
                        : "Put Back \(FirmwareText.name(of: found)) Again",
                    text: "The copy on this Mac that the last run was putting back. " + what, press: .run(job)))
            case .putBackCopy:
                // The one that was begun has its own line.
                if let begun, copies.map(\.info.folderName) == [begun] { continue }
                steps.append(another(besides: begun, in: copies))
            }
        }
        return steps.allSatisfy { $0.press == nil } ? steps + makersPages(steps, deviceName: deviceName) : steps
    }

    /// Neither the iPod nor this Mac has anything to start: the firmware can
    /// still be had from who made it, and put on the iPod by hand.
    private static func makersPages(_ steps: [FirmwareFinishStep], deviceName: String) -> [FirmwareFinishStep] {
        guard !steps.isEmpty else { return [] }
        return FirmwareCatalogue.sources.map { source in
            .init(title: "Get \(source.name)…",
                  text: "Opens \(source.name)'s page, which says how to put it on \(deviceName) yourself.",
                  press: .openPage(source.homepage))
        }
    }

    /// `begun` is the copy a run was putting back.
    private static func another(besides begun: String?, in copies: [FirmwareCopy]) -> FirmwareFinishStep {
        let isLost = begun != nil && !copies.contains { $0.info.folderName == begun }
        let lost = "The copy that was being put back is not on this Mac"
        guard !copies.isEmpty else {
            return .init(title: "No Copy on This Mac",
                         text: isLost ? lost + ", nor is any other of this iPod. Connect the iPod to the Mac that began."
                             : "This Mac has no copy of this iPod's firmware to put back. Connect it to the Mac that "
                                 + "made one, if there is one.",
                         press: nil)
        }
        return .init(title: begun == nil ? "Put Back a Copy…" : "Put Back Another Copy…",
                     text: isLost ? lost + ". Use the Mac that began, or choose another copy here."
                         : "Writes one of the copies on this Mac to the iPod and reads it back.",
                     press: .open(.putBackACopy))
    }
}
