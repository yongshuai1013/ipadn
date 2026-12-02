import SwiftUI

/// iOS 15 stand-in for SwiftUI's `LabeledContent` (iOS 16+), declared in the
/// app module so it shadows the unavailable SwiftUI type at every call site
/// in this module. The layout is the one the app used to force everywhere
/// through a custom `LabeledContentStyle`: label on the left in the primary
/// color, value on the right in the secondary color, first baselines aligned —
/// the same arrangement a list gives it on iOS 16.
struct LabeledContent<Label: View, Content: View>: View {
    var label: Label
    var content: Content

    init(@ViewBuilder content: () -> Content, @ViewBuilder label: () -> Label) {
        self.content = content()
        self.label = label()
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            label.foregroundStyle(.primary)
            Spacer(minLength: 12)
            content.foregroundStyle(.secondary).multilineTextAlignment(.trailing)
        }
    }
}

extension LabeledContent where Label == Text {
    /// `LabeledContent("Title") { … }`: the title goes through the same
    /// localization-key lookup a SwiftUI `Text` literal gets.
    init<S: StringProtocol>(_ title: S, @ViewBuilder content: () -> Content) {
        self.init(content: content) {
            Text(LocalizedStringKey(stringLiteral: String(title)))
        }
    }

    /// `LabeledContent(titleKey) { … }` for helpers that carry the title as a
    /// `LocalizedStringKey` value.
    init(_ titleKey: LocalizedStringKey, @ViewBuilder content: () -> Content) {
        self.init(content: content) { Text(titleKey) }
    }
}

extension LabeledContent where Label == Text, Content == Text {
    /// `LabeledContent("Title", value: "…")`: values are already display
    /// strings (often produced by `AppText`), so they render verbatim.
    init<S: StringProtocol>(_ title: S, value: String) {
        self.init(
            content: { Text(verbatim: value) },
            label: { Text(LocalizedStringKey(stringLiteral: String(title))) }
        )
    }

    /// `LabeledContent(titleKey, value: "…")`.
    init(_ titleKey: LocalizedStringKey, value: String) {
        self.init(content: { Text(verbatim: value) }, label: { Text(titleKey) })
    }
}

extension LabeledContent where Content == Text {
    /// `LabeledContent(value: "…") { …label… }`.
    init(value: String, @ViewBuilder label: () -> Label) {
        self.init(content: { Text(verbatim: value) }, label: label)
    }
}
