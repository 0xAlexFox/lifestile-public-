import Foundation
import PDFKit

/// Text positions in the PDF crop box, normalized to avoid depending on a particular page size.
struct InBodyPageLayout {
    struct Row {
        let y: Double
        let text: String
    }

    let page: PDFPage
    let bounds: CGRect

    private struct Fragment {
        let bounds: CGRect
        let text: String
    }

    func rows(x: ClosedRange<Double> = 0...1, y: ClosedRange<Double> = 0...1) -> [Row] {
        let region = CGRect(x: bounds.minX + bounds.width * x.lowerBound,
                            y: bounds.minY + bounds.height * y.lowerBound,
                            width: bounds.width * (x.upperBound - x.lowerBound),
                            height: bounds.height * (y.upperBound - y.lowerBound))
        let selections = page.selection(for: region)?.selectionsByLine() ?? []
        let fragments = selections.compactMap { selection -> Fragment? in
            let rect = selection.bounds(for: page)
            guard !rect.isEmpty, rect.height < bounds.height * 0.06,
                  let text = selection.string, !text.isEmpty else { return nil }
            return Fragment(bounds: rect, text: text)
        }.sorted { $0.bounds.midY > $1.bounds.midY }

        var groups: [[Fragment]] = []
        for fragment in fragments {
            if let current = groups.last?.first,
               abs(current.bounds.midY - fragment.bounds.midY) <= bounds.height * 0.003 {
                groups[groups.count - 1].append(fragment)
            } else {
                groups.append([fragment])
            }
        }
        return groups.compactMap { group in
            guard let first = group.first else { return nil }
            var text = ""
            var previousRight: CGFloat?
            for fragment in group.sorted(by: { $0.bounds.minX < $1.bounds.minX }) {
                if let previousRight, fragment.bounds.minX - previousRight > bounds.width * 0.0025 {
                    text += " "
                }
                text += fragment.text
                previousRight = fragment.bounds.maxX
            }
            let normalized = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            return normalized.isEmpty ? nil : Row(y: (first.bounds.midY - bounds.minY) / bounds.height,
                                                   text: normalized)
        }
    }
}
