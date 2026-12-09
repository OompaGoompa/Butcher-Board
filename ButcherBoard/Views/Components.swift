import SwiftUI

struct TendernessView: View {
    let value: Int
    var compact = false
    var body: some View {
        HStack(spacing: 3) {
            ForEach(1...5, id: \.self) { i in
                Capsule()
                    .fill(i <= value ? Theme.accent : Color.secondary.opacity(0.25))
                    .frame(width: compact ? 8 : 14, height: compact ? 5 : 7)
            }
            if !compact {
                Text(Self.label(value))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.leading, 4)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Tenderness \(value) of 5, \(Self.label(value))")
    }

    static func label(_ v: Int) -> String {
        switch v {
        case 5: return "Very tender"
        case 4: return "Tender"
        case 3: return "Medium"
        case 2: return "Firm — slow cook"
        default: return "Tough — braise/grind"
        }
    }
}

struct MethodChip: View {
    let method: String
    var body: some View {
        Label(method, systemImage: methodIcon(method))
            .font(.caption.weight(.medium))
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(Theme.accent.opacity(0.12), in: Capsule())
            .foregroundStyle(Theme.accent)
    }
}

struct MethodChips: View {
    let methods: [String]
    var body: some View {
        FlowLayout(spacing: 6) {
            ForEach(methods, id: \.self) { MethodChip(method: $0) }
        }
    }
}

struct ColorDot: View {
    let color: UIColor
    var size: CGFloat = 12
    var body: some View {
        Circle().fill(Color(color)).frame(width: size, height: size)
            .overlay(Circle().stroke(Color.primary.opacity(0.15), lineWidth: 0.5))
    }
}

/// Simple wrapping layout for chips.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxW = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0, widest: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > 0 && x + s.width > maxW {
                y += rowH + spacing
                x = 0
                rowH = 0
            }
            x += s.width + spacing
            rowH = max(rowH, s.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: proposal.width ?? widest, height: y + rowH)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowH: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > bounds.minX && x + s.width > bounds.maxX {
                y += rowH + spacing
                x = bounds.minX
                rowH = 0
            }
            v.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(s))
            x += s.width + spacing
            rowH = max(rowH, s.height)
        }
    }
}

struct InfoBlock: View {
    let title: String
    let icon: String
    let text: String
    var body: some View {
        if !text.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Label(title, systemImage: icon)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.accent)
                Text(text)
                    .font(.body)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 14))
        }
    }
}

struct PillToggle: View {
    let title: String
    let icon: String
    var isOn: Bool
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(isOn ? Theme.accent : Color(.systemBackground).opacity(0.85), in: Capsule())
                .foregroundStyle(isOn ? Color.white : Color.primary)
                .overlay(Capsule().stroke(Color.primary.opacity(0.1), lineWidth: 0.5))
        }
        .buttonStyle(.plain)
    }
}

/// Thumbnail for a stored media item.
struct MediaThumb: View {
    @EnvironmentObject var media: MediaStore
    let item: MediaItem
    @State private var image: UIImage?

    var body: some View {
        Color.secondary.opacity(0.15)
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Image(systemName: item.kind == .video ? "video" : "photo").foregroundStyle(.secondary)
                }
            }
            .overlay(alignment: .bottomLeading) {
                if item.kind == .video {
                    Image(systemName: "play.circle.fill")
                        .font(.title3)
                        .foregroundStyle(.white)
                        .shadow(radius: 2)
                        .padding(5)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .contentShape(RoundedRectangle(cornerRadius: 10))
        .task(id: item.id) {
            let url = media.thumbURL(for: item)
            image = await Task.detached { UIImage(contentsOfFile: url.path) }.value
        }
    }
}
