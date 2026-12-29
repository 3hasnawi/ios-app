import SwiftUI

/// A long press never changes the underlying row or an in-progress refund.
private enum PersonDestination: String, Identifiable {
    case profile, statement
    var id: Self { self }
}

private struct PersonMenu<Extra: View>: ViewModifier {
    let name: String
    let month: String
    let entity: String
    let extra: () -> Extra
    @State private var target: PersonDestination?

    func body(content: Content) -> some View {
        content
            .appContextMenu(name, icon: "person.fill", detail: month) {
                if !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && name != "—" {
                    Section {
                        Button(tr("ملف المنتسب", "Employee profile"), systemImage: "person.text.rectangle") {
                            target = .profile
                        }
                        .accessibilityIdentifier("employeeProfileAction")
                        Button(tr("كشف الاستقطاعات", "Deduction statement"), systemImage: "list.bullet.rectangle") {
                            target = .statement
                        }
                        .accessibilityIdentifier("employeeDeductionAction")
                    }
                }
                extra()
            }
            .sheet(item: $target) { destination in
                NavigationStack {
                    Group {
                        switch destination {
                        case .profile:
                            PersonFile(name: name, month: month)
                        case .statement:
                            EmployeeDeductionsView(initialPerson: DeductionPerson(key: ArabicText.matchKey(name), name: name, detail: ""), initialEntity: entity)
                        }
                    }
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button(tr("إغلاق", "Close")) { target = nil }
                        }
                    }
                }
                .environment(\.layoutDirection, AppSettings.isEnglish ? .leftToRight : .rightToLeft)
                .presentationDragIndicator(.visible)
            }
    }
}

extension View {
    func personMenu(_ name: String, month: String = "", entity: String = "") -> some View {
        personMenu(name, month: month, entity: entity) { EmptyView() }
    }

    func personMenu<Extra: View>(_ name: String, month: String = "", entity: String = "",
                                 @ViewBuilder extra: @escaping () -> Extra) -> some View {
        modifier(PersonMenu(name: name, month: month, entity: entity, extra: extra))
    }
}
