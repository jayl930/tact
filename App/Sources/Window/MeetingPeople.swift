import DesignSystem
import SwiftUI
import TactCore

/// How many people come to a saved meeting besides its attendees.
struct MeetingOthers: View {
    let others: Int?
    let listed: Int
    let pick: (Int?) -> Void

    var body: some View {
        let shown = AttendeeLimit.others(others, with: listed)
        // Without attendees above it the section's title is, which needs no line.
        SettingRow(title: OtherPeople.title, first: listed == 0) {
            PopUpValue(label: OtherPeople.title, value: AppLanguage.others(shown), scrolls: true) {
                ForEach(AttendeeLimit.othersChoices(with: listed), id: \.self) { choice in
                    MenuRow(AppLanguage.others(choice), trailing: choice == shown ? "checkmark" : nil) { pick(choice) }
                }
            }
        }
        .help(OtherPeople.help)
    }
}

/// Someone in a saved meeting: their avatar over their name. The avatar turns into an × under the pointer.
struct AttendeeCell: View {
    let person: Person
    let remove: () -> Void
    @State private var hovering = false

    var body: some View {
        VStack(spacing: 4) {
            Button {
                if RemoveGuard.allows() {
                    remove()
                }
            } label: {
                Avatar(initial: person.initial, color: Palette.person(person.colorIndex), size: 28, ring: .clear)
                    .opacity(hovering ? 0 : 1)
                    .overlay {
                        if hovering {
                            Image(systemName: "xmark")
                                .font(.system(size: 10, weight: .bold))
                                .frame(width: 28, height: 28)
                                .background(Palette.control, in: Circle())
                        }
                    }
                    .contentShape(Circle())
            }
            .buttonStyle(.pressable)
            .help(tr("Remove \(person.name)", "\(person.name) 제거"))
            .accessibilityLabel(tr("Remove \(person.name)", "\(person.name) 제거"))
            Text(person.name).textRole(.small).lineLimit(1).truncationMode(.tail)
        }
        .frame(width: 64)
        .tracksHover($hovering)
    }
}
