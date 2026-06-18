import Foundation
import UIKit

enum SampleContentFactory {
    static func sampleScreenshotAttachment() -> DraftAttachment {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 1100, height: 760))
        let image = renderer.image { context in
            let rect = CGRect(x: 0, y: 0, width: 1100, height: 760)
            UIColor(red: 0.98, green: 0.95, blue: 0.86, alpha: 1).setFill()
            context.fill(rect)

            let card = UIBezierPath(roundedRect: CGRect(x: 90, y: 100, width: 920, height: 560), cornerRadius: 44)
            UIColor.white.withAlphaComponent(0.88).setFill()
            card.fill()

            let title = "Atlas coffee idea"
            let body = "Compare field notes, cafe receipts, and portfolio screenshots. Ask Lightbulb to connect coffee shop research with web design outreach."
            let footer = "Captured from Safari - June 18"

            draw(title, at: CGPoint(x: 150, y: 160), size: 58, weight: .bold, color: UIColor(red: 0.24, green: 0.17, blue: 0.08, alpha: 1))
            draw(body, at: CGPoint(x: 150, y: 265), size: 36, weight: .regular, color: UIColor(red: 0.12, green: 0.15, blue: 0.18, alpha: 1), width: 780)
            draw(footer, at: CGPoint(x: 150, y: 570), size: 28, weight: .medium, color: UIColor(red: 0.45, green: 0.38, blue: 0.29, alpha: 1))

            UIColor(red: 1.0, green: 0.68, blue: 0.28, alpha: 1).setFill()
            UIBezierPath(ovalIn: CGRect(x: 825, y: 145, width: 86, height: 86)).fill()
            UIColor(red: 0.98, green: 0.88, blue: 0.58, alpha: 1).setStroke()
            let line = UIBezierPath()
            line.lineWidth = 8
            line.move(to: CGPoint(x: 868, y: 245))
            line.addLine(to: CGPoint(x: 868, y: 312))
            line.stroke()
        }
        let data = image.pngData() ?? Data()
        return DraftAttachment(
            kind: .screenshot,
            originalName: "atlas-coffee-idea.png",
            mimeType: "image/png",
            data: data
        )
    }

    static func seedItems() -> [LightbulbItem] {
        let now = Date()
        return [
            LightbulbItem(
                rawText: "Tiny note from 2:00 a.m.: make the capture button reachable with one thumb. Do not ask where the idea belongs.",
                sourceApp: "Seed",
                generatedTitle: "One-thumb capture",
                generatedSummary: "A product note about keeping capture fast and reachable on large phones.",
                generatedTags: ["capture", "iphone", "ux"],
                extractedEntities: ["iPhone"],
                suggestedTopics: ["Interaction Design"],
                enrichmentState: .complete,
                enrichmentMessage: "Seeded local enrichment.",
                createdAt: now.addingTimeInterval(-9000),
                updatedAt: now.addingTimeInterval(-9000),
                provenance: [ProvenanceFact(label: "Origin", value: "Demo seed", inferred: false)]
            ),
            LightbulbItem(
                rawText: "Look into local-first private research vaults. Useful for job posts, medical notes, screenshots, and fragments that should never need a cloud account.",
                linkURL: URL(string: "https://developer.apple.com/documentation/foundationmodels"),
                sourceApp: "Safari",
                sourceURL: URL(string: "https://developer.apple.com/documentation/foundationmodels"),
                generatedTitle: "Private research vault",
                generatedSummary: "A research thread about local-first capture and private AI enrichment.",
                generatedTags: ["privacy", "research", "foundation-models"],
                extractedEntities: ["Apple Foundation Models"],
                suggestedTopics: ["Privacy", "Apple Intelligence"],
                enrichmentState: .complete,
                enrichmentMessage: "Seeded local enrichment.",
                createdAt: now.addingTimeInterval(-7200),
                updatedAt: now.addingTimeInterval(-7200),
                provenance: [
                    ProvenanceFact(label: "Source App", value: "Safari", inferred: false),
                    ProvenanceFact(label: "Source URL", value: "developer.apple.com", inferred: false)
                ]
            ),
            LightbulbItem(
                rawText: "Portfolio outreach thought: connect cafe website screenshots, menu photos, and notes about slow ordering flows. Might become a small audit package.",
                sourceApp: "Seed",
                generatedTitle: "Cafe website audit thread",
                generatedSummary: "A possible client-facing package built from screenshots, notes, and observed ordering friction.",
                generatedTags: ["portfolio", "outreach", "coffee", "screenshots"],
                extractedEntities: ["Cafe", "Portfolio"],
                suggestedTopics: ["Business Development", "Web Design"],
                enrichmentState: .complete,
                enrichmentMessage: "Seeded local enrichment.",
                createdAt: now.addingTimeInterval(-3600),
                updatedAt: now.addingTimeInterval(-3600),
                provenance: [ProvenanceFact(label: "Origin", value: "Demo seed", inferred: false)]
            )
        ]
    }

    private static func draw(
        _ text: String,
        at point: CGPoint,
        size: CGFloat,
        weight: UIFont.Weight,
        color: UIColor,
        width: CGFloat = 820
    ) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 10
        let attributes: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: size, weight: weight),
            .foregroundColor: color,
            .paragraphStyle: paragraph
        ]
        text.draw(with: CGRect(x: point.x, y: point.y, width: width, height: 260), options: [.usesLineFragmentOrigin], attributes: attributes, context: nil)
    }
}
