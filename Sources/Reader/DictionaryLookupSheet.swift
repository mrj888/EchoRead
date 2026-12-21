import SwiftUI
#if os(macOS)
import AppKit
import CoreServices.DictionaryServices
#else
import UIKit
#endif

public struct DictionaryLookupItem: Identifiable, Equatable {
    public let id = UUID()
    public let term: String

    public init(term: String) {
        self.term = term
    }
}

#if os(macOS)
public struct DictionaryLookupSheet: View {
    public let term: String
    public let theme: ReaderTheme
    public let onDismiss: () -> Void

    @State private var definition: String?
    @State private var copied = false

    public init(term: String, theme: ReaderTheme, onDismiss: @escaping () -> Void) {
        self.term = term
        self.theme = theme
        self.onDismiss = onDismiss
    }

    private static func lookupOfflineDefinition(for rawTerm: String) -> String? {
        let cleaned = rawTerm.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }
        let cfStr = cleaned as CFString
        let range = CFRange(location: 0, length: (cleaned as NSString).length)
        guard let result = DCSCopyTextDefinition(nil, cfStr, range)?.takeRetainedValue() as String? else {
            return nil
        }
        let trimmed = result.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack {
                Label(L10n.t("离线查词", "Dictionary"), systemImage: "book.closed")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(theme.textColor)
                Spacer()
                Button(L10n.t("关闭", "Close")) { onDismiss() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(theme.popupColor)

            Rectangle()
                .fill(theme.textColor.opacity(0.1))
                .frame(height: 1)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(term)
                        .font(.custom("STSongti-SC-Regular", size: 22))
                        .foregroundStyle(theme.textColor)
                        .textSelection(.enabled)

                    if let definition {
                        Text(definition)
                            .font(.system(size: 14))
                            .lineSpacing(6)
                            .foregroundStyle(theme.textColor.opacity(0.88))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(L10n.t("本机系统词典中未找到该词条的直接释义。", "No offline definition found in system dictionaries."))
                                .font(.subheadline)
                                .foregroundStyle(theme.textColor.opacity(0.75))
                            Text(L10n.t("提示：可在 macOS「词典」App → 设置中勾选更多离线中英文词典，或尝试只选中单个词语。", "Tip: Enable more offline dictionaries in macOS Dictionary → Settings, or select a single word."))
                                .font(.caption)
                                .foregroundStyle(theme.textColor.opacity(0.55))
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(theme.selectedColor.opacity(0.3), in: RoundedRectangle(cornerRadius: 8))
                    }
                }
                .padding(18)
            }
            .scrollIndicators(.hidden)

            Rectangle()
                .fill(theme.textColor.opacity(0.1))
                .frame(height: 1)

            HStack(spacing: 10) {
                if let definition {
                    Button {
                        let pb = NSPasteboard.general
                        pb.clearContents()
                        pb.setString("\(term)\n\(definition)", forType: .string)
                        copied = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
                    } label: {
                        Label(copied ? L10n.t("已复制", "Copied") : L10n.t("复制释义", "Copy"), systemImage: copied ? "checkmark" : "doc.on.doc")
                    }
                    .buttonStyle(.bordered)
                }

                Spacer()

                Button {
                    if let encoded = term.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
                       let url = URL(string: "dict://\(encoded)") {
                        NSWorkspace.shared.open(url)
                    }
                } label: {
                    Label(L10n.t("在系统词典中打开", "Open in Dictionary"), systemImage: "arrow.up.right.square")
                }
                .buttonStyle(.borderedProminent)
                .tint(theme.detailColor)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(theme.popupColor)
        }
        .foregroundStyle(theme.textColor)
        .background(theme.popupColor)
        .tint(theme.detailColor)
        .frame(minWidth: 420, idealWidth: 460, minHeight: 300, idealHeight: 380)
        .onAppear {
            definition = Self.lookupOfflineDefinition(for: term)
        }
    }
}
#else
public struct DictionaryLookupSheet: UIViewControllerRepresentable {
    public let term: String
    public let theme: ReaderTheme
    public let onDismiss: () -> Void

    public init(term: String, theme: ReaderTheme, onDismiss: @escaping () -> Void) {
        self.term = term
        self.theme = theme
        self.onDismiss = onDismiss
    }

    public func makeUIViewController(context: Context) -> UIReferenceLibraryViewController {
        UIReferenceLibraryViewController(term: term)
    }

    public func updateUIViewController(_ uiViewController: UIReferenceLibraryViewController, context: Context) {}
}
#endif
