import GitHubAPI
import RevueCore
import AppKit
import SwiftUI

/// Where the detail side can navigate to.
enum Route: Hashable {
    case repository(Repository)
    case pullRequest(PullRequestRef)
    case commit(CommitRef)
    case check(CheckRef)
}

/// Previous, "Page N of M", Next. Shared by every paged list.
struct PagerView: View {
    let page: Int
    let pageCount: Int
    let isLoading: Bool
    let go: (Int) async -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button("Previous", systemImage: "chevron.left") { Task { await go(page - 1) } }
                .disabled(page <= 1)
            Text("Page \(page) of \(pageCount)")
                .monospacedDigit()
                .foregroundStyle(.secondary)
            Button("Next", systemImage: "chevron.right") { Task { await go(page + 1) } }
                .disabled(page >= pageCount)
        }
        .labelStyle(.iconOnly)
        .padding(8)
        .frame(maxWidth: .infinity)
        .overlay(alignment: .trailing) {
            if isLoading { ProgressView().controlSize(.small).padding(.trailing, 12) }
        }
        .background(.bar)
    }
}

/// A list fed by a `PagedStore`: rows, the failure or empty state, and the pager.
struct PagedList<Query: Equatable & Sendable, Item: Identifiable & Sendable, Row: View>: View {
    let store: PagedStore<Query, Item>
    let emptyText: LocalizedStringKey
    @ViewBuilder let row: (Item) -> Row

    var body: some View {
        List {
            ForEach(store.items) { row($0) }
            if let error = store.state.error {
                ErrorStateView(error: error) { await store.reload() }
            }
        }
        .overlay {
            if store.items.isEmpty, store.state.error == nil {
                if store.state.value != nil, !store.state.isLoading {
                    ContentUnavailableView(emptyText, systemImage: "tray")
                } else {
                    // The first load: an empty list would look like "nothing here".
                    ProgressView()
                }
            }
        }
        // The previous page stays on screen while the next one loads; dim it so it does not look current.
        .opacity(store.state.isLoading && !store.items.isEmpty ? 0.5 : 1)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            // A list that fits one page has nowhere to go, so it gets no pager.
            if store.pageCount > 1 {
                PagerView(page: store.page, pageCount: store.pageCount, isLoading: store.state.isLoading) { await store.go(toPage: $0) }
            }
        }
    }
}

struct CommitRow: View {
    let commit: CommitSummary
    /// "owner/name" of the repository the commit is shown in; the row then opens the commit.
    let repository: String

    var body: some View {
        NavigationLink(value: Route.commit(CommitRef(repository: repository, sha: commit.sha))) {
            HStack(spacing: 10) {
                AvatarView(url: commit.author?.avatarUrl, size: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text(commit.title)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                Text(String(commit.sha.prefix(7)))
                    .font(.callout.monospaced())
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 2)
        }
    }

    private var subtitle: String {
        let name = commit.author?.login ?? commit.commit.author?.name ?? ""
        guard let date = commit.commit.author?.date else { return name }
        return "\(name), \(date.formatted(.relative(presentation: .named)))"
    }
}

extension View {
    /// Command-1, Command-2 and so on choose a tab of the screen.
    func tabShortcuts<Tab: Hashable>(_ tabs: [Tab], selection: Binding<Tab>) -> some View {
        background {
            ForEach(Array(tabs.enumerated()), id: \.offset) { index, tab in
                Button("") { selection.wrappedValue = tab }
                    .keyboardShortcut(KeyEquivalent(Character(String(index + 1))), modifiers: .command)
            }
            // Not `hidden()`: a hidden button does not answer its shortcut.
            .opacity(0)
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
        }
    }
}

extension View {
    /// Says what GitHub answered to a change it refused. `isHeld` keeps the alert back while a sheet
    /// that shows the same error is open.
    func refusalAlert(_ sender: ChangeSender, isHeld: Bool = false) -> some View {
        alert("GitHub did not accept the change", isPresented: Binding(
            get: { sender.error != nil && !isHeld },
            set: { if !$0 { sender.error = nil } }
        )) {
            Button("OK") { sender.error = nil }
        } message: {
            Text(sender.error.map(ErrorText.describe) ?? "")
        }
    }
}

/// Lays views out left to right at their own size and starts a new line when the width runs out.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8
    var lineSpacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let lines = lines(of: subviews, width: proposal.width ?? .infinity)
        let width = lines.map(\.width).max() ?? 0
        let height = lines.reduce(0) { $0 + $1.height } + lineSpacing * CGFloat(max(lines.count - 1, 0))
        return CGSize(width: proposal.width.map { min($0, width) } ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for line in lines(of: subviews, width: bounds.width) {
            var x = bounds.minX
            for index in line.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                // Centred on the line, so a small label sits level with a button.
                subviews[index].place(at: CGPoint(x: x, y: y + (line.height - size.height) / 2), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += line.height + lineSpacing
        }
    }

    private struct Line {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func lines(of subviews: Subviews, width: CGFloat) -> [Line] {
        var lines = [Line()]
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            let needed = lines[lines.count - 1].indices.isEmpty ? size.width : lines[lines.count - 1].width + spacing + size.width
            // A view wider than the whole line still gets a line of its own.
            if needed > width, !lines[lines.count - 1].indices.isEmpty {
                lines.append(Line(indices: [index], width: size.width, height: size.height))
            } else {
                lines[lines.count - 1].indices.append(index)
                lines[lines.count - 1].width = needed
                lines[lines.count - 1].height = max(lines[lines.count - 1].height, size.height)
            }
        }
        return lines
    }
}

enum DurationText {
    /// "1m 12s". Nil while the thing is running or never ran.
    static func between(_ start: Date?, to end: Date?) -> String? {
        guard let start, let end, end >= start else { return nil }
        return Duration.seconds(end.timeIntervalSince(start).rounded())
            .formatted(.units(allowed: [.hours, .minutes, .seconds], width: .narrow))
    }
}

extension Color {
    /// A colour as GitHub sends it for a label: six hex digits, no "#". Anything else is grey.
    init(gitHubHex hex: String) {
        guard hex.count == 6, let value = Int(hex, radix: 16) else {
            self = .gray
            return
        }
        self.init(red: Double((value >> 16) & 0xFF) / 255, green: Double((value >> 8) & 0xFF) / 255, blue: Double(value & 0xFF) / 255)
    }
}

/// A label of a pull request: its colour as a dot, so the name stays readable on any background.
struct LabelChip: View {
    let label: IssueLabel

    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(Color(gitHubHex: label.color)).frame(width: 8, height: 8)
            Text(label.name).lineLimit(1)
        }
        .font(.caption)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(Color(gitHubHex: label.color).opacity(0.16), in: Capsule())
        .overlay(Capsule().strokeBorder(Color(gitHubHex: label.color).opacity(0.35)))
    }
}

extension Color {
    /// System colours are tuned for fills. As text on a white background green, orange and yellow are
    /// too pale to read, so in light appearance text gets a darker shade of the same colour.
    private static func text(light: (Double, Double, Double), dark: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                ? dark : NSColor(srgbRed: light.0, green: light.1, blue: light.2, alpha: 1)
        })
    }

    /// Added lines, passed checks, approvals, an open pull request.
    static let added = text(light: (0.10, 0.50, 0.22), dark: .systemGreen)
    /// Removed lines.
    static let removed = text(light: (0.81, 0.13, 0.18), dark: .systemRed)
    /// Something that needs attention without being an error: running, outdated, pending.
    static let caution = text(light: (0.60, 0.40, 0.0), dark: .systemOrange)
    static let starred = text(light: (0.75, 0.53, 0.0), dark: .systemYellow)
}

extension View {
    /// The look of every card: a comment, the checks, a token report. A border, because the fill alone
    /// is nearly the colour of the page in both appearances.
    func cardStyle(tint: Color? = nil) -> some View {
        background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(tint.map { AnyShapeStyle($0.opacity(0.55)) } ?? AnyShapeStyle(.separator)))
    }
}

/// "2 hours ago", with the exact date and time on hover. The one way a moment is shown.
struct RelativeDateText: View {
    let date: Date

    var body: some View {
        Text(date.formatted(.relative(presentation: .named)))
            .help(date.formatted(date: .abbreviated, time: .shortened))
    }
}

/// Reload, in the toolbar of every screen that shows something of GitHub's.
struct ReloadButton: View {
    let action: () async -> Void

    var body: some View {
        Button("Reload", systemImage: "arrow.clockwise") { Task { await action() } }
            .keyboardShortcut("r")
            .help("Reload (Command-R)")
    }
}

/// Opens the page of what is on screen in the browser. Last in every toolbar.
struct OpenOnGitHubButton: View {
    let url: URL?
    @Environment(\.openURL) private var openURL

    var body: some View {
        Button("Open on GitHub", systemImage: "arrow.up.right.square") {
            if let url { openURL(url) }
        }
        .keyboardShortcut("o", modifiers: [.command, .shift])
        .help("Open on GitHub (Shift-Command-O)")
        .disabled(url == nil)
    }
}

/// A multi-line text field with a border: a comment, a review summary, a description.
struct BorderedTextEditor: View {
    @Binding var text: String
    let label: LocalizedStringKey
    var minHeight: CGFloat = 70
    var maxHeight: CGFloat = .infinity

    var body: some View {
        TextEditor(text: $text)
            .font(.body)
            .frame(minHeight: minHeight, maxHeight: maxHeight)
            .scrollContentBackground(.hidden)
            .padding(4)
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.separator))
            .accessibilityLabel(Text(label))
    }
}
