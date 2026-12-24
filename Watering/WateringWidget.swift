import ActivityKit
import SwiftUI
import WidgetKit

@main
struct WateringWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: WateringAttributes.self) { context in
            HStack {
                Label("seedypod", systemImage: "drop.fill").foregroundStyle(.cyan)
                Spacer()
                countdown(context)
            }
            .padding()
            .activityBackgroundTint(.black)
            .foregroundStyle(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { Label("seedypod", systemImage: "drop.fill") }
                DynamicIslandExpandedRegion(.trailing) { countdown(context) }
                DynamicIslandExpandedRegion(.bottom) { Text("Open the app to verify pump status.") }
            } compactLeading: {
                Image(systemName: "drop.fill").foregroundStyle(.cyan)
            } compactTrailing: {
                if context.isStale {
                    Image(systemName: "questionmark")
                } else {
                    timer(context.state.expectedEnd).frame(width: 52)
                }
            } minimal: {
                Image(systemName: context.isStale ? "questionmark" : "drop.fill")
            }
        }
    }

    @ViewBuilder
    private func countdown(_ context: ActivityViewContext<WateringAttributes>) -> some View {
        if context.isStale {
            Text("Check pump status")
        } else {
            Text("Watering · est.")
            timer(context.state.expectedEnd).frame(width: 72)
        }
    }

    private func timer(_ end: Date) -> some View {
        Text(timerInterval: min(Date.now, end)...end, countsDown: true).monospacedDigit()
    }
}
