import AtelierCore
import SwiftUI
import UIKit

/// Settings › Appearance › App icon: Aurora's (the original) until another is picked, or Match theme, the icon of the
/// theme worn. A pick goes on the Home Screen at once; a theme's change waits for Settings to close (`AppIconFeed`).
struct AppIconPicker: View {
    @Environment(AppModel.self) private var model
    @Environment(\.appIconFeed) private var feed

    /// What the Appearance row says of a choice.
    static func name(of choice: AppIconChoice) -> String {
        switch choice {
        case .matchTheme: "Match theme"
        case .theme(let id): AppIconStyle.all.first { $0.id == id }?.name ?? id
        }
    }

    var body: some View {
        let choice = model.phoneLook.appIcon
        // The theme worn: the computer's, or the phone's own while customized.
        let worn = model.effectiveLook
        List {
            Section {
                Button {
                    choose(.matchTheme)
                } label: {
                    AppIconRow(preview: worn.themeID, name: "Match theme", detail: worn.themeName,
                               selected: choice == .matchTheme)
                }
                .accessibilityIdentifier("app-icon-match")
                .listRowBackground(Aurora.bg2)
            }
            Section {
                ForEach(AppIconStyle.all) { style in
                    Button {
                        choose(.theme(style.id))
                    } label: {
                        AppIconRow(preview: style.id, name: style.name, detail: nil,
                                   selected: choice == .theme(style.id))
                    }
                    .accessibilityIdentifier("app-icon-\(style.id)")
                    .listRowBackground(Aurora.bg2)
                }
            } header: {
                Text("Icons").sectionLabelStyle()
            } footer: {
                Text("iOS confirms each change of icon.")
            }
        }
        .scrollContentBackground(.hidden)
        .background(Aurora.bg1.ignoresSafeArea())
        .font(AuroraFont.ui(16, relativeTo: .body))
        .navigationTitle("App icon")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func choose(_ choice: AppIconChoice) {
        model.changePhoneLook { phone, _ in phone.appIcon = choice }
        feed?.picked()
    }
}

/// An icon's picture beside its name, as the Home Screen draws it: iOS's rounded square.
private struct AppIconRow: View {
    /// The theme whose preview to draw: Aurora's for a theme without one (one Atelier added later).
    let preview: String
    let name: String
    let detail: String?
    let selected: Bool

    private static let side: CGFloat = 40

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Self.side * 0.2237, style: .continuous)
        HStack(spacing: 14) {
            Image(UIImage(named: "AppIconPreview-\(preview)") != nil ? "AppIconPreview-\(preview)" : "AppIconPreview-aurora")
                .resizable()
                .frame(width: Self.side, height: Self.side)
                .clipShape(shape)
                .overlay(shape.strokeBorder(Aurora.lineStrong, lineWidth: 0.5))
            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                    .foregroundStyle(Aurora.text)
                if let detail {
                    Text(detail)
                        .font(AuroraFont.ui(13, relativeTo: .footnote))
                        .foregroundStyle(Aurora.text3)
                }
            }
            Spacer()
            if selected {
                Image(systemName: "checkmark").foregroundStyle(Aurora.violetLight)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(detail.map { "\(name), \($0)" } ?? name)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
