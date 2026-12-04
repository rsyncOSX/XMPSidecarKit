import SwiftUI
import XMPSidecarKit

/// A read-only list of plan entries with a conflict choice per file.
///
/// The host owns the sheet, the Apply button and what happens afterwards.
public struct XMPExchangePlanList: View {
    private let plan: XMPExchangePlan
    @Binding private var resolutions: [String: ConflictResolution]

    public init(plan: XMPExchangePlan, resolutions: Binding<[String: ConflictResolution]>) {
        self.plan = plan
        _resolutions = resolutions
    }

    public var body: some View {
        Table(plan.entries) {
            TableColumn("File", value: \.fileName)
            TableColumn("App") { entry in
                Text(entry.appRating?.description ?? "–")
            }
            TableColumn("Sidecar") { entry in
                Text(entry.sidecarRating?.description ?? "–")
            }
            TableColumn("Action") { entry in
                actionView(for: entry)
            }
        }
    }

    @ViewBuilder
    private func actionView(for entry: XMPPlanEntry) -> some View {
        if entry.action == .conflict {
            Picker("Conflict", selection: binding(for: entry.fileName)) {
                // Import never writes sidecars, so keeping the app's value
                // there would do nothing.
                if plan.direction == .export {
                    Text("Keep app").tag(ConflictResolution.keepApp)
                }
                Text("Keep sidecar").tag(ConflictResolution.keepSidecar)
                Text("Skip").tag(ConflictResolution.skip)
            }
            .labelsHidden()
        } else {
            VStack(alignment: .leading, spacing: 2) {
                Text(Self.label(for: entry.action))
                    .foregroundStyle(Self.isProblem(entry.action) ? .red : .primary)
                ForEach(entry.notices, id: \.self) { notice in
                    Text(Self.label(for: notice))
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
        }
    }

    private func binding(for fileName: String) -> Binding<ConflictResolution> {
        Binding(
            get: { resolutions[fileName] ?? .skip },
            set: { resolutions[fileName] = $0 },
        )
    }

    static func label(for action: XMPPlanEntry.Action) -> String {
        switch action {
        case .createSidecar: "Create sidecar"
        case .updateSidecar: "Update sidecar"
        case .clearSidecarRating: "Clear rating in sidecar"
        case let .importRating(rating): "Import \(rating?.description ?? "unrated")"
        case .unchanged: "Unchanged"
        case .conflict: "Conflict"
        case let .skipped(reason): "Skipped: \(label(for: reason))"
        case let .failed(error): error.localizedDescription
        }
    }

    static func label(for reason: XMPSkipReason) -> String {
        switch reason {
        case .noAppDecision: "no rating in app"
        case .noSidecarRating: "no rating in sidecar"
        case .sidecarNewer: "sidecar changed, import first"
        case .appNewer: "app changed, export first"
        case let .unsupportedRating(text): "rating \"\(text)\" is not a whole number from -1 to 5"
        case .embeddedXMPFormat: "editor reads the XMP inside this file"
        case let .sidecarSharedWith(owner): "sidecar belongs to \(owner)"
        case .unsupportedXMPForm: "rating stored in a form RawCull does not change"
        }
    }

    static func isProblem(_ action: XMPPlanEntry.Action) -> Bool {
        switch action {
        case .failed, .skipped(.unsupportedRating), .skipped(.unsupportedXMPForm): true
        default: false
        }
    }

    static func label(for notice: XMPPlanEntry.Notice) -> String {
        switch notice {
        case let .microsoftPhotoRatingPresent(text):
            "Also has a Windows rating (\(text)) that will not be changed"
        case let .repeatedItemsIgnored(count):
            "Listed \(count + 1) times; only the first was used"
        }
    }
}
