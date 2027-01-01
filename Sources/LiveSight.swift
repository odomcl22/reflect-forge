import Foundation
import Vision

/// Unit coordinates measured from the top left of the exact preview frame.
struct SightBox: Equatable {
    let label: String
    let rect: CGRect
    let confidence: Float
}

enum LiveSight {
    private static let limit = 128
    private struct Failure: LocalizedError {
        let errorDescription: String? = "Could not verify the whole preview. Choose a smaller, simpler window."
    }

    // Nonisolated async work runs on the generic executor. Only a supplied
    // frame is inspected. Vision never obtains window or input privileges.
    static func read(_ image: CGImage) async throws -> [SightBox] {
        try await recognize(image,fast:false,correct:false)
    }

    static func fieldPasses(_ image:CGImage) async throws -> (corrected:[SightBox], fast:[SightBox]) {
        let corrected=try await recognize(image,fast:false,correct:true)
        let fast=try await recognize(image,fast:true,correct:false)
        return (corrected,fast)
    }

    private static func recognize(_ image:CGImage,fast:Bool,correct:Bool)async throws->[SightBox] {
        try Task.checkCancellation()
        guard (2...4096).contains(image.width), (2...4096).contains(image.height),
              image.width * image.height <= 8_388_608 else { throw Failure() }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = fast ? .fast : .accurate
        request.usesLanguageCorrection = correct
        return try await withTaskCancellationHandler(operation: {
            try Task.checkCancellation()
            do {
                try VNImageRequestHandler(cgImage: image, orientation: .up, options: [:]).perform([request])
            } catch {
                try Task.checkCancellation()
                throw Failure()
            }
            try Task.checkCancellation()
            // No prefix truncation or confidence filtering before checking
            // for competing observations and sensitive text.
            guard let rows = request.results, rows.count <= limit else { throw Failure() }
            var remaining = 16_384
            return try rows.map { row in
                guard let text = row.topCandidates(1).first else { throw Failure() }
                remaining -= text.string.utf8.count
                let box = row.boundingBox
                let rect = CGRect(x: box.minX, y: 1 - box.maxY, width: box.width, height: box.height)
                guard remaining >= 0, valid(rect), (0...1).contains(text.confidence) else { throw Failure() }
                return SightBox(label: text.string, rect: rect, confidence: text.confidence)
            }
        }, onCancel: { request.cancel() })
    }

    private static func valid(_ r: CGRect) -> Bool {
        r.size.width > 0 && r.size.height > 0 && r.minX >= 0 && r.minY >= 0 && r.maxX <= 1 && r.maxY <= 1
    }

    private static func key(_ label: String) -> String? {
        guard (1...512).contains(label.utf8.count),
              !label.unicodeScalars.contains(where: {
                  CharacterSet.controlCharacters.contains($0) || CharacterSet.newlines.contains($0)
              }) else { return nil }
        let value = label.uppercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return value.isEmpty ? nil : value
    }

    /// A caption outside the field cannot confirm a placeholder inside it.
    /// Only corroborate an existing native or DOM label, never infer a click
    /// location from text or combine words from neighboring controls.
    static func match(_ label: String, near rect: CGRect, in boxes: [SightBox]) -> Bool {
        matches(label,near:rect,in:boxes,minimum:0.6)
    }

    // A faint empty-field placeholder may be misread as mixed scripts.
    // Require exact independent reads of BOTH the placeholder and the
    // aligned caption directly above it. No substitutions or fuzzy matching.
    static func pairedField(_ label:String,near rect:CGRect,primary:[SightBox],
                            corrected:[SightBox],fast:[SightBox])->Bool {
        guard valid(rect),let expected=key(label),expected.count>=3,primary.count<=limit,
              primary.allSatisfy({valid($0.rect) && (0...1).contains($0.confidence)}) else {return false}
        let initial=primary.filter { rect.contains(CGPoint(x:$0.rect.midX,y:$0.rect.midY)) }
        guard initial.count==1,initial[0].confidence<0.6 else {return false}
        let height=min(rect.minY,rect.height*1.25)
        let caption=CGRect(x:rect.minX,y:rect.minY-height,width:rect.width,height:height)
        for reading in [corrected,fast] {
            guard matches(label,near:rect,in:reading,minimum:0.3),
                  matches(label,near:caption,in:reading,minimum:0.3),
                  let above=reading.first(where:{key($0.label)==expected && caption.contains(CGPoint(x:$0.rect.midX,y:$0.rect.midY))}),
                  abs(above.rect.minX-rect.minX)<rect.width*0.15 else {return false}
        }
        return true
    }

    private static func matches(_ label:String,near rect:CGRect,in boxes:[SightBox],minimum:Float)->Bool {
        guard valid(rect), boxes.count <= limit, let expected = key(label) else { return false }
        var found = false
        for box in boxes {
            guard valid(box.rect) else { return false }
            let overlap = box.rect.intersection(rect)
            if overlap.isNull { continue }
            let fraction = (overlap.width / box.rect.width) * (overlap.height / box.rect.height)
            if fraction < 0.25 { continue }
            guard !found, fraction >= 0.8, (minimum...1).contains(box.confidence),
                  key(box.label) == expected else { return false }
            found = true
        }
        return found
    }

    static func position(_ rect: CGRect) -> String {
        guard valid(rect) else { return "unknown" }
        let row = rect.midY < 1/3 ? "top" : rect.midY < 2/3 ? "middle" : "bottom"
        let col = rect.midX < 1/3 ? "left" : rect.midX < 2/3 ? "center" : "right"
        return row == "middle" && col == "center" ? "center" : row + " " + col
    }
}
