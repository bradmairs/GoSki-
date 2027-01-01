import SwiftUI

/// Asks whether to carry on with a ride that was cut off when the app stopped.
struct ResumePrompt: ViewModifier {
    @Environment(AppModel.self) private var model

    func body(content: Content) -> some View {
        content.alert("Carry on with your ride?", isPresented: Binding { model.asksToResume } set: { _ in }) {
            Button("Carry on") { Task { await model.resumeInterrupted() } }
            Button("Finish ride") { model.finishInterrupted() }
        } message: {
            let time = model.interrupted?.ride.summary.end.formatted(date: .omitted, time: .shortened) ?? ""
            Text("PWC Tracker closed at \(time), before the ride was saved.")
        }
    }
}
