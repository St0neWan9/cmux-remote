import SwiftUI
import TermRemoteCore

/// Full-screen sheet showing remaining quota and reset times across connected Macs.
struct QuotaSheet: View {
    let snapshots: [(hostID: String, hostName: String, snapshot: AgentQuotaSnapshot)]
    let refresh: () async -> Void
    @State private var refreshing = false

    var body: some View {
        WhitePage(title: String(localized: "quota.title"), dismissal: .close) {
            ScrollView {
                VStack(alignment: .leading, spacing: MobileDesign.sectionGap) {
                    if snapshots.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(String(localized: "quota.unavailable"))
                                .font(.headline)
                            Text(String(localized: "quota.note"))
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        .modifier(FloatingSurface())
                    } else {
                        ForEach(snapshots, id: \.hostID) { item in
                            QuotaDetailCard(hostName: snapshots.count > 1 ? item.hostName : nil, snapshot: item.snapshot)
                        }
                        Text(String(localized: "quota.note"))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 4)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(MobileDesign.pageInset)
            }
            .refreshable {
                refreshing = true
                await refresh()
                refreshing = false
            }
        }
        .task {
            refreshing = true
            await refresh()
            refreshing = false
        }
    }
}
