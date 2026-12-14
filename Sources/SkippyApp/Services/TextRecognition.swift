import Foundation
import Vision
import CoreGraphics
import PDFKit
import UniformTypeIdentifiers

/// On-device text recognition for images in a collection.
/// Recognize image text for clipboard and document actions.
enum TextRecognition {
  static func recognizeDocument(in url: URL) async -> String? {
    guard UTType(filenameExtension: url.pathExtension)?.conforms(to: .pdf) == true else {
      return await recognizeText(in: url)
    }
    guard let document = PDFDocument(url: url), !document.isLocked else { return nil }
    var pages: [String] = []
    for index in 0..<document.pageCount {
      guard !Task.isCancelled else { return nil }
      guard let page = document.page(at: index) else { continue }
      if let text = page.string?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
        pages.append(text)
        continue
      }
      let bounds = page.bounds(for: .cropBox)
      guard bounds.width > 0, bounds.height > 0 else { continue }
      let scale = 2400 / max(bounds.width, bounds.height)
      let raster = page.thumbnail(of: CGSize(width: bounds.width * scale, height: bounds.height * scale), for: .cropBox)
      if let image = raster.cgImage(forProposedRect: nil, context: nil, hints: nil),
        let text = await recognizeText(in: image) { pages.append(text) }
    }
    return pages.isEmpty ? nil : pages.joined(separator: "\n\n")
  }

  /// Recognized text for one image, or nil when the image holds no text.
  static func recognizeText(in url: URL) async -> String? {
    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    request.usesLanguageCorrection = true
    let handler = VNImageRequestHandler(url: url, options: [:])
    do {
      try handler.perform([request])
    } catch {
      return nil
    }
    let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
    let text = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    return text.isEmpty ? nil : text
  }

  static func recognizeText(in image: CGImage) async -> String? {
    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    request.usesLanguageCorrection = true
    do {
      try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
    } catch {
      return nil
    }
    let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
    let text = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    return text.isEmpty ? nil : text
  }

  /// File extensions we treat as readable text for "Copy text content".
  static let textExtensions: Set<String> = [
    "txt", "md", "markdown", "csv", "tsv", "json", "xml", "html", "htm", "css",
    "js", "ts", "swift", "py", "rb", "sh", "yml", "yaml", "toml", "ini",
    "log", "rtf", "text", "strings",
  ]

  static func isProbablyText(url: URL) -> Bool {
    textExtensions.contains(url.pathExtension.lowercased())
  }
}
