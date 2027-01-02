import GoSkiKit
import SwiftUI
#if os(iOS)
import MessageUI
#else
import WatchKit
#endif

/// "Are you OK?" after a possible fall and, without an answer, what someone nearby can do.
struct RescueView: View {
    @Environment(AppModel.self) private var model
    #if os(iOS)
    @State private var isMessaging = false
    private let titleFont = Font.system(size: 44, weight: .black, design: .rounded)
    private let buttonHeight: CGFloat = 90
    private let spacing: CGFloat = 12
    private let edges = Edge.Set.all
    #else
    private let titleFont = Font.title3.weight(.black)
    // "I'm OK" has to be on the screen without scrolling, on the smallest watch too.
    private let buttonHeight: CGFloat = 48
    private let spacing: CGFloat = 6
    private let edges = Edge.Set.horizontal
    #endif

    var body: some View {
        let recorder = model.recorder
        ScrollView {
            VStack(spacing: spacing) {
                if recorder.rescue.isPractice {
                    Text("PRACTICE, NOTHING IS SENT").font(.caption2.bold()).lineLimit(1).minimumScaleFactor(0.6).foregroundStyle(.yellow)
                }
                switch recorder.rescue.state {
                case .asking(let until):
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        let left = max(0, Int(until.timeIntervalSince(context.date).rounded(.up)))
                        VStack(spacing: 4) {
                            Text("Are you OK?").font(titleFont)
                            Text("\(consequence) in \(left) s").font(.footnote).monospacedDigit().multilineTextAlignment(.center)
                        }
                    }
                    okButton("I'm OK")
                    #if os(watchOS)
                    if WKInterfaceDevice.current().isWaterLockEnabled {
                        Text("Screen locked: hold the crown to say you're OK").font(.caption2.bold()).multilineTextAlignment(.center)
                    }
                    #endif
                case .alarmed:
                    Text("This rider may need help").font(titleFont).multilineTextAlignment(.center)
                    Text(sentText).font(.footnote).multilineTextAlignment(.center)
                    contactButtons
                    Text("For emergency services, use Emergency SOS: hold the side button.").font(.caption2).multilineTextAlignment(.center)
                    okButton("I'm OK")
                case .practised:
                    Text("That's how it works").font(titleFont).multilineTextAlignment(.center)
                    Text(practiceText).font(.footnote).multilineTextAlignment(.center)
                    okButton("Done")
                case .idle, .waiting: EmptyView()
                }
            }
            .padding(edges)
            .frame(maxWidth: .infinity)
        }
        .background(Style.danger.opacity(0.35).ignoresSafeArea())
        #if os(iOS)
        .background(Color.black.ignoresSafeArea())
        .sheet(isPresented: $isMessaging) { MessageSheet(number: model.settings.emergencyContact.phone, text: message).ignoresSafeArea() }
        #endif
    }

    private var alertsGroup: Bool { model.settings.emergencyAlertsGroup && model.settings.groupID != nil }

    private var consequence: String { alertsGroup ? "Alerting your ride group" : "Showing who to contact" }

    private var sentText: String {
        guard alertsGroup else { return "They fell from a jet ski and haven't answered." }
        if let problem = model.group.alertProblem { return "Trying to alert the ride group. \(problem)" }
        return "Alerting the ride group with this position."
    }

    private var practiceText: String {
        (alertsGroup ? "In a real fall your ride group would now get your position. " : "")
            + "This screen would show \(model.settings.emergencyContact.isUsable ? "buttons to call or message \(contactName)" : "who to contact, once you've added someone")."
    }

    private var contactName: String { model.settings.emergencyContact.name.isEmpty ? "your contact" : model.settings.emergencyContact.name }

    private var message: String {
        let live = model.recorder.snapshot
        return EmergencyContact.message(fallAt: live.overboard?.time, position: live.position ?? live.overboard?.coordinate)
    }

    private func okButton(_ title: String) -> some View {
        Button { model.recorder.riderIsOK() } label: {
            Text(title).font(.title2.weight(.black)).frame(maxWidth: .infinity, minHeight: buttonHeight)
        }
        .buttonStyle(.borderedProminent).tint(.green)
    }

    @ViewBuilder private var contactButtons: some View {
        let contact = model.settings.emergencyContact
        if contact.isUsable {
            Button("Call \(contactName)", systemImage: "phone.fill") { open(contact.callURL) }.buttonStyle(.borderedProminent).tint(Style.danger)
            Button("Message \(contactName)", systemImage: "message.fill") {
                #if os(iOS)
                if MFMessageComposeViewController.canSendText() { isMessaging = true } else { open(contact.messageURL(message)) }
                #else
                open(contact.messageURL(message))
                #endif
            }
            .buttonStyle(.bordered)
        }
    }

    private func open(_ url: URL?) {
        guard let url else { return }
        #if os(iOS)
        UIApplication.shared.open(url)
        #else
        WKApplication.shared().openSystemURL(url)
        #endif
    }
}

#if os(iOS)
private struct MessageSheet: UIViewControllerRepresentable {
    @Environment(\.dismiss) private var dismiss
    let number: String
    let text: String

    func makeCoordinator() -> Coordinator { Coordinator { dismiss() } }

    func makeUIViewController(context: Context) -> MFMessageComposeViewController {
        let controller = MFMessageComposeViewController()
        controller.recipients = [number]
        controller.body = text
        controller.messageComposeDelegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: MFMessageComposeViewController, context: Context) {}

    final class Coordinator: NSObject, MFMessageComposeViewControllerDelegate {
        let close: () -> Void
        init(close: @escaping () -> Void) { self.close = close }

        func messageComposeViewController(_ controller: MFMessageComposeViewController, didFinishWith result: MessageComposeResult) { close() }
    }
}
#endif

struct EmergencySettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Form {
            Group {
                Section {
                    Toggle("Check on me after a fall", isOn: $model.settings.emergencyCheck)
                } footer: {
                    Text("After a hard hit and a sudden stop, if you're not riding again in 30 seconds, it asks if you're OK. Turning it off or on takes effect with your next ride.")
                }
                if model.settings.emergencyCheck {
                    Section {
                        Toggle("Alert my ride group", isOn: $model.settings.emergencyAlertsGroup).disabled(model.settings.groupID == nil)
                    } footer: {
                        Text(model.settings.groupID == nil ? model.pro.isPro ? "Join or create a ride group first." : "Ride groups are part of Pro. The check itself is free, and so are the buttons to reach your emergency contact."
                             : "If you don't answer in a minute, your group gets your position, even if you weren't sharing it. It needs a signal, and they need notifications on.")
                    }
                    Section {
                        TextField("Name", text: $model.settings.emergencyContact.name)
                        TextField("Phone number", text: $model.settings.emergencyContact.phone)
                            #if os(iOS)
                            .keyboardType(.phonePad)
                            #endif
                    } header: {
                        Text("Emergency contact")
                    } footer: {
                        Text("Shown with Call and Message buttons for whoever finds you. Apple doesn't let apps text or call by themselves. To reach this person automatically, invite them to your ride group.")
                    }
                    Section {
                        Button("Practise it", systemImage: "play.circle") { model.recorder.practiseRescue() }.disabled(model.recorder.isActive)
                    } footer: {
                        Text("Sends nothing. This is an aid, not a rescue service: it can miss a fall. Wear your life jacket and lanyard, and carry a way to call for help.")
                    }
                }
            }
            .themedRow()
        }
        .themedList()
        .navigationTitle("Emergency check")
    }
}
