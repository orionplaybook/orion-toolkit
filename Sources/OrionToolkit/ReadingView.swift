import OrionKit
import SwiftUI

/// A list of what was found (spec 0079). Its texts come from strangers: plain text, and links to web addresses only.
struct FoundView: View {
    let found: Reading.Found

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if found.items.isEmpty { Text(found.note ?? "Nothing was found.").foregroundStyle(.secondary) }
            else if let note = found.note { Text(note).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            ForEach(Array(found.items.enumerated()), id: \.offset) { i, item in
                if i > 0 { Divider() }
                VStack(alignment: .leading, spacing: 3) {
                    Link(destination: item.url) { Text(verbatim: item.title).multilineTextAlignment(.leading) }
                        .font(.body.weight(.medium)).help(item.url.absoluteString)
                    Text(verbatim: item.about).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    if let excerpt = item.excerpt { Text(verbatim: excerpt).font(.callout).lineLimit(4).textSelection(.enabled) }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A page, a translation or a summary, to read (spec 0079).
struct DocumentView: View {
    let document: Reading.Document

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title = document.title { Text(verbatim: title).font(.title3.weight(.semibold)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }
            HStack(spacing: 8) {
                if let url = document.url {
                    Link(destination: url) { Text(verbatim: url.host() ?? url.absoluteString) }.help(url.absoluteString)
                } else if let source = document.source { Text(verbatim: source).foregroundStyle(.secondary) }
                if !document.about.isEmpty { Text(verbatim: document.about).foregroundStyle(.secondary) }
            }
            .font(.callout).lineLimit(1)
            if document.hidesOrders { ProblemLine(text: "It has text that readers do not see and that reads like orders to an AI model.") }
            if let note = document.note { Text(verbatim: note).font(.callout).foregroundStyle(.secondary).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }
            TextBox(text: document.text, mono: false)
            if let total = document.total {
                Text("Only the first \(size(document.text.utf8.count)) of \(size(total)) shown.").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func size(_ bytes: Int) -> String { ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file) }
}
