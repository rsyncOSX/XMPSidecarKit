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
                Text("Keep app").tag(ConflictResolution.keepApp)
                Text("Keep sidecar").tag(ConflictResolution.keepSidecar)
                Text("Skip").tag(ConflictResolution.skip)
            }
            .labelsHidden()
        } else {
            Text(Self.label(for: entry.action))
                .foregroundStyle(Self.isProblem(entry.action) ? .red : .primary)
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
        case let .invalidRating(text): "invalid rating \"\(text)\""
        }
    }

    static func isProblem(_ action: XMPPlanEntry.Action) -> Bool {
        if case .failed = action {
            return true
        }
        if case .skipped(.invalidRating) = action {
            return true
        }
        return false
    }
}
