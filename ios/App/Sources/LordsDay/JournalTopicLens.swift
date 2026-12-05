// The sermon journal's Topic lens (TKL-1058, design TKL-951 revision 2):
// the 33 chapters of the Westminster Confession of Faith as small multiples
// with yearly sparklines, combinable with the Time and Scripture filters.
import SwiftUI
import DomainKit

struct JournalTopicLens: View {
    @Bindable var model: JournalModel
    let open: (UUID) -> Void
    var onOpenLibraryChapter: (Int) -> Void = { _ in }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let chapter = model.filter.topic, let info = WCFChapter.chapter(chapter) {
                detailView(info)
            } else {
                listView
            }
        }
    }

    @ViewBuilder private var listView: some View {
        HStack(spacing: 6) {
            Text("33 chapters of the Confession")
                .font(.system(size: 13))
                .foregroundStyle(Color.ccInk2)
            Spacer()
            HStack(spacing: 0) {
                ForEach(JournalTopicSort.allCases, id: \.self) { sort in
                    Button(sort.label) { withAnimation(.snappy) { model.topicSort = sort } }
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(model.topicSort == sort ? Color.ccInk : Color.ccInk2)
                        .padding(.horizontal, 9)
                        .frame(height: 26)
                        .background {
                            if model.topicSort == sort {
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(Color.ccSurface)
                                    .shadow(color: .ccShadow, radius: 1.5, y: 1)
                            }
                        }
                        .accessibilityIdentifier("journal.topic.sort.\(sort.rawValue)")
                }
            }
            .padding(2)
            .background(Color.ccFill, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .padding(.horizontal, ChapelSpace.gutter)
        .padding(.bottom, 10)

        let hasAnyTopics = model.journal.entries.contains { !$0.topics.isEmpty }
        if !hasAnyTopics {
            Text("Topics are tagged automatically as you capture new notes. Older Lord's Days stay browsable by Time and Scripture.")
                .font(.system(size: 12))
                .foregroundStyle(Color.ccInk3)
                .padding(.horizontal, ChapelSpace.gutter)
                .padding(.bottom, 10)
        }

        let showSpark = model.journal.ascendingYears.count > 1
        LazyVStack(spacing: 0) {
            ForEach(model.topicRows) { row in
                Button { withAnimation(.snappy) { model.pickTopic(row.chapter) } } label: {
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Chapter \(row.roman)")
                                .font(.ccDisplay(9.5))
                                .tracking(1.1)
                                .textCase(.uppercase)
                                .foregroundStyle(Color.ccInk3)
                            Text(row.title)
                                .font(.ccBody(14.5))
                                .foregroundStyle(Color.ccInk)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)

                        if showSpark {
                            TopicSparkline(counts: row.yearlyCounts)
                                .frame(width: 112, height: 24)
                        }

                        Text("\(row.count)")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Color.ccInk)
                            .frame(width: 28, alignment: .trailing)
                    }
                    .padding(.horizontal, ChapelSpace.gutter)
                    .padding(.vertical, 7)
                    .opacity(row.count > 0 ? 1 : 0.45)
                    .overlay(alignment: .bottom) { Rectangle().fill(Color.ccLine).frame(height: 1) }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Chapter \(row.roman), \(row.title): \(row.count) Lord's Days")
                .accessibilityIdentifier("journal.topic.row.\(row.chapter)")
            }
        }
    }

    @ViewBuilder private func detailView(_ info: WCFChapter) -> some View {
        let shown = model.hits
        let years = model.journal.ascendingYears
        let row = model.topicRows.first { $0.chapter == info.chapter }
        let topTexts = model.journal.topTexts(in: shown, limit: 5)

        HStack(spacing: 6) {
            Button("All chapters") { withAnimation(.snappy) { model.clearTopic() } }
                .foregroundStyle(Color.ccChapel)
                .fontWeight(.semibold)
                .accessibilityIdentifier("journal.topic.all")
            Text("›")
            Text(info.roman)
            Spacer()
        }
        .font(.system(size: 13))
        .foregroundStyle(Color.ccInk2)
        .padding(.horizontal, ChapelSpace.gutter)
        .padding(.bottom, 10)

        VStack(alignment: .leading, spacing: 0) {
            Text(info.title)
                .font(.ccDisplay(18, semibold: true))
                .foregroundStyle(Color.ccInk)
                .accessibilityIdentifier("journal.topic.detail.title")

            HStack(spacing: 5) {
                Text("\(shown.count) Lord's Day\(shown.count == 1 ? "" : "s") ·")
                    .font(.system(size: 13))
                    .foregroundStyle(Color.ccInk2)
                Button { onOpenLibraryChapter(info.chapter) } label: {
                    Text("Read chapter \(info.roman)")
                        .font(.system(size: 13))
                        .foregroundStyle(Color.ccChapel)
                        .underline(color: Color.ccChapel.opacity(0.4))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("journal.topic.readChapter")
            }
            .padding(.top, 4)
            .padding(.bottom, 10)

            if years.count > 1, let row {
                TopicSparkline(counts: row.yearlyCounts, barGap: 3, cornerRadius: 2)
                    .frame(height: 64)
                HStack {
                    Text(String(years.first!))
                    Spacer()
                    Text(String(years.last!))
                }
                .font(.ccDisplay(9.5))
                .tracking(0.6)
                .foregroundStyle(Color.ccInk3)
                .padding(.top, 4)
            }

            if !topTexts.isEmpty {
                Text("Texts that carried it")
                    .chapelCaps()
                    .padding(.top, 14)
                    .padding(.bottom, 6)
                Text(topTexts.map { $0.count > 1 ? "\($0.label) (\($0.count))" : $0.label }.joined(separator: " · "))
                    .font(.system(size: 13))
                    .foregroundStyle(Color.ccInk2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, ChapelSpace.gutter)

        JournalSectionHeader(title: "Sermons")
        JournalCoverGrid(hits: shown, grouped: true, query: model.query, open: open, clear: model.clearAll)
    }
}

/// Yearly small-multiple bars drawn in one pass.
private struct TopicSparkline: View {
    let counts: [Int]
    var barGap: CGFloat = 1
    var cornerRadius: CGFloat = 1

    var body: some View {
        Canvas { context, size in
            guard !counts.isEmpty else { return }
            let maxVal = max(counts.max() ?? 1, 1)
            let totalGap = barGap * CGFloat(max(counts.count - 1, 0))
            let width = max(1, (size.width - totalGap) / CGFloat(counts.count))
            for (i, n) in counts.enumerated() {
                let x = CGFloat(i) * (width + barGap)
                if n > 0 {
                    let h = max(2, size.height * CGFloat(n) / CGFloat(maxVal))
                    let rect = CGRect(x: x, y: size.height - h, width: width, height: h)
                    context.fill(Path(roundedRect: rect, cornerRadius: cornerRadius), with: .color(.ccChapel))
                } else {
                    let rect = CGRect(x: x, y: size.height - 1, width: width, height: 1)
                    context.fill(Path(rect), with: .color(.ccLine))
                }
            }
        }
        .accessibilityHidden(true)
    }
}
